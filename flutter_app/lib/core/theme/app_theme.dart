import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// ألوان سهلة: أخضر المشهد الأيزومتري + أصفر الدراجة (مطابق للتصميم الجديد).
abstract final class SahlaColors {
  static const Color green = Color(0xFF1F9D55);
  static const Color greenDeep = Color(0xFF0E5B34);
  static const Color greenNight = Color(0xFF0A3D24);
  static const Color greenSoft = Color(0xFFE8F6EE);
  static const Color greenMid = Color(0xFF6FCF97);
  static const Color yellow = Color(0xFFF6B800);
  static const Color ink = Color(0xFF14231B);
  static const Color inkSoft = Color(0xFF5B6B62);
  static const Color line = Color(0xFFDDE8E1);
  static const Color danger = Color(0xFFD64545);
  static const Color warn = Color(0xFFE09A00);
}

/// ثيم Material 3 بخط IBM Plex Sans Arabic، فاتح وداكن.
abstract final class AppTheme {
  static const String fontFamily = 'IBMPlexSansArabic';

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness b) {
    final dark = b == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: SahlaColors.green,
      brightness: b,
      primary: dark ? SahlaColors.greenMid : SahlaColors.green,
      onPrimary: dark ? SahlaColors.greenNight : Colors.white,
      secondary: SahlaColors.yellow,
      onSecondary: SahlaColors.ink,
      error: SahlaColors.danger,
      surface: dark ? const Color(0xFF0F1C15) : Colors.white,
      onSurface: dark ? const Color(0xFFE6F1EA) : SahlaColors.ink,
    );
    final radius = BorderRadius.circular(14);
    OutlineInputBorder border(Color c, [double w = 1]) =>
        OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c, width: w));
    final line = dark ? const Color(0xFF254033) : SahlaColors.line;

    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: dark ? const Color(0xFF0A130E) : const Color(0xFFF5FAF7),
      visualDensity: VisualDensity.adaptivePlatformDensity,
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? const Color(0xFF0F1C15) : Colors.white,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 1,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w700,
          fontSize: 18,
          color: scheme.onSurface,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF13241A) : const Color(0xFFF1F7F3),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: border(line),
        enabledBorder: border(line),
        focusedBorder: border(scheme.primary, 2),
        errorBorder: border(scheme.error),
        focusedErrorBorder: border(scheme.error, 2),
        hintStyle: TextStyle(color: scheme.onSurface.withValues(alpha: .45)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontFamily: fontFamily, fontWeight: FontWeight.w700, fontSize: 16),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          shape: RoundedRectangleBorder(borderRadius: radius),
          side: BorderSide(color: line),
          textStyle: const TextStyle(fontFamily: fontFamily, fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          textStyle: const TextStyle(fontFamily: fontFamily, fontWeight: FontWeight.w600),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: DividerThemeData(color: line, space: 1),
      pageTransitionsTheme: const PageTransitionsTheme(builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: ZoomPageTransitionsBuilder(),
      }),
    );
  }
}
