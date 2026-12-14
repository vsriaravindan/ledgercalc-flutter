import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// LedgerCalc 2.0 palette.
///
/// One accent ramp (violet → cyan), never Material purple. Depth comes from
/// layered translucency and hairline gradient borders, not from drop shadows.
class Palette {
  Palette._();

  // canvas — near black, slightly blue
  static const canvas = Color(0xFF05060B);
  static const canvasLift = Color(0xFF090B12);
  static const surface = Color(0xFF0D101A);
  static const surfaceHigh = Color(0xFF121622);
  static const surfaceGlass = Color(0x14FFFFFF); // 8% white

  // hairlines
  static const line = Color(0x14FFFFFF);
  static const lineStrong = Color(0x26FFFFFF);
  static const lineFaint = Color(0x0AFFFFFF);

  // ink
  static const ink = Color(0xFFF2F4FA);
  static const inkDim = Color(0xFFAEB6C8);
  static const inkFaint = Color(0xFF78829A);

  // accent ramp
  static const violet = Color(0xFF7C5CFF);
  static const violetDeep = Color(0xFF5B2EE8);
  static const cyan = Color(0xFF22D3EE);
  static const teal = Color(0xFF2DD4BF);

  // semantic
  static const gain = Color(0xFF34E5A0);
  static const loss = Color(0xFFFF5C7A);
  static const warn = Color(0xFFFFB84D);

  static const accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [violet, cyan],
  );

  static const balanceGradient = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [Color(0xFFB69CFF), Color(0xFF7C5CFF), Color(0xFF22D3EE)],
  );

  static const hairlineGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0x33FFFFFF), Color(0x0AFFFFFF), Color(0x2E7C5CFF)],
  );

  /// Glow that sits behind the balance hero.
  static RadialGradient heroGlow({double opacity = 1}) => RadialGradient(
        colors: [
          violet.withValues(alpha: 0.20 * opacity),
          cyan.withValues(alpha: 0.05 * opacity),
          const Color(0x00000000),
        ],
        stops: const [0.0, 0.45, 1.0],
      );

  /// Deterministic accent for a category colour, kept out of the neon range so
  /// text on top stays readable.
  static Color tint(int hex, {double amount = 0.16}) =>
      Color(hex).withValues(alpha: amount);

  static Color mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

  static double _lum(Color c) => c.computeLuminance();

  /// Picks ink or near-black for text drawn on [bg].
  static Color on(Color bg) => _lum(bg) > 0.42 ? const Color(0xFF07080D) : ink;
}

/// Shared radii + spacing so every screen aligns to the same grid.
class Metrics {
  Metrics._();
  static const double r4 = 4;
  static const double r8 = 8;
  static const double r10 = 10;
  static const double r12 = 12;
  static const double r14 = 14;
  static const double r16 = 16;
  static const double r20 = 20;
  static const double r24 = 24;
  static const double r28 = 28;
  static const double pad = 18;
  static const double dockHeight = 68;
  static const double maxContentWidth = 560;

  static const List<Color> categoryColors = [
    Color(0xFF7C5CFF), // violet
    Color(0xFF22D3EE), // cyan
    Color(0xFF34E5A0), // green
    Color(0xFFFFB84D), // amber
    Color(0xFFFF7AB6), // pink
    Color(0xFF5B8CFF), // blue
    Color(0xFFB69CFF), // lilac
    Color(0xFFFF8A65), // coral
    Color(0xFF4DD0C4), // teal
    Color(0xFF9AA3B8), // grey
  ];

  static Color nth(int i) => categoryColors[i % categoryColors.length];

  static double clamp01(double v) => math.min(1, math.max(0, v));
}
