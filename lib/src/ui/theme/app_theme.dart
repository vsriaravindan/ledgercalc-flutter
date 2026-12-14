import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'palette.dart';

/// Type families. Sora for structure, Inter for prose, JetBrains Mono for every
/// figure so columns line up.
class AppFonts {
  AppFonts._();
  static const display = 'Sora';
  static const body = 'Inter';
  static const mono = 'JetBrainsMono';
}

class AppTheme {
  AppTheme._();

  static ThemeData dark() => _build(Brightness.dark);
  static ThemeData light() => _build(Brightness.light);

  static bool isDark(Brightness b) => b == Brightness.dark;

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: Palette.violet,
      onPrimary: Colors.white,
      secondary: Palette.cyan,
      onSecondary: const Color(0xFF04121A),
      error: Palette.loss,
      onError: Colors.white,
      surface: dark ? Palette.canvas : const Color(0xFFF6F7FB),
      onSurface: dark ? Palette.ink : const Color(0xFF0B0D14),
    );

    final ink = dark ? Palette.ink : const Color(0xFF0B0D14);
    final inkDim = dark ? Palette.inkDim : const Color(0xFF5A6376);

    // Sora and JetBrains Mono ship no rupee sign, and ₹ is the default
    // currency, so every amount painted as an empty box before this list
    // existed. Inter and Space Grotesk do carry it, and the platform font is
    // the last resort for anything else.
    const fallback = <String>['Inter', 'SpaceGrotesk'];

    TextStyle t(
      double size,
      FontWeight weight, {
      String family = AppFonts.body,
      double spacing = 0,
      double height = 1.3,
      Color? color,
    }) =>
        TextStyle(
          fontFamily: family,
          fontFamilyFallback: fallback,
          fontSize: size,
          fontWeight: weight,
          letterSpacing: spacing,
          height: height,
          color: color ?? ink,
        );

    final text = TextTheme(
      displayLarge: t(46, FontWeight.w600, family: AppFonts.display, spacing: -1.4, height: 1.05),
      displayMedium: t(36, FontWeight.w600, family: AppFonts.display, spacing: -1.0, height: 1.08),
      displaySmall: t(28, FontWeight.w600, family: AppFonts.display, spacing: -0.7, height: 1.1),
      headlineMedium: t(22, FontWeight.w600, family: AppFonts.display, spacing: -0.4),
      headlineSmall: t(19, FontWeight.w600, family: AppFonts.display, spacing: -0.3),
      titleLarge: t(17, FontWeight.w600, family: AppFonts.display, spacing: -0.2),
      titleMedium: t(15, FontWeight.w500, spacing: -0.1),
      titleSmall: t(13, FontWeight.w500),
      bodyLarge: t(15, FontWeight.w400, height: 1.45),
      bodyMedium: t(13.5, FontWeight.w400, height: 1.45),
      bodySmall: t(12, FontWeight.w400, height: 1.4, color: inkDim),
      labelLarge: t(13, FontWeight.w600, spacing: 0.1),
      labelMedium: t(11.5, FontWeight.w500, spacing: 0.3, color: inkDim),
      labelSmall: t(10.5, FontWeight.w500, spacing: 0.8, color: inkDim),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark ? Palette.canvas : const Color(0xFFF6F7FB),
      canvasColor: dark ? Palette.canvas : const Color(0xFFF6F7FB),
      fontFamily: AppFonts.body,
      textTheme: text,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      dividerTheme: DividerThemeData(
        color: dark ? Palette.line : const Color(0xFFE3E6EF),
        space: 1,
        thickness: 1,
      ),
      iconTheme: IconThemeData(color: ink, size: 20),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(color: ink),
        systemOverlayStyle: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: dark ? Palette.canvasLift : Colors.white,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: dark ? Palette.canvasLift : Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        showDragHandle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: dark ? Palette.surfaceHigh : const Color(0xFFEFF1F7),
        hintStyle: TextStyle(fontFamily: AppFonts.body, color: dark ? Palette.inkFaint : const Color(0xFF9AA3B8), fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Metrics.r12),
          borderSide: BorderSide(color: dark ? Palette.line : const Color(0xFFE3E6EF)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Metrics.r12),
          borderSide: BorderSide(color: dark ? Palette.line : const Color(0xFFE3E6EF)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Metrics.r12),
          borderSide: const BorderSide(color: Palette.violet, width: 1.4),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: dark ? Palette.surfaceHigh : const Color(0xFF14161F),
        contentTextStyle: TextStyle(
          fontFamily: AppFonts.body,
          fontSize: 13,
          color: Colors.white.withValues(alpha: 0.92),
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Metrics.r12)),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
        elevation: 0,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(Color(0x33FFFFFF)),
        radius: const Radius.circular(8),
        thickness: const WidgetStatePropertyAll(4),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: Palette.cyan,
        selectionColor: Palette.violet.withValues(alpha: 0.35),
        selectionHandleColor: Palette.cyan,
      ),
    );
  }
}

/// Families to fall back to when the display or mono face has no glyph.
/// Sora and JetBrains Mono both lack the rupee sign (U+20B9), which is this
/// app's default currency, so a style that names them must carry this list or
/// every amount renders as an empty box. Inter and Space Grotesk carry it.
const List<String> kMonoFallback = ['Inter', 'SpaceGrotesk'];
