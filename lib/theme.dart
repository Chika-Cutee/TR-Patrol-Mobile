import 'package:flutter/material.dart';

/// Warna merek TR Patrol, diambil dari logo (hijau + navy).
class Brand {
  static const navy = Color(0xFF12304F);
  static const navyGelap = Color(0xFF0C2038);
  static const hijau = Color(0xFF16A072);
  static const hijauGelap = Color(0xFF0F7F59);
  static const latar = Color(0xFFF1F5F4);
  static const teksRedup = Color(0xFF5B6E80);
}

/// Tema sederhana & konsisten: tanpa animasi tambahan, kontras jelas
/// (dipakai satpam di lapangan, sering di luar ruangan).
ThemeData temaTrPatrol() {
  final skema = ColorScheme.fromSeed(
    seedColor: Brand.navy,
    primary: Brand.navy,
    secondary: Brand.hijau,
    brightness: Brightness.light,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: skema,
    scaffoldBackgroundColor: Brand.latar,
    appBarTheme: const AppBarTheme(
      backgroundColor: Brand.navy,
      foregroundColor: Colors.white,
      elevation: 0,
      centerTitle: false,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: Brand.hijau,
        foregroundColor: Colors.white,
        minimumSize: const Size(64, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      filled: true,
      fillColor: Colors.white,
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFDCE5E2)),
      ),
    ),
  );
}
