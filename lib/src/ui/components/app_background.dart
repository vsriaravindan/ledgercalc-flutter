import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// The canvas: near-black, a faint technical grid, and two washes of accent
/// light that drift with the scroll offset. Static enough to stay cheap.
class AppBackground extends StatelessWidget {
  const AppBackground({
    super.key,
    required this.child,
    this.scroll = 0,
    this.accent = Palette.violet,
  });

  final Widget child;
  final double scroll;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: dark ? Palette.canvas : const Color(0xFFF6F7FB),
          ),
        ),
        Positioned.fill(
          child: CustomPaint(
            painter: _BackdropPainter(
              dark: dark,
              scroll: scroll,
              accent: accent,
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter({required this.dark, required this.scroll, required this.accent});

  final bool dark;
  final double scroll;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (dark) {
      // glow 1 — top right
      final g1 = Paint()
        ..shader = RadialGradient(
          colors: [accent.withValues(alpha: 0.22), accent.withValues(alpha: 0.0)],
        ).createShader(
          Rect.fromCircle(center: Offset(size.width * 0.86, 40), radius: size.width * 0.85),
        );
      canvas.drawRect(Offset.zero & size, g1);

      // glow 2 — lower left, cyan, moves slowly with scroll
      final cy = size.height * 0.55 - (scroll * 0.06).clamp(-80.0, 80.0);
      final g2 = Paint()
        ..shader = RadialGradient(
          colors: [Palette.cyan.withValues(alpha: 0.10), Palette.cyan.withValues(alpha: 0.0)],
        ).createShader(
          Rect.fromCircle(center: Offset(-size.width * 0.1, cy), radius: size.width * 0.7),
        );
      canvas.drawRect(Offset.zero & size, g2);

      // technical grid
      final grid = Paint()
        ..color = Colors.white.withValues(alpha: 0.022)
        ..strokeWidth = 1;
      const step = 44.0;
      final dy = scroll % step;
      for (var x = 0.0; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
      }
      for (var y = -step; y < size.height + step; y += step) {
        canvas.drawLine(Offset(0, y + dy), Offset(size.width, y + dy), grid);
      }

      // top fade so the grid never competes with the header
      final fade = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            (const Color(0xFF05060B)).withValues(alpha: 0.85),
            const Color(0x0005060B),
          ],
          stops: const [0, 0.28],
        ).createShader(Offset.zero & size);
      canvas.drawRect(Offset.zero & size, fade);
    } else {
      final g = Paint()
        ..shader = RadialGradient(
          colors: [accent.withValues(alpha: 0.10), accent.withValues(alpha: 0.0)],
        ).createShader(Rect.fromCircle(center: Offset(size.width * 0.9, 0), radius: size.width));
      canvas.drawRect(Offset.zero & size, g);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.scroll != scroll || old.dark != dark || old.accent != accent;
}
