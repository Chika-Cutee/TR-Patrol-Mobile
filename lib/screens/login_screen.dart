import 'package:flutter/material.dart';
import '../services/api_service.dart';
import 'home_screen.dart';
import '../theme.dart';

/// Layar Login — sengaja dibuat sesederhana mungkin (sesuai arahan: ini
/// cuma dipakai satpam, bukan aplikasi konsumen). Tidak ada animasi,
/// cuma form standar + indikator loading saat menghubungi server.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _serverCtrl = TextEditingController();
  final _identitasCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _sedangProses = false;
  String? _pesanError;
  bool _lihatPassword = false;

  @override
  void initState() {
    super.initState();
    _muatAlamatServerTersimpan();
  }

  Future<void> _muatAlamatServerTersimpan() async {
    final tersimpan = await ApiService.instance.ambilBaseUrlTersimpan();
    if (!mounted) return;
    setState(() {
      // Placeholder contoh IP supaya petugas tahu formatnya, BUKAN alamat
      // yang benar-benar aktif — harus diganti sesuai IP WiFi laptop yang
      // sedang menjalankan "php artisan serve".
      _serverCtrl.text = tersimpan.isNotEmpty ? tersimpan : 'http://127.0.0.1:8000/api';
    });
  }

  Future<void> _prosesLogin() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _sedangProses = true;
      _pesanError = null;
    });

    try {
      await ApiService.instance.simpanBaseUrl(_serverCtrl.text);
      await ApiService.instance.login(
        identitas: _identitasCtrl.text.trim(),
        password: _passwordCtrl.text,
      );

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const HomeScreen()),
      );
    } on ApiException catch (e) {
      setState(() => _pesanError = e.message);
    } catch (e) {
      setState(() => _pesanError = 'Terjadi kesalahan tak terduga: $e');
    } finally {
      if (mounted) setState(() => _sedangProses = false);
    }
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _identitasCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Login Petugas'),
        backgroundColor: Brand.navy,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Image.asset(
                  'assets/images/logo-tr-patrol.png',
                  height: 150,
                  errorBuilder: (_, __, ___) => const Column(children: [
                    Icon(Icons.security, size: 72, color: Brand.navy),
                    Text('TR Patrol', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  ]),
                ),
                const Text(
                  'PT Tamaddun Riau',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Colors.black54),
                ),
                const SizedBox(height: 28),
                TextFormField(
                  controller: _serverCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Alamat Server',
                    hintText: 'http://192.168.1.5:8000/api',
                    helperText: 'IP laptop yang menjalankan backend, ganti kalau WiFi berubah.',
                    helperMaxLines: 2,
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.url,
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _identitasCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Username atau Email',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _passwordCtrl,
                  obscureText: !_lihatPassword,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(_lihatPassword ? Icons.visibility_off : Icons.visibility),
                      onPressed: () => setState(() => _lihatPassword = !_lihatPassword),
                    ),
                  ),
                  validator: (v) => (v == null || v.isEmpty) ? 'Wajib diisi' : null,
                  onFieldSubmitted: (_) => _prosesLogin(),
                ),
                if (_pesanError != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _pesanError!,
                    style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 24),
                SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Brand.hijau,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _sedangProses ? null : _prosesLogin,
                    child: _sedangProses
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('Login'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
