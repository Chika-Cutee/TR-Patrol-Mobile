import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Jaringan sering putus sesaat (WiFi lemah, terowongan USB goyang). Untuk
/// panggilan yang aman diulang (login & GET), coba satu kali lagi sebelum
/// menyerah. Tidak dipakai untuk kirim laporan/foto agar tidak terkirim ganda.
Future<T> _ulangSekali<T>(Future<T> Function() aksi) async {
  try {
    return await aksi();
  } on SocketException {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    return await aksi();
  } on TimeoutException {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    return await aksi();
  }
}

/// Dilempar setiap kali panggilan API gagal (server menolak ATAU
/// koneksi/jaringan bermasalah). [statusCode] null berarti request tidak
/// pernah sampai ke server sama sekali (mis. salah IP, server mati, HP
/// tidak satu WiFi dengan laptop, timeout).
class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final String? alasan; // dari field "alasan" response Laravel (mis. 'mock_location')
  final Map<String, dynamic>? data; // body JSON lengkap, kalau ada

  ApiException(this.message, {this.statusCode, this.alasan, this.data});

  @override
  String toString() => message;
}

/// Semua komunikasi ke backend Laravel ada di sini — supaya layar (UI)
/// tidak perlu tahu detail HTTP, dan kalau format API berubah, cukup
/// diubah di satu file ini saja.
class ApiService {
  ApiService._();
  static final ApiService instance = ApiService._();

  static const Duration _timeout = Duration(seconds: 12);

  String? _baseUrl;
  String? _token;

  // --------------------------------------------------------------------
  // Alamat server & token disimpan di SharedPreferences supaya tidak
  // hilang/ketik ulang tiap buka app. Alamat server SENGAJA bisa diubah
  // dari layar Login (bukan di-hardcode), karena di lapangan IP laptop
  // bisa beda tiap kali ganti WiFi/pindah lokasi.
  // --------------------------------------------------------------------
  static const _kBaseUrl = 'api_base_url';
  static const _kToken = 'auth_token';
  static const _kRole = 'auth_role';
  static const _kIdUser = 'auth_id_user';
  static const _kUsername = 'auth_username';
  static const _kNamaLengkap = 'auth_nama_lengkap';

  Future<void> muatDariPenyimpanan() async {
    final prefs = await SharedPreferences.getInstance();
    _baseUrl = prefs.getString(_kBaseUrl);
    _token = prefs.getString(_kToken);
  }

