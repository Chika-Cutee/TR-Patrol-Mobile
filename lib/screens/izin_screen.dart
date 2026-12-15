import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';
import '../services/api_service.dart';
import '../theme.dart';

/// Fitur Izin Sakit: pilih tanggal mulai/selesai, catatan opsional,
/// lampirkan surat dokter (PDF), kirim — status awal selalu "menunggu"
/// sampai disetujui/ditolak Admin/Korlap lewat dashboard web.
class IzinScreen extends StatefulWidget {
  const IzinScreen({super.key});

  @override
  State<IzinScreen> createState() => _IzinScreenState();
}

class _IzinScreenState extends State<IzinScreen> {
  DateTime? _tanggalMulai;
  DateTime? _tanggalSelesai;
  final _keteranganCtrl = TextEditingController();
  File? _fileSurat;
  String? _namaFileSurat;

  bool _sedangKirim = false;
  String? _pesanError;
  String? _pesanSukses;

  final _fmtTanggal = DateFormat('dd-MM-yyyy');

  Future<void> _pilihTanggal({required bool mulai}) async {
    final awal = mulai ? (_tanggalMulai ?? DateTime.now()) : (_tanggalSelesai ?? _tanggalMulai ?? DateTime.now());
    final hasil = await showDatePicker(
      context: context,
      initialDate: awal,
      firstDate: DateTime.now().subtract(const Duration(days: 7)),
      lastDate: DateTime.now().add(const Duration(days: 90)),
    );
    if (hasil == null) return;
    setState(() {
      if (mulai) {
        _tanggalMulai = hasil;
        if (_tanggalSelesai != null && _tanggalSelesai!.isBefore(hasil)) {
          _tanggalSelesai = null;
        }
      } else {
        _tanggalSelesai = hasil;
      }
    });
  }

  Future<void> _pilihFile() async {
    final hasil = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (hasil == null || hasil.files.single.path == null) return;
    setState(() {
      _fileSurat = File(hasil.files.single.path!);
      _namaFileSurat = hasil.files.single.name;
    });
  }

  Future<void> _kirim() async {
    setState(() {
      _pesanError = null;
      _pesanSukses = null;
    });

    if (_tanggalMulai == null || _tanggalSelesai == null) {
      setState(() => _pesanError = 'Tanggal mulai & selesai wajib diisi.');
      return;
    }
    if (_fileSurat == null) {
      setState(() => _pesanError = 'Surat dokter (PDF) wajib dilampirkan.');
      return;
    }

    setState(() => _sedangKirim = true);
    try {
      final hasil = await ApiService.instance.ajukanIzin(
        tanggalMulai: _tanggalMulai!,
        tanggalSelesai: _tanggalSelesai!,
        keterangan: _keteranganCtrl.text,
        fileSuratDokter: _fileSurat!,
      );
      if (!mounted) return;
      setState(() {
        _pesanSukses = (hasil['message'] as String?) ?? 'Pengajuan izin berhasil dikirim.';
        _tanggalMulai = null;
        _tanggalSelesai = null;
        _fileSurat = null;
        _namaFileSurat = null;
        _keteranganCtrl.clear();
      });
    } on ApiException catch (e) {
      setState(() => _pesanError = e.message);
    } finally {
      if (mounted) setState(() => _sedangKirim = false);
    }
  }

  Future<void> _lihatRiwayat() async {
    List<Map<String, dynamic>> riwayat = [];
    String? error;
    try {
      riwayat = await ApiService.instance.riwayatIzin();
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        expand: false,
        builder: (ctx, scrollCtrl) {
          if (error != null) {
            return Center(child: Text(error!, style: const TextStyle(color: Colors.red)));
          }
          if (riwayat.isEmpty) {
            return const Center(child: Text('Belum ada riwayat pengajuan izin.'));
          }
          return ListView.separated(
            controller: scrollCtrl,
            padding: const EdgeInsets.all(12),
            itemCount: riwayat.length,
            separatorBuilder: (_, __) => const Divider(),
            itemBuilder: (ctx, i) {
              final r = riwayat[i];
              final mulai = DateTime.tryParse((r['tanggal_mulai'] as String?) ?? '');
              final selesai = DateTime.tryParse((r['tanggal_selesai'] as String?) ?? '');
              final status = (r['status_persetujuan'] as String?) ?? 'menunggu';
              final catatanAdmin = r['catatan_admin'] as String?;

              Color warna;
              switch (status) {
                case 'disetujui':
                  warna = Colors.green;
                  break;
                case 'ditolak':
                  warna = Colors.red;
                  break;
                default:
                  warna = Colors.orange;
              }

              return ListTile(
                leading: Icon(Icons.description_outlined, color: warna),
                title: Text(
                  mulai != null && selesai != null
                      ? '${_fmtTanggal.format(mulai)} s/d ${_fmtTanggal.format(selesai)}'
                      : '-',
                ),
                subtitle: Text(
                  'Status: ${status[0].toUpperCase()}${status.substring(1)}'
                  '${catatanAdmin != null && catatanAdmin.isNotEmpty ? '\nCatatan Admin: $catatanAdmin' : ''}',
                ),
                isThreeLine: catatanAdmin != null && catatanAdmin.isNotEmpty,
              );
            },
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _keteranganCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Izin Sakit'),
        backgroundColor: Brand.navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.history), tooltip: 'Riwayat & Status', onPressed: _lihatRiwayat),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _pilihTanggal(mulai: true),
                    child: Text(_tanggalMulai == null ? 'Tanggal Mulai' : _fmtTanggal.format(_tanggalMulai!)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _pilihTanggal(mulai: false),
                    child: Text(_tanggalSelesai == null ? 'Tanggal Selesai' : _fmtTanggal.format(_tanggalSelesai!)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _keteranganCtrl,
              decoration: const InputDecoration(labelText: 'Keterangan (opsional)', border: OutlineInputBorder()),
              maxLines: 3,
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              icon: const Icon(Icons.attach_file),
              label: Text(_namaFileSurat ?? 'Lampirkan Surat Dokter (PDF)'),
              onPressed: _pilihFile,
            ),
            if (_pesanError != null) ...[
              const SizedBox(height: 16),
              Text(_pesanError!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
            ],
            if (_pesanSukses != null) ...[
              const SizedBox(height: 16),
              Text(_pesanSukses!, style: TextStyle(color: Colors.green[800], fontWeight: FontWeight.w600), textAlign: TextAlign.center),
            ],
            const SizedBox(height: 24),
            SizedBox(
              height: 50,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Brand.hijau, foregroundColor: Colors.white),
                onPressed: _sedangKirim ? null : _kirim,
                child: _sedangKirim
                    ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Kirim Pengajuan Izin', style: TextStyle(fontSize: 16)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
