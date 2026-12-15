import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../screens/login_screen.dart';

/// Dipakai dari AppBar manapun (Home, Patroli, Shift, Izin) supaya
/// perilaku logout seragam di semua layar — tidak ditulis ulang di tiap
/// file.
Future<void> konfirmasiDanLogout(BuildContext context) async {
  final konfirmasi = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Logout'),
      content: const Text('Keluar dari akun ini?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Logout')),
      ],
    ),
  );
  if (konfirmasi != true) return;

  await ApiService.instance.logout();
  if (!context.mounted) return;
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const LoginScreen()),
    (route) => false,
  );
}
