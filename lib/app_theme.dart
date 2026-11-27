import 'package:flutter/material.dart';

/// OUTLET design system: deep dark blue surfaces, clean borders,
/// crisp high-contrast text and ONE subtle ice-blue accent.
class AppColors {
  AppColors._();

  static const Color bg = Color(0xFF070D19);
  static const Color surface = Color(0xFF0D182C);
  static const Color surface2 = Color(0xFF111E36);
  static const Color fieldBg = Color(0xFF0A1526);
  static const Color border = Color(0xFF1D2B47);
  static const Color text = Color(0xFFF2F6FF);
  static const Color textDim = Color(0xFF8FA0BF);
  /// Soft ice blue - reads premium on the dark navy surfaces without
  /// the loud "yellow highlighter" feel.
  static const Color accent = Color(0xFF9CC2F5);
  static const Color onAccent = Color(0xFF0B1526);
  static const Color danger = Color(0xFFFF6B6B);
  static const Color ok = Color(0xFF56C271);
  static const Color photoBg = Color(0xFF05080F);
  static const Color barOverlay = Color(0xB30D182C); // 70% surface
}

/// Formats a number as Indian rupees without trailing zeros.
String money(num v) {
  final d = v.toDouble();
  final s = d == d.roundToDouble() ? d.round().toString() : d.toStringAsFixed(2);
  return '\u20B9 $s';
}

class AppTheme {
  static OutlineInputBorder _outline(Color c, double r) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(r),
        borderSide: BorderSide(color: c, width: 1.3),
      );

  static ThemeData get dark {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppColors.bg,
      colorScheme: const ColorScheme.dark(
        primary: AppColors.accent,
        onPrimary: AppColors.onAccent,
        secondary: AppColors.accent,
        onSecondary: AppColors.onAccent,
        surface: AppColors.surface,
        onSurface: AppColors.text,
        error: AppColors.danger,
        onError: Colors.black,
        outline: AppColors.border,
      ),
      textTheme: const TextTheme(
        displaySmall: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: AppColors.text),
        headlineMedium: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.text),
        titleLarge: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.text),
        titleMedium: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.text),
        bodyLarge: TextStyle(fontSize: 18, color: AppColors.text, height: 1.35),
        bodyMedium: TextStyle(fontSize: 16, color: AppColors.text, height: 1.4),
        bodySmall: TextStyle(fontSize: 13.5, color: AppColors.textDim),
        labelLarge: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.text),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.text),
        iconTheme: IconThemeData(color: AppColors.text, size: 26),
        actionsIconTheme: IconThemeData(color: AppColors.text, size: 26),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: AppColors.accent,
        height: 62,
        iconTheme: WidgetStatePropertyAll(IconThemeData(color: AppColors.textDim, size: 23)),
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.text),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.onAccent,
          minimumSize: const Size.fromHeight(56),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.onAccent,
          minimumSize: const Size.fromHeight(54),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.text,
          side: const BorderSide(color: AppColors.border, width: 1.4),
          minimumSize: const Size.fromHeight(52),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.fieldBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: _outline(AppColors.border, 14),
        enabledBorder: _outline(AppColors.border, 14),
        focusedBorder: _outline(AppColors.accent, 14),
        hintStyle: const TextStyle(color: AppColors.textDim, fontSize: 16),
        labelStyle: const TextStyle(color: AppColors.textDim, fontSize: 16),
        errorStyle: const TextStyle(color: AppColors.danger, fontSize: 13.5),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20))),
        titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.text),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.surface2,
        contentTextStyle: const TextStyle(color: AppColors.text, fontSize: 15.5),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.border, thickness: 1),
      listTileTheme: const ListTileThemeData(iconColor: AppColors.text, textColor: AppColors.text),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.surface2,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, color: AppColors.text),
      ),
    );
  }
}
