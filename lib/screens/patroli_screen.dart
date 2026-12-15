import 'dart:math' as math;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform, debugPrint;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:safe_device/safe_device.dart';
import '../services/api_service.dart';
import '../utils/logout_helper.dart';
import 'login_screen.dart';
import '../theme.dart';

// ============================================================================
// VERSI TERSAMBUNG KE BACKEND (16 Nov 2026) — perubahan dari versi lokal:
//
// 1. databasePosPatroli HARDCODED DIHAPUS. Pencarian titik patroli dari QR
//    + perhitungan Haversine + keputusan radius SEKARANG DI SERVER (Laravel,
//    GeoService::haversine), bukan di HP lagi. HP cuma kirim koordinat
//    mentah + hasil deteksi mock miliknya sendiri.
//
// 2. "PENGECEKAN KEDUA" (re-cek GPS setelah foto diambil) DIHAPUS. Di
//    arsitektur baru, validasi lokasi terjadi SEKALI saat scan (Langkah A),
//    menghasilkan token_validasi sekali-pakai dengan masa berlaku singkat
//    (lihat VALIDASI_TOKEN_MENIT di .env). Laporan (Langkah B) tinggal
//    memakai token itu — koordinat yang tersimpan di token TIDAK BISA
//    diubah dari HP lagi setelah lolos. Ini LEBIH AMAN dari versi lama
//    (versi lama percaya hasil cek ulang dari HP begitu saja), tapi
//    konsekuensinya: kalau mock location baru diaktifkan tepat setelah
//    scan tapi SEBELUM foto diambil, itu tidak akan ketahuan lagi di
//    submit laporan (karena laporan tidak mengirim ulang koordinat/status
//    mock). Kalau ini dirasa perlu, cara termudah menambalnya CUMA di sisi
//    HP: cek ulang is_mock sesaat sebelum submit, dan batalkan kalau
//    positif (token dibiarkan kedaluwarsa sendiri) — belum diimplementasi
//    di versi ini supaya alurnya tetap sederhana dulu.
//
// 3. Lapisan 1-2 (deteksi mock) TIDAK LAGI memblokir di HP. Hasilnya
//    (true/false) dikirim apa adanya ke server lewat field "is_mock", dan
//    SERVER yang menolak (422, alasan "mock_location") — supaya SETIAP
//    percobaan (termasuk yang pakai fake GPS) tetap tercatat di
//    log_validasi_patroli untuk bahan pengujian skripsi. Lapisan 3
//    (jitter) dan 4 (accuracy) TETAP memblokir di HP seperti sebelumnya,
//    karena server tidak punya cara menilai kualitas sinyal GPS.
// ============================================================================

class PatroliScreen extends StatefulWidget {
  const PatroliScreen({super.key});

  @override
  State<PatroliScreen> createState() => _PatroliScreenState();
}

class _PatroliScreenState extends State<PatroliScreen> {
  bool _isScanning = false;
  bool _sedangProses = false;
  String _statusPesan = "Silakan scan QR Code di area patroli.";
  File? _fotoHasil;
  String _infoLaporan = "";
  String _namaPengguna = "";

  // Status laporan terakhir: true = diterima (border hijau),
  // false = ditolak (border merah, tapi foto & data lokasi tetap
  // ditampilkan sebagai bukti/evaluasi, bukan disembunyikan).
  bool _laporanDiterima = true;

  // ====================================================================
  // MODE PENGUJIAN AKURASI — buat bandingkan 0/10/15/20/30/50m (Bab
  // Pengujian). Jarak yang dicatat sekarang jarak dari SERVER (hasil
  // Haversine Laravel), bukan hitungan lokal lagi — supaya data uji
  // konsisten dengan apa yang sesungguhnya dipakai sistem untuk
  // memutuskan diterima/ditolak.
  // ====================================================================
  double _jarakUjiTarget = 20.0;
  static const List<double> _pilihanJarakUji = [0.0, 10.0, 15.0, 20.0, 30.0, 50.0];
  final List<Map<String, dynamic>> _riwayatUji = [];

