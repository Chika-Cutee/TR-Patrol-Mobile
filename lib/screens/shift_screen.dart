import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../services/api_service.dart';
import '../theme.dart';

/// Fitur Pergantian Shift: pilih Pagi/Malam, (kalau Pagi) pilih rekan
/// jaga, isi situasi/inventaris/pos jaga (opsional — ada default dari
/// server kalau dikosongkan), ambil foto, lalu kirim. Hasilnya langsung
/// berupa teks "Berita Acara Serah Terima" siap disalin (menggantikan
/// cara lama ketik manual di WhatsApp).
class ShiftScreen extends StatefulWidget {
  const ShiftScreen({super.key});

  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  String _jenisShift = 'Pagi';
  List<Map<String, dynamic>> _daftarPetugas = [];
  int? _idRekan;
  bool _memuatPetugas = true;
  String? _errorPetugas;

  final _situasiCtrl = TextEditingController();
  final _inventarisCtrl = TextEditingController();
  final _kondisiPosCtrl = TextEditingController();

  File? _foto;
  bool _sedangKirim = false;
  String? _pesanError;

  @override
  void initState() {
    super.initState();
    _muatDaftarPetugas();
  }

  Future<void> _muatDaftarPetugas() async {
    setState(() {
      _memuatPetugas = true;
      _errorPetugas = null;
    });
    try {
      final daftar = await ApiService.instance.daftarPetugas();
      if (!mounted) return;
      setState(() => _daftarPetugas = daftar);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _errorPetugas = e.message);
    } finally {
      if (mounted) setState(() => _memuatPetugas = false);
    }
  }

  Future<void> _ambilFoto() async {
    final picker = ImagePicker();
    final foto = await picker.pickImage(source: ImageSource.camera);
    if (foto != null) setState(() => _foto = File(foto.path));
  }

  Future<void> _kirim() async {
    setState(() => _pesanError = null);

    if (_jenisShift == 'Pagi' && _idRekan == null) {
      setState(() => _pesanError = 'Shift Pagi wajib memilih rekan jaga.');
      return;
    }
    if (_foto == null) {
      setState(() => _pesanError = 'Foto wajib diambil dulu.');
      return;
    }

    setState(() => _sedangKirim = true);
    try {
      final hasil = await ApiService.instance.ajukanShift(
        jenisShift: _jenisShift,
        idRekan: _jenisShift == 'Pagi' ? _idRekan : null,
        foto: _foto!,
        situasi: _situasiCtrl.text,
        inventaris: _inventarisCtrl.text,
        kondisiPos: _kondisiPosCtrl.text,
      );
      if (!mounted) return;
      await _tampilkanHasil(hasil);
      if (!mounted) return;
      setState(() {
        _foto = null;
        _idRekan = null;
        _situasiCtrl.clear();
        _inventarisCtrl.clear();
        _kondisiPosCtrl.clear();
      });
    } on ApiException catch (e) {
      setState(() => _pesanError = e.message);
    } finally {
      if (mounted) setState(() => _sedangKirim = false);
    }
  }

  Future<void> _tampilkanHasil(Map<String, dynamic> hasil) async {
    final pesan = (hasil['message'] as String?) ?? '';
    final dokumen = (hasil['dokumen_serah_terima'] as String?) ?? '';
    final terlambat = pesan.toUpperCase().contains('TERLAMBAT');

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(terlambat ? 'Tercatat — TERLAMBAT' : 'Berhasil — Tepat Waktu'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(pesan, style: TextStyle(fontWeight: FontWeight.bold, color: terlambat ? Colors.orange[800] : Colors.green[800])),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.grey[100], borderRadius: BorderRadius.circular(6)),
                  child: Text(dokumen, style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace')),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Salin Teks'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: dokumen));
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('Teks serah terima disalin — tinggal tempel ke WhatsApp.')),
              );
            },
          ),
          ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tutup')),
        ],
      ),
    );
  }

  Future<void> _lihatRiwayat() async {
    List<Map<String, dynamic>> riwayat = [];
    String? error;
    try {
      riwayat = await ApiService.instance.riwayatShift();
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
            return const Center(child: Text('Belum ada riwayat shift.'));
          }
          return ListView.separated(
            controller: scrollCtrl,
            padding: const EdgeInsets.all(12),
            itemCount: riwayat.length,
            separatorBuilder: (_, __) => const Divider(),
            itemBuilder: (ctx, i) {
              final r = riwayat[i];
              final waktu = DateTime.tryParse((r['waktu_shift'] as String?) ?? '');
              final status = (r['status'] as String?) ?? '-';
              return ListTile(
                leading: Icon(
                  r['jenis_shift'] == 'Pagi' ? Icons.wb_sunny_outlined : Icons.nightlight_outlined,
                  color: status == 'Terlambat' ? Colors.orange : Colors.green,
                ),
                title: Text('Shift ${r['jenis_shift']} — $status'),
                subtitle: Text(waktu != null ? DateFormat('dd-MM-yyyy HH:mm').format(waktu) : '-'),
              );
            },
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _situasiCtrl.dispose();
    _inventarisCtrl.dispose();
    _kondisiPosCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pergantian Shift'),
        backgroundColor: Brand.navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.history), tooltip: 'Riwayat', onPressed: _lihatRiwayat),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Jenis Shift', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Pagi', label: Text('Pagi'), icon: Icon(Icons.wb_sunny_outlined)),
                ButtonSegment(value: 'Malam', label: Text('Malam'), icon: Icon(Icons.nightlight_outlined)),
              ],
              selected: {_jenisShift},
              onSelectionChanged: (s) => setState(() {
                _jenisShift = s.first;
                _idRekan = null;
              }),
            ),
            if (_jenisShift == 'Pagi') ...[
              const SizedBox(height: 20),
              const Text('Rekan Jaga', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              if (_memuatPetugas)
                const Center(child: CircularProgressIndicator())
              else if (_errorPetugas != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_errorPetugas!, style: const TextStyle(color: Colors.red)),
                    TextButton(onPressed: _muatDaftarPetugas, child: const Text('Coba lagi')),
                  ],
                )
              else
                DropdownButtonFormField<int>(
                  value: _idRekan,
                  decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Pilih rekan jaga'),
                  items: _daftarPetugas
                      .map((p) => DropdownMenuItem<int>(
                            value: (p['id_user'] as num).toInt(),
                            child: Text((p['nama_lengkap'] as String?) ?? (p['username'] as String? ?? '-')),
                          ))
                      .toList(),
                  onChanged: (v) => setState(() => _idRekan = v),
                ),
            ],
            const SizedBox(height: 20),
            const Text('Situasi, Inventaris & Pos Jaga (opsional)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(
              controller: _situasiCtrl,
              decoration: const InputDecoration(labelText: 'Situasi', hintText: 'default: Tka', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _inventarisCtrl,
              decoration: const InputDecoration(labelText: 'Inventaris', hintText: 'default: Lengkap', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _kondisiPosCtrl,
              decoration: const InputDecoration(labelText: 'Pos Jaga', hintText: 'default: Bersih', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 20),
            if (_foto != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(_foto!, height: 220, width: double.infinity, fit: BoxFit.cover),
              ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.camera_alt_outlined),
              label: Text(_foto == null ? 'Ambil Foto' : 'Ambil Ulang Foto'),
              onPressed: _ambilFoto,
            ),
            if (_pesanError != null) ...[
              const SizedBox(height: 16),
              Text(_pesanError!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
            ],
            const SizedBox(height: 24),
            SizedBox(
              height: 50,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Brand.hijau, foregroundColor: Colors.white),
                onPressed: _sedangKirim ? null : _kirim,
                child: _sedangKirim
                    ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Kirim Pergantian Shift', style: TextStyle(fontSize: 16)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
