import 'package:flutter/material.dart';

/// Web token: --bg
const Color kTsBg = Color(0xFF090C12);

/// Web token: --surface
const Color kTsSurface = Color(0xFF111620);

/// Web token: --surface-2
const Color kTsSurface2 = Color(0xFF171E2B);

/// Web token: --text
const Color kTsText = Color(0xFFF5F7FC);

/// Web token: --text-muted
const Color kTsMuted = Color(0xFFA4B1C6);

/// Web token: --text-dim
const Color kTsDim = Color(0xFF7C899F);

/// Web token: --gold
const Color kTsGold = Color(0xFFF2B83B);

/// Web token: --gold-soft
const Color kTsGoldSoft = Color(0x29F2B83B); // rgba(242,184,59,0.16)

/// Web token: --green
const Color kTsGreen = Color(0xFF34D9A5);

/// Web token: --red
const Color kTsRed = Color(0xFFF76876);

/// Web token: --blue
const Color kTsBlue = Color(0xFF6EA0FF);

/// Web token: --border
const Color kTsBorder = Color(0x14FFFFFF); // rgba(255,255,255,0.08)

/// Alias for primary seed — matches web --text.
const Color kSaltWhite = kTsText;

/// Material 3 dark theme seeded from TableSalt web chrome tokens.
final ThemeData appTheme = _build();

ThemeData _build() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    colorScheme: const ColorScheme.dark(
      primary: kSaltWhite,
      onPrimary: Color(0xFF0B0D10),
      primaryContainer: kTsGoldSoft,
      onPrimaryContainer: kTsText,
      secondary: kTsGold,
      onSecondary: Color(0xFF0B0D10),
      secondaryContainer: kTsSurface2,
      onSecondaryContainer: kTsText,
      surface: kTsSurface,
      onSurface: kTsText,
      surfaceContainerHigh: kTsSurface2,
      surfaceContainerHighest: Color(0xFF1C2433),
      outline: kTsDim,
      error: kTsRed,
      onError: kTsText,
      errorContainer: Color(0xFF3A1519),
      onErrorContainer: kTsText,
    ),
    scaffoldBackgroundColor: kTsBg,
    textTheme: base.textTheme.apply(
      bodyColor: kTsText,
      displayColor: kTsText,
      fontSizeFactor: 1.0,
    ).copyWith(
      bodyMedium: const TextStyle(fontSize: 15, height: 1.4, color: kTsText),
      bodySmall: const TextStyle(fontSize: 12, color: kTsMuted),
      titleMedium: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kTsText),
      titleSmall: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kTsText),
      labelMedium: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTsMuted),
    ),
    appBarTheme: const AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      backgroundColor: kTsBg,
      foregroundColor: kTsText,
      titleTextStyle: TextStyle(
        color: kTsText,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.02,
      ),
    ),
    cardTheme: CardThemeData(
      color: kTsSurface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: kTsBorder),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: kTsSurface,
      indicatorColor: kTsGoldSoft,
      elevation: 0,
      height: 62,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: selected ? kTsGold : kTsDim,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(color: selected ? kTsGold : kTsDim, size: 20);
      }),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: kTsBg,
      selectedColor: kTsGoldSoft,
      side: const BorderSide(color: kTsBorder),
      labelStyle: const TextStyle(color: kTsMuted, fontSize: 12, fontWeight: FontWeight.w600),
      secondaryLabelStyle: const TextStyle(color: kTsGold, fontSize: 12, fontWeight: FontWeight.w700),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kTsSurface2,
      hintStyle: const TextStyle(color: kTsMuted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: Color(0x24FFFFFF)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: Color(0x24FFFFFF)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: kTsGold),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: kTsGold,
      selectionColor: kTsGold.withValues(alpha: 0.35),
      selectionHandleColor: kTsGold,
    ),
  );
}
