import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../theme/palette.dart';

/// Buttons and pressable surfaces. Springs 0.97 → 1.0 on release, 140 ms.
enum BtnKind { primary, ghost, quiet, danger }

class Btn3 extends StatefulWidget {
  const Btn3({
    super.key,
    required this.label,
    this.onTap,
    this.kind = BtnKind.primary,
    this.icon,
    this.expand = false,
    this.height = 48,
    this.busy = false,
    this.semanticLabel,
    this.labelSize = 14,
  });

  final String label;
  final VoidCallback? onTap;
  final BtnKind kind;
  final Widget? icon;
  final bool expand;
  final double height;
  final bool busy;
  final String? semanticLabel;

  /// Visible label size. Accessibility text is [semanticLabel] or [label] and
  /// is unaffected, so a narrow button can fit the whole visual word.
  final double labelSize;

  @override
  State<Btn3> createState() => _Btn3State();
}

class _Btn3State extends State<Btn3> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.onTap != null && !widget.busy;

    late final Color fg;
    late final Gradient? grad;
    late final Color bg;
    late final Border? border;

    switch (widget.kind) {
      case BtnKind.primary:
        fg = Colors.white;
        grad = Palette.accentGradient;
        bg = Colors.transparent;
        border = null;
      case BtnKind.ghost:
        fg = dark ? Palette.ink : const Color(0xFF1A1D26);
        grad = null;
        bg = dark ? Colors.white.withValues(alpha: 0.06) : Colors.white;
        border = Border.all(color: dark ? Palette.lineStrong : const Color(0xFFDDE2EC));
      case BtnKind.quiet:
        fg = dark ? Palette.inkDim : const Color(0xFF4A5265);
        grad = null;
        bg = Colors.transparent;
        border = null;
      case BtnKind.danger:
        fg = Palette.loss;
        grad = null;
        bg = Palette.loss.withValues(alpha: dark ? 0.10 : 0.08);
        border = Border.all(color: Palette.loss.withValues(alpha: 0.35));
    }

    Widget inner = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.busy)
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 1.8, color: fg),
          )
        else if (widget.icon != null)
          IconTheme(data: IconThemeData(color: fg, size: 18), child: widget.icon!),
        if ((widget.busy || widget.icon != null) && widget.label.isNotEmpty)
          const SizedBox(width: 8),
        if (widget.label.isNotEmpty)
          Flexible(
            child: Text(
              widget.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: widget.labelSize,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
                color: fg,
              ),
            ),
          ),
      ],
    );

    Widget button = Container(
      height: widget.height,
      alignment: Alignment.center,
      // A narrow half-width button keeps its label readable instead of
      // pushing the row past its constraint.
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: grad == null ? bg : null,
        gradient: grad,
        borderRadius: BorderRadius.circular(Metrics.r16),
        border: border,
        boxShadow: widget.kind == BtnKind.primary && enabled
            ? [
                BoxShadow(
                  color: Palette.violet.withValues(alpha: 0.35),
                  blurRadius: 22,
                  spreadRadius: -8,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: inner,
    );

    if (widget.expand) button = SizedBox(width: double.infinity, child: button);

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel ?? widget.label,
      // The painted label is decoration; without this the reader announces it
      // twice ("Add as expense, Add as expense").
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        onTapUp: enabled
            ? (_) {
                setState(() => _down = false);
                HapticFeedback.selectionClick();
                widget.onTap!();
              }
            : null,
        child: AnimatedScale(
          scale: _down ? 0.972 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 120),
            opacity: enabled ? 1 : 0.45,
            child: button,
          ),
        ),
      ),
    );
  }
}

/// A compact icon button on a glass plate.
class IconBtn extends StatelessWidget {
  const IconBtn({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.size = 40,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final b = Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: active
                ? Palette.violet.withValues(alpha: 0.18)
                : (dark ? Colors.white.withValues(alpha: 0.05) : Colors.white),
            shape: BoxShape.circle,
            border: Border.all(
              color: active ? Palette.violet.withValues(alpha: 0.5) : (dark ? Palette.line : const Color(0xFFE1E5EE)),
            ),
          ),
          child: Icon(
            icon,
            size: size * 0.46,
            color: active ? Palette.violet : (dark ? Palette.inkDim : const Color(0xFF4A5265)),
          ),
        ),
      ),
    );
    if (tooltip == null) return b;
    return Tooltip(message: tooltip!, child: b);
  }
}
