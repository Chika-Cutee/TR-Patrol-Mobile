import 'package:flutter/material.dart';
import 'services/api_service.dart';
import 'screens/login_screen.dart';
import 'screens/home_screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // (Opsional, untuk kebutuhan development di emulator)
  // SafeDevice.init(SafeDeviceConfig(mockLocationCheckEnabled: false));
  runApp(const AplikasiPatroli());
}

class AplikasiPatroli extends StatelessWidget {
  const AplikasiPatroli({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TR Patrol',
      debugShowCheckedModeBanner: false,
      // Warna brand: navy + hijau dari logo TR Patrol (lihat theme.dart).
      theme: temaTrPatrol(),
      home: const _LayarPembuka(),
    );
  }
}

/// Cuma nge-cek apakah ada sesi login tersimpan, lalu langsung lempar ke
/// layar yang sesuai. Sengaja tanpa animasi/splash fancy — cukup sebentar
/// karena cuma baca penyimpanan lokal, bukan panggil server.
class _LayarPembuka extends StatefulWidget {
  const _LayarPembuka();

  @override
  State<_LayarPembuka> createState() => _LayarPembukaState();
}

class _LayarPembukaState extends State<_LayarPembuka> {
  @override
  void initState() {
    super.initState();
    _cekSesi();
  }

  Future<void> _cekSesi() async {
    try {
      await ApiService.instance.muatDariPenyimpanan();
    } catch (_) {
      // Penyimpanan lokal gagal dibaca (mis. plugin belum terpasang benar).
      // Jangan macet di spinner selamanya — lanjut ke Login saja.
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ApiService.instance.sudahLogin ? const HomeScreen() : const LoginScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
