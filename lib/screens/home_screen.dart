import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../utils/logout_helper.dart';
import 'patroli_screen.dart';
import 'shift_screen.dart';
import 'izin_screen.dart';
import '../theme.dart';

/// Menu utama setelah login. Sengaja cuma daftar menu polos — tidak ada
/// dashboard/statistik/animasi, karena yang dipakai cuma satpam di
/// lapangan dan yang penting cepat dibuka.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _nama = '';

  @override
  void initState() {
    super.initState();
    ApiService.instance.namaLengkapTersimpan.then((nama) {
      if (mounted) setState(() => _nama = nama ?? '');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Image.asset('assets/images/logo-shield.png', height: 30, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
          const SizedBox(width: 10),
          const Text('TR Patrol'),
        ]),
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
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _nama.isEmpty ? 'Selamat bertugas.' : 'Selamat bertugas, $_nama.',
                style: const TextStyle(fontSize: 16, color: Colors.black54),
              ),
              const SizedBox(height: 24),
              _MenuTile(
                icon: Icons.qr_code_scanner,
                label: 'Patroli',
                subtitle: 'Scan QR titik patroli & kirim laporan foto',
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PatroliScreen())),
              ),
              const SizedBox(height: 12),
              _MenuTile(
                icon: Icons.swap_horiz,
                label: 'Pergantian Shift',
                subtitle: 'Serah terima tugas jaga Pagi/Malam',
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ShiftScreen())),
              ),
              const SizedBox(height: 12),
              _MenuTile(
                icon: Icons.sick_outlined,
                label: 'Izin Sakit',
                subtitle: 'Ajukan izin & lihat status persetujuan',
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IzinScreen())),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback onTap;

  const _MenuTile({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Icon(icon, size: 32, color: Brand.navy),
        title: Text(label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
