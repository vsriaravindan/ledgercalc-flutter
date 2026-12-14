import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// Animated integer flip for money figures. Counts old → new over 220 ms with an
/// ease-out curve so a balance change reads as motion, not a jump.
class AnimatedMoney extends StatefulWidget {
  const AnimatedMoney({
    super.key,
    required this.cents,
    required this.format,
    this.style,
    this.duration = const Duration(milliseconds: 260),
  });

  final int cents;
  final String Function(int cents) format;
  final TextStyle? style;
  final Duration duration;

  @override
  State<AnimatedMoney> createState() => _AnimatedMoneyState();
}

class _AnimatedMoneyState extends State<AnimatedMoney> with SingleTickerProviderStateMixin {
  late AnimationController _c;
  late int _from;
  late int _to;

  @override
  void initState() {
    super.initState();
    _from = widget.cents;
    _to = widget.cents;
    _c = AnimationController(vsync: this, duration: widget.duration, value: 1);
  }

  @override
  void didUpdateWidget(AnimatedMoney old) {
    super.didUpdateWidget(old);
    if (old.cents != widget.cents) {
      _from = _current;
      _to = widget.cents;
      _c.forward(from: 0);
    }
  }

  int get _current => (_from + (_to - _from) * Curves.easeOutCubic.transform(_c.value)).round();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Text(
        widget.format(_current),
        style: widget.style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
      ),
    );
  }
}

/// A thin progress ring used by budgets.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    required this.size,
    this.stroke,
    this.color,
    this.track,
    this.child,
  });

  final double value; // 0..1+, clamps for drawing
  final double size;
  final double? stroke;
  final Color? color;
  final Color? track;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final sw = stroke ?? size * 0.09;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RingPainter(
          value: value.clamp(0, 1),
          over: value > 1,
          stroke: sw,
          color: color ?? (value > 1 ? Palette.loss : Palette.violet),
          track: track ?? (dark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFE7EAF2)),
        ),
        child: Center(child: child),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.value,
    required this.over,
    required this.stroke,
    required this.color,
    required this.track,
  });

  final double value;
  final bool over;
  final double stroke;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = (size.shortestSide - stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: r);

    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = track,
    );

    if (value <= 0) return;
    final sweep = math.pi * 2 * value;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: math.pi * 1.5,
        colors: over
            ? [Palette.warn, Palette.loss]
            : [Palette.violet, Palette.cyan],
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect);
    canvas.drawArc(rect, -math.pi / 2, sweep, false, paint);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.over != over || old.color != color || old.track != track;
}

/// Horizontal metre with a target tick.
class Metre extends StatelessWidget {
  const Metre({
    super.key,
    required this.value,
    this.height = 6,
    this.color,
    this.track,
  });

  final double value;
  final double height;
  final Color? color;
  final Color? track;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final v = value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: Stack(
        children: [
          Container(
            height: height,
            color: track ?? (dark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFE7EAF2)),
          ),
          FractionallySizedBox(
            widthFactor: v,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              height: height,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: value > 1
                      ? [Palette.warn, Palette.loss]
                      : [color ?? Palette.violet, Palette.cyan],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
