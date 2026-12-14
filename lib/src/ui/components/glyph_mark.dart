import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// Cheap deterministic hash so a category's icon never changes between runs.
int stableHash(String s) {
  var h = 0;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return h;
}

/// A deterministic abstract mark derived from [seed]: 4 vertices, rotated.
///
/// Used for category glyphs and the app icon so nothing looks like a stock
/// Material icon.
class GlyphMark extends StatelessWidget {
  const GlyphMark({
    super.key,
    required this.seed,
    this.size = 20,
    this.color,
    this.stroke = 1.6,
    this.filled = false,
  });

  final String seed;
  final double size;
  final Color? color;
  final double stroke;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Palette.ink;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _GlyphPainter(stableHash(seed), c, stroke, filled)),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.seed, this.color, this.stroke, this.filled);

  final int seed;
  final Color color;
  final double stroke;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final n = 3 + rnd.nextInt(3); // 3..5 points
    final pts = <Offset>[];
    for (var i = 0; i < n; i++) {
      final a = (i / n) * math.pi * 2 + rnd.nextDouble() * 0.5;
      final r = radius * (0.55 + rnd.nextDouble() * 0.45);
      pts.add(center + Offset(math.cos(a) * r, math.sin(a) * r));
    }
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    path.close();

    if (filled) {
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.9));
    } else {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeJoin = StrokeJoin.round
          ..color = color,
      );
      // one crossing line for a woven look
      if (n > 3) {
        canvas.drawLine(
          pts[0],
          pts[2],
          Paint()
            ..strokeWidth = stroke * 0.7
            ..color = color.withValues(alpha: 0.5),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.seed != seed || old.color != color || old.filled != filled || old.stroke != stroke;
}

/// Category glyph carried on its own tinted plate.
class CategoryPlate extends StatelessWidget {
  const CategoryPlate({
    super.key,
    required this.id,
    required this.colorHex,
    this.size = 38,
    this.solid = false,
  });

  final String id;
  final int colorHex;
  final double size;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final c = Color(colorHex);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: solid ? c : c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.32),
        border: Border.all(color: c.withValues(alpha: solid ? 0.9 : 0.32), width: 1),
      ),
      child: Center(
        child: GlyphMark(
          seed: id,
          size: size * 0.5,
          color: solid ? Palette.on(c) : c,
          stroke: size > 34 ? 1.7 : 1.5,
        ),
      ),
    );
  }
}
