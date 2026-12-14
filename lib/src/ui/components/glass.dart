import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// A translucent panel with a 1px gradient hairline. This is the app's only
/// container: no drop shadows, no Material elevation.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = Metrics.r20,
    this.tint,
    this.borderGradient = true,
    this.onTap,
    this.glow = false,
    this.clip = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? tint;
  final bool borderGradient;
  final VoidCallback? onTap;
  final bool glow;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = tint ??
        (dark ? Palette.surface.withValues(alpha: 0.72) : Colors.white.withValues(alpha: 0.92));
    final border = dark ? Palette.line : const Color(0x14000000);

    Widget content = Padding(padding: padding, child: child);

    if (clip) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: content,
        ),
      );
    }

    Widget box = DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(radius),
        border: borderGradient && dark ? null : Border.all(color: border),
      ),
      child: content,
    );

    if (borderGradient && dark) {
      box = CustomPaint(
        painter: _HairlinePainter(radius),
        child: box,
      );
    }

    if (glow) {
      box = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: Palette.violet.withValues(alpha: 0.16),
              blurRadius: 28,
              spreadRadius: -6,
            ),
          ],
        ),
        child: box,
      );
    }

    if (onTap == null) return box;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        child: box,
      ),
    );
  }
}

class _HairlinePainter extends CustomPainter {
  _HairlinePainter(this.radius);
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
      Radius.circular(radius),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = Palette.hairlineGradient.createShader(Offset.zero & size);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_HairlinePainter old) => old.radius != radius;
}

/// Small uppercase label used above values.
class MicroLabel extends StatelessWidget {
  const MicroLabel(this.text, {super.key, this.color, this.letterSpacing = 1.4});

  final String text;
  final Color? color;
  final double letterSpacing;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 10,
        height: 1.1,
        letterSpacing: letterSpacing,
        fontWeight: FontWeight.w600,
        color: color ?? (dark ? Palette.inkFaint : const Color(0xFF8A93A6)),
      ),
    );
  }
}

/// Section heading with an optional trailing action.
class SectionHead extends StatelessWidget {
  const SectionHead(this.title, {super.key, this.trailing, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.titleLarge),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: t.bodySmall),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Pill chip.
class Chip3 extends StatelessWidget {
  const Chip3({
    super.key,
    required this.label,
    this.selected = false,
    this.accent = Palette.violet,
    this.onTap,
    this.icon,
    this.dense = false,
  });

  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback? onTap;
  final Widget? icon;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          padding: EdgeInsets.symmetric(horizontal: dense ? 10 : 13, vertical: dense ? 7 : 9),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: dark ? 0.20 : 0.14)
                : (dark ? Colors.white.withValues(alpha: 0.04) : Colors.white),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.65)
                  : (dark ? Palette.line : const Color(0xFFE1E5EE)),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[icon!, const SizedBox(width: 6)],
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: dense ? 12 : 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected
                      ? (dark ? Palette.ink : accent)
                      : (dark ? Palette.inkDim : const Color(0xFF4A5265)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