  void _catatHasilUji({
    required String area,
    required String status,
    required double jarakTerukur,
    required double akurasiGps,
    required double latitude,
    required double longitude,
  }) {
    _riwayatUji.add({
      'no': _riwayatUji.length + 1,
      'jarak_target_m': _jarakUjiTarget,
      'area': area,
      'status': status,
      'jarak_terukur_m': jarakTerukur,
      'selisih_m': jarakTerukur - _jarakUjiTarget,
      'akurasi_gps_m': akurasiGps,
      'latitude': latitude,
      'longitude': longitude,
      'waktu': DateFormat('dd-MM-yyyy HH:mm:ss').format(DateTime.now()),
    });
  }

  void _salinRiwayatUjiKeClipboard() {
    final buffer = StringBuffer();
    buffer.writeln(
      'No\tJarak Target (m)\tArea\tStatus\tJarak Terukur (m)\tSelisih (m)\t'
      'Akurasi GPS (m)\tLatitude\tLongitude\tWaktu',
    );
    for (final r in _riwayatUji) {
      buffer.writeln(
        '${r['no']}\t${r['jarak_target_m']}\t${r['area']}\t${r['status']}\t'
        '${(r['jarak_terukur_m'] as double).toStringAsFixed(2)}\t'
        '${(r['selisih_m'] as double).toStringAsFixed(2)}\t'
        '${(r['akurasi_gps_m'] as double).toStringAsFixed(1)}\t'
        '${r['latitude']}\t${r['longitude']}\t${r['waktu']}',
      );
    }
    Clipboard.setData(ClipboardData(text: buffer.toString()));
    setState(() {
      _statusPesan = "${_riwayatUji.length} baris data uji disalin ke clipboard. "
          "Tempel langsung ke Excel/Google Sheets (format tab-separated).";
    });
  }

  // Ambang kecepatan wajar (m/s) antar laporan sebelum dianggap
  // "teleportasi" — lihat catatan Lapisan 5 di bawah. Masih di memori HP
  // per sesi aplikasi (keterbatasan yang sama seperti versi sebelumnya).
  static const double _kecepatanMaksimalMps = 15.0;

  // Pemeriksaan "koordinat statis" DIMATIKAN: pada uji scan normal (GPS asli,
  // petugas diam) pemeriksaan ini pernah salah menolak 1 dari 7 scan (24-11-2026
  // 09:09:35). Deteksi Fake GPS tetap oleh Mock Location -> Haversine sesuai
  // proposal. Ubah ke true hanya untuk pengujian lanjutan.
  static const bool _cekKoordinatStatisAktif = false;

  Position _pilihSampelTerbaik(List<Position> sampel) {
    return sampel.reduce((a, b) => a.accuracy <= b.accuracy ? a : b);
  }

  Position? _posisiValidTerakhir;
  DateTime? _waktuValidTerakhir;

  // Mode uji (info [DEBUG] + panel "Mode Pengujian Akurasi"). MATI secara bawaan,
  // jadi build rilis/hosting bersih. Untuk pengujian skripsi nyalakan dengan:
  //   flutter run --dart-define=MODE_UJI=true
  static const bool _modeDebug = bool.fromEnvironment('MODE_UJI', defaultValue: false);
  String _debugInfo = "";

  @override
  void initState() {
    super.initState();
    ApiService.instance.namaLengkapTersimpan.then((nama) {
      if (mounted) setState(() => _namaPengguna = nama ?? '');
    });
  }

