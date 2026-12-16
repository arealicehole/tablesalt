import 'package:flutter/material.dart';

/// Salt-white accent used across the app.
const Color kSaltWhite = Color(0xFFF2F5F7);

/// Material 3 dark theme with a salt-white seed accent.
final ThemeData appTheme = _build();

ThemeData _build() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    colorScheme: const ColorScheme.dark(
      primary: kSaltWhite,
      onPrimary: Colors.black87,
      secondary: kSaltWhite,
      onSecondary: Colors.black87,
      surface: Color(0xFF121417),
      error: Color(0xFFCF6679),
    ),
    scaffoldBackgroundColor: const Color(0xFF0B0D10),
    appBarTheme: const AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      backgroundColor: Color(0xFF0B0D10),
    ),
    cardTheme: CardThemeData(
      color: const Color(0xFF16191E),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xFF121417),
      indicatorColor: kSaltWhite.withValues(alpha: 0.16),
      elevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF16191E),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
  );
}