  Future<String> ambilBaseUrlTersimpan() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kBaseUrl) ?? '';
  }

  bool get sudahLogin => _token != null && _token!.isNotEmpty;

  Future<String?> get namaLengkapTersimpan async =>
      (await SharedPreferences.getInstance()).getString(_kNamaLengkap);

  Uri _url(String path) {
    final base = (_baseUrl ?? '').trim();
    // Normalisasi: buang trailing slash supaya tidak jadi "..api//login".
    final bersih = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return Uri.parse('$bersih$path');
  }

  Map<String, String> _headers({bool withAuth = true, bool withJson = true}) {
    final h = <String, String>{'Accept': 'application/json'};
    if (withJson) h['Content-Type'] = 'application/json';
    if (withAuth && _token != null) h['Authorization'] = 'Bearer $_token';
    return h;
  }

  /// Dipanggil setiap kali request gagal karena masalah jaringan (bukan
  /// respons server), supaya pesannya seragam dan gampang dipahami
  /// petugas di lapangan (bukan pesan error teknis Dart/HTTP mentah).
  Never _lemparErrorJaringan(Object e) {
    if (e is SocketException) {
      throw ApiException(
        'Tidak bisa terhubung ke server.\n'
        'Pastikan: (1) alamat server benar, (2) HP & laptop tersambung (WiFi yang '
        'sama, atau kabel USB + "adb reverse"), (3) "php artisan serve" masih '
        'berjalan di laptop.',
      );
    }
    throw ApiException('Gagal menghubungi server: $e');
  }

  // ======================================================================
  // AUTH
  // ======================================================================

  /// Simpan alamat server SEBELUM login, supaya kalau login gagal pun
  /// alamat yang baru diketik tidak hilang percuma.
  Future<void> simpanBaseUrl(String baseUrl) async {
    _baseUrl = baseUrl.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kBaseUrl, _baseUrl!);
  }

  Future<void> login({required String identitas, required String password}) async {
    http.Response resp;
    try {
      resp = await _ulangSekali(() => http
          .post(
            _url('/login'),
            headers: _headers(withAuth: false),
            body: jsonEncode({'identitas': identitas, 'password': password}),
          )
          .timeout(_timeout));
    } catch (e) {
      _lemparErrorJaringan(e);
    }

    final body = _decode(resp);

    if (resp.statusCode != 200) {
      throw ApiException(
        (body?['message'] as String?) ?? 'Login gagal (${resp.statusCode}).',
        statusCode: resp.statusCode,
        data: body,
      );
    }

    final token = body?['token'] as String?;
    if (token == null || token.isEmpty) {
      throw ApiException('Respons server tidak berisi token.');
    }

    _token = token;
    final user = (body?['user'] as Map?) ?? {};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kToken, token);
    await prefs.setString(_kRole, (body?['role'] as String?) ?? '');
    await prefs.setInt(_kIdUser, (user['id_user'] as num?)?.toInt() ?? 0);
    await prefs.setString(_kUsername, (user['username'] as String?) ?? '');
    await prefs.setString(_kNamaLengkap, (user['nama_lengkap'] as String?) ?? (user['username'] as String? ?? ''));
  }

  /// Logout SELALU membersihkan sesi lokal, walaupun panggilan ke server
  /// gagal (mis. token sudah kedaluwarsa duluan) — supaya petugas tidak
  /// pernah "terjebak" tidak bisa logout gara-gara jaringan.
  Future<void> logout() async {
    try {
      await http.post(_url('/logout'), headers: _headers(withJson: false)).timeout(_timeout);
    } catch (_) {
      // sengaja diabaikan
    }
    _token = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kRole);
    await prefs.remove(_kIdUser);
    await prefs.remove(_kUsername);
    await prefs.remove(_kNamaLengkap);
  }

  // ======================================================================
  // PATROLI
  // ======================================================================

  /// Langkah A — POST /api/patroli/scan.
  /// Mengembalikan body JSON (Map) kalau valid=true (berisi token_validasi,
  /// nama_pos, jarak). Kalau ditolak server (mock/luar radius/qr tidak
  /// dikenal) ATAU token sudah kedaluwarsa (401), dilempar sebagai
  /// ApiException supaya UI tinggal tampilkan e.message.
  Future<Map<String, dynamic>> scanPatroli({
    required String qrCodeId,
    required double latitude,
    required double longitude,
    required bool isMock,
    double? accuracy,
    String? alasanKlien, // koordinat_statis | sinyal_lemah | teleportasi
  }) async {
    http.Response resp;
    try {
      resp = await http
          .post(
            _url('/patroli/scan'),
            headers: _headers(),
            body: jsonEncode({
              'qr_code_id': qrCodeId,
              'latitude': latitude,
              'longitude': longitude,
              'is_mock': isMock,
              'accuracy': accuracy,
              if (alasanKlien != null) 'alasan_klien': alasanKlien,
            }),
          )
          .timeout(_timeout);
    } catch (e) {
      _lemparErrorJaringan(e);
    }

    final body = _decode(resp);
    _cekSesiKedaluwarsa(resp.statusCode);

    if (resp.statusCode == 404) {
      throw ApiException(
        (body?['pesan'] as String?) ?? 'QR Code tidak dikenali oleh sistem.',
        statusCode: 404,
        alasan: body?['alasan'] as String?,
        data: body,
      );
    }
    if (resp.statusCode == 422) {
      throw ApiException(
        (body?['pesan'] as String?) ?? 'Scan ditolak server.',
        statusCode: 422,
        alasan: body?['alasan'] as String?,
        data: body,
      );
    }
    if (resp.statusCode != 200) {
      throw ApiException(
        (body?['message'] as String?) ?? 'Gagal memproses scan (${resp.statusCode}).',
        statusCode: resp.statusCode,
        data: body,
      );
    }

    return body ?? {};
  }

  /// Langkah B — POST /api/patroli/laporan (multipart, karena ada file foto).
  Future<Map<String, dynamic>> kirimLaporan({
    required String tokenValidasi,
    required String statusSituasi,
    String? keterangan,
    required File foto,
    // Pembacaan GPS kedua (setelah foto) — divalidasi ulang oleh server.
    required double latitude,
    required double longitude,
    required bool isMock,
    double? accuracy,
  }) async {
    http.StreamedResponse streamed;
    try {
      final request = http.MultipartRequest('POST', _url('/patroli/laporan'))
        ..headers.addAll(_headers(withJson: false))
        ..fields['token_validasi'] = tokenValidasi
        ..fields['status_situasi'] = statusSituasi
        ..fields['latitude'] = latitude.toString()
        ..fields['longitude'] = longitude.toString()
        ..fields['is_mock'] = isMock ? '1' : '0';
      if (accuracy != null) request.fields['accuracy'] = accuracy.toString();
      if (keterangan != null && keterangan.trim().isNotEmpty) {
        request.fields['keterangan'] = keterangan.trim();
      }
      request.files.add(await http.MultipartFile.fromPath('foto', foto.path));

      streamed = await request.send().timeout(const Duration(seconds: 30));
    } catch (e) {
      _lemparErrorJaringan(e);
    }

    final resp = await http.Response.fromStream(streamed);
    final body = _decode(resp);
    _cekSesiKedaluwarsa(resp.statusCode);

    if (resp.statusCode != 201) {
      throw ApiException(
        (body?['message'] as String?) ?? 'Gagal mengirim laporan (${resp.statusCode}).',
        statusCode: resp.statusCode,
        data: body,
      );
    }

    return body ?? {};
  }

  // ======================================================================
  // SHIFT
  // ======================================================================

  /// POST /api/shift (multipart). [idRekan] WAJIB diisi kalau [jenisShift]
  /// == 'Pagi', dan HARUS null kalau 'Malam' (server menolak keduanya
  /// kalau salah). Mengembalikan body lengkap (message, shift,
  /// dokumen_serah_terima) saat 201.
  Future<Map<String, dynamic>> ajukanShift({
    required String jenisShift,
    int? idRekan,
    required File foto,
    String? situasi,
    String? inventaris,
    String? kondisiPos,
  }) async {
    http.StreamedResponse streamed;
    try {
      final request = http.MultipartRequest('POST', _url('/shift'))
        ..headers.addAll(_headers(withJson: false))
        ..fields['jenis_shift'] = jenisShift;
      if (idRekan != null) request.fields['id_rekan'] = idRekan.toString();
      if (situasi != null && situasi.trim().isNotEmpty) request.fields['situasi'] = situasi.trim();
      if (inventaris != null && inventaris.trim().isNotEmpty) request.fields['inventaris'] = inventaris.trim();
      if (kondisiPos != null && kondisiPos.trim().isNotEmpty) request.fields['kondisi_pos'] = kondisiPos.trim();
      request.files.add(await http.MultipartFile.fromPath('foto', foto.path));

      streamed = await request.send().timeout(const Duration(seconds: 30));
    } catch (e) {
      _lemparErrorJaringan(e);
    }

    final resp = await http.Response.fromStream(streamed);
    final body = _decode(resp);
    _cekSesiKedaluwarsa(resp.statusCode);

    if (resp.statusCode != 201) {
      throw ApiException(
        (body?['message'] as String?) ?? 'Gagal mengirim pergantian shift (${resp.statusCode}).',
        statusCode: resp.statusCode,
        data: body,
      );
    }
    return body ?? {};
  }

  /// GET /api/shift — riwayat pergantian shift milik petugas yang login.
  /// Laravel mengembalikan hasil ->paginate(), jadi datanya ada di key
  /// "data".
  Future<List<Map<String, dynamic>>> riwayatShift() async {
    http.Response resp;
    try {
      resp = await _ulangSekali(() => http.get(_url('/shift'), headers: _headers(withJson: false)).timeout(_timeout));
    } catch (e) {
      _lemparErrorJaringan(e);
    }

    final body = _decode(resp);
    _cekSesiKedaluwarsa(resp.statusCode);

    if (resp.statusCode != 200) {
      throw ApiException((body?['message'] as String?) ?? 'Gagal mengambil riwayat shift.', statusCode: resp.statusCode);
    }
    final list = (body?['data'] as List?) ?? [];
    return list.cast<Map<String, dynamic>>();
  }

  // ======================================================================
  // IZIN SAKIT
  // ======================================================================

  /// POST /api/izin (multipart). Tanggal dikirim format 'yyyy-MM-dd'.
  Future<Map<String, dynamic>> ajukanIzin({
    required DateTime tanggalMulai,
    required DateTime tanggalSelesai,
    String? keterangan,
    required File fileSuratDokter,
  }) async {
    String fmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    http.StreamedResponse streamed;
    try {
      final request = http.MultipartRequest('POST', _url('/izin'))
        ..headers.addAll(_headers(withJson: false))
        ..fields['tanggal_mulai'] = fmt(tanggalMulai)
        ..fields['tanggal_selesai'] = fmt(tanggalSelesai);
      if (keterangan != null && keterangan.trim().isNotEmpty) {
        request.fields['keterangan'] = keterangan.trim();
      }
      request.files.add(await http.MultipartFile.fromPath('file_surat_dokter', fileSuratDokter.path));

      streamed = await request.send().timeout(const Duration(seconds: 30));
    } catch (e) {
      _lemparErrorJaringan(e);
    }

    final resp = await http.Response.fromStream(streamed);
    final body = _decode(resp);
    _cekSesiKedaluwarsa(resp.statusCode);

    if (resp.statusCode != 201) {
      throw ApiException(
        (body?['message'] as String?) ?? 'Gagal mengirim pengajuan izin (${resp.statusCode}).',
        statusCode: resp.statusCode,
        data: body,
      );
    }
    return body ?? {};
  }

  /// GET /api/izin — riwayat & status pengajuan izin milik petugas yang
  /// login (menunggu/disetujui/ditolak + catatan_admin kalau ditolak).
  Future<List<Map<String, dynamic>>> riwayatIzin() async {
    http.Response resp;
    try {
      resp = await _ulangSekali(() => http.get(_url('/izin'), headers: _headers(withJson: false)).timeout(_timeout));
    } catch (e) {
      _lemparErrorJaringan(e);
    }

    final body = _decode(resp);
    _cekSesiKedaluwarsa(resp.statusCode);

    if (resp.statusCode != 200) {
      throw ApiException((body?['message'] as String?) ?? 'Gagal mengambil riwayat izin.', statusCode: resp.statusCode);
    }
    final list = (body?['data'] as List?) ?? [];
    return list.cast<Map<String, dynamic>>();
  }

  // ======================================================================
  // PETUGAS (buat dropdown rekan jaga — dipakai fitur Shift)
  // ======================================================================

  Future<List<Map<String, dynamic>>> daftarPetugas() async {
    http.Response resp;
    try {
      resp = await _ulangSekali(() => http.get(_url('/petugas'), headers: _headers(withJson: false)).timeout(_timeout));
    } catch (e) {
      _lemparErrorJaringan(e);
    }

    final body = _decode(resp);
    _cekSesiKedaluwarsa(resp.statusCode);

    if (resp.statusCode != 200) {
      throw ApiException((body?['message'] as String?) ?? 'Gagal mengambil daftar petugas.', statusCode: resp.statusCode);
    }

    final list = (body?['petugas'] as List?) ?? [];
    return list.cast<Map<String, dynamic>>();
  }

  // ======================================================================
  // HELPER
  // ======================================================================

  Map<String, dynamic>? _decode(http.Response resp) {
    if (resp.body.isEmpty) return null;
    try {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// 401 cuma mungkin berarti satu hal di sistem ini: token sudah dicabut
  /// (logout di device lain / token lama dari sesi sebelumnya). Lempar
  /// pesan khusus supaya UI tahu harus balik ke layar Login, bukan cuma
  /// menampilkan error generik.
  void _cekSesiKedaluwarsa(int statusCode) {
    if (statusCode == 401) {
      _token = null;
      throw ApiException('Sesi Anda berakhir. Silakan login ulang.', statusCode: 401);
    }
  }
}