  Future<Position> _bacaPosisiSaatIni() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return Geolocator.getCurrentPosition(
        locationSettings: AndroidSettings(
          accuracy: LocationAccuracy.best,
          forceLocationManager: true,
          timeLimit: const Duration(seconds: 10),
        ),
      );
    }
    return Geolocator.getCurrentPosition(
      locationSettings: LocationSettings(
        accuracy: LocationAccuracy.best,
        timeLimit: const Duration(seconds: 10),
      ),
    );
  }

  Future<List<Position>> _ambilSampelGPS({int jumlah = 3}) async {
    List<Position> sampel = [];
    for (int i = 0; i < jumlah; i++) {
      try {
        Position p = await _bacaPosisiSaatIni();
        sampel.add(p);
        if (i < jumlah - 1) {
          await Future.delayed(const Duration(milliseconds: 800));
        }
      } catch (_) {}
    }
    return sampel;
  }

  // --------------------------------------------------------------------
  // LAPISAN 0: Integritas perangkat (Root/Jailbreak Detection)
  // --------------------------------------------------------------------
  Future<String?> _cekIntegritasPerangkat() async {
    try {
      final bool rooted = await SafeDevice.isJailBroken;
      if (_modeDebug) _debugInfo += "isJailBroken=$rooted; ";
      if (rooted) {
        return "DITOLAK: Perangkat terindikasi root/dimodifikasi.\n"
            "Laporan patroli tidak dapat dikirim dari perangkat ini.";
      }
    } catch (e) {
      if (_modeDebug) _debugInfo += "isJailBroken=ERROR($e); ";
    }
    return null;
  }

  // --------------------------------------------------------------------
  // LAPISAN 1-2: Deteksi Mock Location — HASILNYA DIKIRIM KE SERVER,
  // TIDAK LAGI MEMBLOKIR DI SINI (lihat catatan di atas file).
  // --------------------------------------------------------------------
  Future<bool> _deteksiMock(List<Position> sampel) async {
    final List<bool> flagIsMocked = sampel.map((p) => p.isMocked).toList();
    if (_modeDebug) {
      _debugInfo += "isMocked=$flagIsMocked "
          "acc=${sampel.map((p) => p.accuracy.toStringAsFixed(1)).toList()}; ";
    }
    if (flagIsMocked.any((m) => m)) return true;

    try {
      final bool mockAktif = await SafeDevice.isMockLocation;
      if (_modeDebug) _debugInfo += "isMockLocation=$mockAktif; ";
      if (mockAktif) return true;
    } catch (e) {
      if (_modeDebug) _debugInfo += "isMockLocation=ERROR($e); ";
    }
    return false;
  }

  // --------------------------------------------------------------------
  // LAPISAN 3-4: Kualitas sinyal GPS — pemeriksaan tambahan di HP. Bila menolak,
  // alasannya DILAPORKAN ke server (alasan_klien) supaya tercatat di log
  // & tampil di dashboard; server hanya mencatat + menolak, tidak bisa
  // dipakai untuk meloloskan scan.
  // --------------------------------------------------------------------
  ({String pesan, String alasan})? _cekKualitasGps(List<Position> sampel) {
    if (sampel.isEmpty) return (pesan: "DITOLAK: Tidak dapat data GPS!", alasan: 'sinyal_lemah');

    if (_cekKoordinatStatisAktif && sampel.length >= 3) {
      double latMin = sampel.map((p) => p.latitude).reduce(math.min);
      double latMax = sampel.map((p) => p.latitude).reduce(math.max);
      double lonMin = sampel.map((p) => p.longitude).reduce(math.min);
      double lonMax = sampel.map((p) => p.longitude).reduce(math.max);

      if ((latMax - latMin) < 0.000001 && (lonMax - lonMin) < 0.000001) {
        return (pesan: "DITOLAK: Koordinat mencurigakan — tidak ada variasi alami GPS!", alasan: 'koordinat_statis');
      }
    }

    // Memakai akurasi sampel TERBAIK (sampel yang sama dipakai menghitung jarak),
    // bukan rata-rata: sampel pertama GPS sering sangat buruk (>100 m) lalu cepat
    // membaik, dan rata-rata pernah salah menolak scan asli (PTSP, 28-11-2026 20:14:29).
    final double akurasiTerbaik = sampel.map((p) => p.accuracy).reduce(math.min);
    if (akurasiTerbaik > 50.0) {
      return (
        pesan: "DITOLAK: Sinyal GPS terlalu lemah (akurasi "
            "${akurasiTerbaik.toStringAsFixed(0)}m). Coba di area terbuka.",
        alasan: 'sinyal_lemah',
      );
    }
    return null;
  }

  // --------------------------------------------------------------------
  // LAPISAN 5: Deteksi "teleportasi" (pindah tidak wajar ANTAR laporan)
  // --------------------------------------------------------------------
  ({String pesan, String alasan})? _cekTeleportasi(Position posisiBaru) {
    if (_posisiValidTerakhir == null || _waktuValidTerakhir == null) return null;

    final double jarak = _haversineLokal(
      _posisiValidTerakhir!.latitude,
      _posisiValidTerakhir!.longitude,
      posisiBaru.latitude,
      posisiBaru.longitude,
    );
    final double detikBerlalu = DateTime.now().difference(_waktuValidTerakhir!).inMilliseconds / 1000.0;
    if (detikBerlalu <= 0) return null;

    final double kecepatan = jarak / detikBerlalu;
    if (kecepatan > _kecepatanMaksimalMps) {
      return (
        pesan: "DITOLAK: Perpindahan lokasi tidak wajar "
            "(${kecepatan.toStringAsFixed(1)} m/detik). Indikasi lompatan koordinat.",
        alasan: 'teleportasi',
      );
    }
    return null;
  }

  // Dipakai HANYA untuk Lapisan 5 (teleportasi) di atas, yang memang murni
  // perbandingan lokal antar-laporan di HP yang sama. Keputusan jarak ke
  // POS PATROLI (radius 20m) sudah sepenuhnya di server — ini BUKAN
  // duplikat logika itu.
  double _haversineLokal(double lat1, double lon1, double lat2, double lon2) {
    const R = 6371000;
    var dLat = (lat2 - lat1) * math.pi / 180.0;
    var dLon = (lon2 - lon1) * math.pi / 180.0;
    var a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) * math.cos(lat2 * math.pi / 180.0) * math.sin(dLon / 2) * math.sin(dLon / 2);
    var c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return R * c;
  }

  // UJI PERFORMA: satu baris per scan. Baris "PERF|..." muncul di terminal
  // `flutter run` (salin dari sana), dan ringkasannya tampil di baris [DEBUG].
  // gps    = pengambilan 3 sampel GPS (dibatasi perangkat keras GPS)
  // mock   = deteksi Mock Location di HP
  // server = respons /patroli/scan (Haversine + keputusan radius di Laravel)
  // total  = dari mulai ambil GPS sampai hasil scan diterima
  void _catatPerforma({
    required String kode,
    required bool isMock,
    required int gpsMs,
    required int mockMs,
    required int serverMs,
    required int totalMs,
    required String hasil,
  }) {
    debugPrint('PERF|$kode|isMock=$isMock|gps=${gpsMs}ms|mock=${mockMs}ms|'
        'server=${serverMs}ms|total=${totalMs}ms|$hasil');
    if (_modeDebug) {
      _debugInfo += "gps=${gpsMs}ms; mock=${mockMs}ms; "
          "server=${serverMs}ms; total=${totalMs}ms; ";
    }
  }

  Future<void> _kembaliKeLogin(String pesan) async {
    if (!mounted) return;
    setState(() => _statusPesan = pesan);
    await Future.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  Future<void> _prosesDataQR(String kodeQR) async {
    setState(() {
      _isScanning = false;
      _sedangProses = true;
      _statusPesan = "Memvalidasi QR Code...";
    });

    final String kodeNormal = kodeQR.trim().toUpperCase();
    _debugInfo = "";

    final String? masalahIntegritas = await _cekIntegritasPerangkat();
    if (masalahIntegritas != null) {
      setState(() {
        _sedangProses = false;
        _statusPesan = masalahIntegritas;
      });
      return;
    }

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        setState(() {
          _sedangProses = false;
          _statusPesan = "Mohon aktifkan GPS HP Anda.";
        });
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          setState(() {
            _sedangProses = false;
            _statusPesan = "Izin lokasi ditolak.";
          });
          return;
        }
      }

      setState(() => _statusPesan = "Mengambil data GPS (mohon tunggu ~5 detik)...");
      // UJI PERFORMA: stopwatch tiap tahap (GPS, deteksi mock, respons server).
      final Stopwatch swTotal = Stopwatch()..start();
      final Stopwatch swGps = Stopwatch()..start();
      List<Position> sampel = await _ambilSampelGPS(jumlah: 3);
      swGps.stop();

      if (sampel.isEmpty) {
        setState(() {
          _sedangProses = false;
          _statusPesan = "Gagal mendapatkan data GPS.";
        });
        return;
      }

      final Position currentPos = _pilihSampelTerbaik(sampel);

      // URUTAN VALIDASI (sesuai Activity Diagram Laporan Patroli di proposal):
      //   1) Mock Location  →  2) Haversine (di server).
      // Cek flag mock SELALU dijalankan lebih dulu, termasuk saat pemeriksaan
      // kualitas GPS di bawah menolak scan, supaya nilai isMocked tetap tercatat.
      final Stopwatch swMock = Stopwatch()..start();
      final bool isMock = await _deteksiMock(sampel);
      swMock.stop();

      // Pemeriksaan tambahan (kualitas sinyal & teleportasi). Bila flag mock
      // sudah true, langsung lanjut ke server (server menolak sebagai Fake GPS).
      if (!isMock) {
        final masalah = _cekKualitasGps(sampel) ?? _cekTeleportasi(currentPos);
        if (masalah != null) {
          // Laporkan ke server supaya tercatat di log & tampil di dashboard,
          // lalu tampilkan pesan di HP. Gagal lapor (mis. koneksi) tidak menghalangi pesan.
          try {
            await ApiService.instance.scanPatroli(
              qrCodeId: kodeNormal,
              latitude: currentPos.latitude,
              longitude: currentPos.longitude,
              isMock: false,
              accuracy: currentPos.accuracy,
              alasanKlien: masalah.alasan,
            );
          } on ApiException catch (e) {
            if (e.statusCode == 401) {
              await _kembaliKeLogin(e.message);
              return;
            }
          } catch (_) {}
          setState(() {
            _sedangProses = false;
            _statusPesan = masalah.pesan;
          });
          return;
        }
      }

      setState(() => _statusPesan = "Mengirim data ke server...");

      Map<String, dynamic> hasilScan;
      final Stopwatch swServer = Stopwatch()..start();
      try {
        hasilScan = await ApiService.instance.scanPatroli(
          qrCodeId: kodeNormal,
          latitude: currentPos.latitude,
          longitude: currentPos.longitude,
          isMock: isMock,
          accuracy: currentPos.accuracy,
        );
        swServer.stop();
        swTotal.stop();
        _catatPerforma(
          kode: kodeNormal,
          isMock: isMock,
          gpsMs: swGps.elapsedMilliseconds,
          mockMs: swMock.elapsedMilliseconds,
          serverMs: swServer.elapsedMilliseconds,
          totalMs: swTotal.elapsedMilliseconds,
          hasil: 'diterima',
        );
      } on ApiException catch (e) {
        swServer.stop();
        swTotal.stop();
        _catatPerforma(
          kode: kodeNormal,
          isMock: isMock,
          gpsMs: swGps.elapsedMilliseconds,
          mockMs: swMock.elapsedMilliseconds,
          serverMs: swServer.elapsedMilliseconds,
          totalMs: swTotal.elapsedMilliseconds,
          hasil: 'ditolak(${e.statusCode})',
        );
        if (e.statusCode == 401) {
          await _kembaliKeLogin(e.message);
          return;
        }
        setState(() {
          _sedangProses = false;
          _statusPesan = e.message;
        });
        return;
      }

      final String tokenValidasi = hasilScan['token_validasi'] as String;
      final String namaPos = (hasilScan['nama_pos'] as String?) ?? 'Pos Patroli';
      final double jarakAwal = ((hasilScan['jarak'] as num?) ?? 0).toDouble();

      final ImagePicker picker = ImagePicker();
      // Foto dikecilkan di HP: foto asli kamera (50 MP, apalagi malam hari) bisa
      // >5 MB sehingga ditolak server ("Data tidak lengkap") dan lambat diunggah.
      final XFile? foto = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 80,
        maxWidth: 1600,
        maxHeight: 1600,
      );

      if (foto == null) {
        setState(() {
          _sedangProses = false;
          _statusPesan = "Pengambilan foto dibatalkan. Token validasi masih berlaku "
              "sebentar — scan ulang kalau mau coba lagi.";
        });
        return;
      }

      // Pembacaan GPS KEDUA: dimulai SEGERA setelah foto diambil (di lokasi
      // foto itu dipotret), berjalan selagi petugas mengisi dialog. Server
      // memvalidasinya lagi (Mock Location -> Haversine) supaya scan di dalam
      // radius tidak bisa diikuti foto dari tempat yang jauh.
      final Future<List<Position>> sampelFotoFuture = _ambilSampelGPS(jumlah: 3);

      if (!mounted) return;
      final hasilDialog = await _tampilkanDialogLaporan();
      if (hasilDialog == null) {
        setState(() {
          _sedangProses = false;
          _statusPesan = "Laporan dibatalkan.";
        });
        return;
      }

      setState(() => _statusPesan = "Memeriksa lokasi saat foto...");
      final List<Position> sampelFoto = await sampelFotoFuture;
      if (sampelFoto.isEmpty) {
        setState(() {
          _sedangProses = false;
          _statusPesan = "Gagal mendapatkan data GPS saat foto. Scan ulang QR Code.";
        });
        return;
      }
      final Position posisiFoto = _pilihSampelTerbaik(sampelFoto);
      if (_modeDebug) _debugInfo += "[FOTO] ";
      final bool isMockFoto = await _deteksiMock(sampelFoto);

      setState(() => _statusPesan = "Mengirim laporan...");

      double jarakFoto = 0;
      try {
        final hasilLaporan = await ApiService.instance.kirimLaporan(
          tokenValidasi: tokenValidasi,
          statusSituasi: hasilDialog['status']!,
          keterangan: hasilDialog['keterangan'],
          foto: File(foto.path),
          latitude: posisiFoto.latitude,
          longitude: posisiFoto.longitude,
          isMock: isMockFoto,
          accuracy: posisiFoto.accuracy,
        );
        jarakFoto = ((hasilLaporan['jarak_foto'] as num?) ?? 0).toDouble();
      } on ApiException catch (e) {
        if (e.statusCode == 401) {
          await _kembaliKeLogin(e.message);
          return;
        }
        final double? jarakDitolak = (e.data?['jarak'] as num?)?.toDouble();
        final bool ditolakLokasi = e.data?['valid'] == false;
        setState(() {
          _sedangProses = false;
          _fotoHasil = File(foto.path);
          _laporanDiterima = false;
          _statusPesan = e.message;
          _infoLaporan = ditolakLokasi
              ? "Area: $namaPos\n"
                  "Status: DITOLAK saat foto\n"
                  "Jarak ke Pos saat scan: ${jarakAwal.toStringAsFixed(2)} meter\n"
                  "Jarak ke Pos saat foto: ${jarakDitolak?.toStringAsFixed(2) ?? '-'} meter\n"
                  "Scan ulang di dalam radius, lalu foto ulang."
              : "";
        });
        return;
      }

      _posisiValidTerakhir = currentPos;
      _waktuValidTerakhir = DateTime.now();
      final String waktuFoto = DateFormat('dd-MM-yyyy HH:mm:ss').format(DateTime.now());

      setState(() {
        _sedangProses = false;
        _fotoHasil = File(foto.path);
        _laporanDiterima = true;
        _statusPesan = "Laporan Patroli Berhasil Dikirim ke Server!";
        _infoLaporan = "Area: $namaPos\nWaktu: $waktuFoto\n"
            "Status: DITERIMA\n"
            "Jarak ke Pos saat scan: ${jarakAwal.toStringAsFixed(2)} meter\n"
            "Jarak ke Pos saat foto: ${jarakFoto.toStringAsFixed(2)} meter\n"
            "Akurasi GPS: ${currentPos.accuracy.toStringAsFixed(1)} meter\n"
            "Koordinat: ${currentPos.latitude}, ${currentPos.longitude}";
        _catatHasilUji(
          area: namaPos,
          status: 'DITERIMA',
          jarakTerukur: jarakAwal,
          akurasiGps: currentPos.accuracy,
          latitude: currentPos.latitude,
          longitude: currentPos.longitude,
        );
      });
    } catch (e) {
      setState(() {
        _sedangProses = false;
        _statusPesan = "Terjadi kesalahan sistem: $e";
      });
    }
  }

  /// Dialog kecil setelah foto diambil: petugas tinggal pilih status
  /// situasi (dropdown) + catatan opsional. Sengaja singkat — cuma 2
  /// input — biar tidak merepotkan di lapangan.
  Future<Map<String, String>?> _tampilkanDialogLaporan() {
    String status = 'Aman';
    final keteranganCtrl = TextEditingController();

    return showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Detail Laporan'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  value: status,
                  decoration: const InputDecoration(labelText: 'Status Situasi', border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(value: 'Aman', child: Text('Aman')),
                    DropdownMenuItem(value: 'Mencurigakan', child: Text('Mencurigakan')),
                    DropdownMenuItem(value: 'Ada Kerusakan/Masalah', child: Text('Ada Kerusakan/Masalah')),
                  ],
                  onChanged: (v) => setDialogState(() => status = v ?? 'Aman'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: keteranganCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Catatan (opsional)',
                    border: OutlineInputBorder(),
                  ),
                  maxLines: 3,
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, null), child: const Text('Batal')),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, {'status': status, 'keterangan': keteranganCtrl.text}),
                child: const Text('Kirim Laporan'),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_namaPengguna.isEmpty ? "App Patroli Keamanan" : "Patroli — $_namaPengguna"),
        backgroundColor: Brand.navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Logout',
            onPressed: () => konfirmasiDanLogout(context),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_isScanning)
                  Container(
                    height: 300,
                    width: 300,
                    decoration: BoxDecoration(border: Border.all(color: Brand.hijau, width: 3)),
                    child: MobileScanner(
                      onDetect: (capture) {
                        final List<Barcode> barcodes = capture.barcodes;
                        if (barcodes.isNotEmpty && barcodes.first.rawValue != null) {
                          _prosesDataQR(barcodes.first.rawValue!);
                        }
                      },
                    ),
                  )
                else if (_fotoHasil != null)
                  Column(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: _laporanDiterima ? Colors.green : Colors.red, width: 4),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Image.file(_fotoHasil!, height: 300),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _infoLaporan,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  )
                else
                  Image.asset('assets/images/logo-shield.png', height: 100, errorBuilder: (_, __, ___) => const Icon(Icons.security, size: 100, color: Colors.grey)),
                const SizedBox(height: 24),
                if (_sedangProses) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 12),
                ],
                Text(
                  _statusPesan,
                  style: TextStyle(
                    fontSize: 16,
                    color: _statusPesan.contains("GAGAL") || _statusPesan.contains("DITOLAK")
                        ? Colors.red
                        : Colors.black87,
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (_modeDebug && _debugInfo.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Colors.grey[200], borderRadius: BorderRadius.circular(6)),
                    child: Text(
                      "[DEBUG] $_debugInfo",
                      style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                      textAlign: TextAlign.left,
                    ),
                  ),
                ],
                if (_modeDebug) ...[
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 8),
                const Text("Mode Pengujian Akurasi", style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text(
                  "Pilih jarak fisik yang sedang Anda uji SEBELUM scan:",
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  alignment: WrapAlignment.center,
                  children: _pilihanJarakUji.map((jarak) {
                    final bool terpilih = jarak == _jarakUjiTarget;
                    return ChoiceChip(
                      label: Text("${jarak.toStringAsFixed(0)}m"),
                      selected: terpilih,
                      onSelected: (_) => setState(() => _jarakUjiTarget = jarak),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                Text(
                  "${_riwayatUji.length} data tercatat"
                  "${_riwayatUji.isEmpty ? '' : ' (target saat ini: ${_jarakUjiTarget.toStringAsFixed(0)}m)'}",
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text("Salin Data Uji"),
                      onPressed: _riwayatUji.isEmpty ? null : _salinRiwayatUjiKeClipboard,
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text("Hapus Riwayat"),
                      onPressed: _riwayatUji.isEmpty
                          ? null
                          : () => setState(() {
                                _riwayatUji.clear();
                                _statusPesan = "Riwayat data uji dikosongkan.";
                              }),
                    ),
                  ],
                ),
                ],
                const SizedBox(height: 30),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Brand.hijau,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(
                      _isScanning ? "Batalkan Scan" : "Mulai Scan QR Patroli",
                      style: const TextStyle(fontSize: 16),
                    ),
                    onPressed: _sedangProses
                        ? null
                        : () {
                            setState(() {
                              _isScanning = !_isScanning;
                              if (_isScanning) {
                                _fotoHasil = null;
                                _infoLaporan = "";
                                _laporanDiterima = true;
                                _statusPesan = "Arahkan kamera ke QR Code di titik patroli.";
                              } else {
                                _statusPesan = "Scan dibatalkan.";
                              }
                            });
                          },
                  ),
                )
              ],
            ),
          ),
        ),
      ),
    );
  }
}
