import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../data/models.dart';
import '../../domain/category.dart';
import '../../domain/expr_engine.dart';
import '../../domain/money.dart';
import '../../state/ledger_store.dart';
import '../components/buttons.dart';
import '../components/figures.dart';
import '../components/glass.dart';
import '../components/glyph_mark.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';

/// The calculator: live preview, honest errors, a tape that is the only writer
/// of history, and one tap to commit the result into the ledger.
class CalcScreen extends StatefulWidget {
  const CalcScreen({super.key, required this.store});

  final LedgerStore store;

  @override
  State<CalcScreen> createState() => _CalcScreenState();
}

class _CalcScreenState extends State<CalcScreen> {
  LedgerStore get s => widget.store;

  static const _keys = <List<_Key>>[
    [_Key('AC', kind: _KeyKind.fn), _Key('(', kind: _KeyKind.fn), _Key(')', kind: _KeyKind.fn), _Key('÷', kind: _KeyKind.op)],
    [_Key('7'), _Key('8'), _Key('9'), _Key('×', kind: _KeyKind.op)],
    [_Key('4'), _Key('5'), _Key('6'), _Key('-', kind: _KeyKind.op)],
    [_Key('1'), _Key('2'), _Key('3'), _Key('+', kind: _KeyKind.op)],
    [_Key('√', kind: _KeyKind.fn), _Key('0'), _Key('.'), _Key('DEL', kind: _KeyKind.fn, icon: Icons.backspace_outlined)],
  ];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _topBar()),
            SliverToBoxAdapter(child: _display()),
            SliverToBoxAdapter(child: _keypad()),
            SliverToBoxAdapter(child: _commitRow()),
            SliverToBoxAdapter(child: _tape()),
            const SliverToBoxAdapter(child: SizedBox(height: 110)),
          ],
        );
      },
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 14, Metrics.pad, 8),
      child: Row(
        children: [
          const GlyphMark(seed: 'calculator', size: 18, color: Palette.violet, stroke: 1.5),
          const SizedBox(width: 9),
          Text('CALCULATOR', style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontFamily: 'Sora',
                fontFamilyFallback: kMonoFallback,
                letterSpacing: 2.6,
                fontWeight: FontWeight.w600,
                color: Palette.inkDim,
              )),
          const Spacer(),
          IconBtn(
            icon: Icons.undo_rounded,
            tooltip: 'Undo',
            size: 36,
            onTap: s.canUndo ? s.undo : null,
          ),
          const SizedBox(width: 8),
          IconBtn(
            icon: Icons.redo_rounded,
            tooltip: 'Redo',
            size: 36,
            onTap: s.canRedo ? s.redo : null,
          ),
        ],
      ),
    );
  }

  Widget _display() {
    final eval = s.eval;
    // An empty display is not an error: the engine reports "Nothing to
    // evaluate" for '', which used to paint a warning on a fresh calculator.
    //
    // Neither is an unfinished sum. Typing `2209*` on the way to `2209*3` is not
    // a mistake, and the amber "Expression ends too early" under the display
    // read as a failure for every operator anyone pressed. Incomplete input
    // shows the plain result line, exactly as if nothing had been typed yet.
    final err = (eval is Err && s.expression.isNotEmpty && !eval.incomplete)
        ? eval
        : null;
    final ok = eval is Ok ? eval : null;
    final preview = ok != null ? ok.value : s.preview;
    final idle = s.expression.isEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 6, Metrics.pad, 0),
      child: Glass(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        radius: Metrics.r24,
        glow: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            SizedBox(
              height: 58,
              child: Align(
                alignment: Alignment.centerRight,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Text(
                    s.expression.isEmpty ? '0' : s.expression,
                    style: TextStyle(
                      fontFamily: 'JetBrainsMono',
                      fontFamilyFallback: kMonoFallback,
                      fontSize: 26,
                      height: 1.15,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.6,
                      color: s.expression.isEmpty ? Palette.inkFaint : Palette.ink,
                    ),
                  ),
                ),
              ),
            ),
            Container(height: 1, color: Palette.lineFaint),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                if (err != null)
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        const Icon(Icons.info_outline_rounded, size: 15, color: Palette.warn),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            err.reason,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 13,
                              height: 1.3,
                              fontWeight: FontWeight.w500,
                              color: Palette.warn,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            '=',
                            style: TextStyle(
                              fontFamily: 'JetBrainsMono',
                              fontFamilyFallback: kMonoFallback,
                              fontSize: 18,
                              color: Palette.inkFaint,
                            ),
                          ),
                          const SizedBox(width: 10),
                          AnimatedMoney(
                            cents: preview?.cents ?? 0,
                            format: (c) => formatMoney(c, symbol: s.currencySymbol),
                            style: TextStyle(
                              fontFamily: 'Sora',
                              fontFamilyFallback: kMonoFallback,
                              fontSize: 34,
                              height: 1.1,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -1.2,
                              color: idle
                                  ? Palette.inkFaint
                                  : (preview != null && preview.cents < 0
                                      ? Palette.loss
                                      : Palette.ink),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _keypad() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 10, Metrics.pad, 0),
      child: Column(
        children: [
          for (final row in _keys)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  for (final k in row)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: _CalcKey(
                          keyDef: k,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            s.key(k.label);
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: _CalcKey(
                  keyDef: const _Key('%', kind: _KeyKind.fn),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    s.key('%');
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: _EqualsKey(
                  key: const ValueKey('calc-equals'),
                  onTap: () async {
                    HapticFeedback.mediumImpact();
                    await s.pressEquals();
                    // The tape is drawn from the snapshot, and pressEquals
                    // pushes the row without reloading it, so the new row
                    // stayed invisible until some later write happened.
                    await s.refresh();
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _commitRow() {
    final eval = s.eval;
    final enabled = eval is Ok && eval.value.cents > 0 && eval.value.cents.abs() > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 14, Metrics.pad, 0),
      child: Row(
        children: [
          Expanded(
            child: Btn3(
              label: 'Add as expense',
              kind: BtnKind.ghost,
              height: 46,
              labelSize: 13,
              icon: const Icon(Icons.north_east_rounded),
              onTap: enabled ? () => _commit(EntryType.expense) : null,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Btn3(
              label: 'Add as income',
              height: 46,
              labelSize: 13,
              icon: const Icon(Icons.south_west_rounded),
              onTap: enabled ? () => _commit(EntryType.income) : null,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _commit(EntryType type) async {
    final eval = s.eval;
    if (eval is! Ok) return;
    final cents = eval.value.cents.abs();
    if (cents == 0) {
      _toast('Nothing to add — the result is zero.');
      return;
    }
    final cat = Categories.forKind(type == EntryType.income ? CategoryKind.income : CategoryKind.expense).first;
    // commitEquals writes the ledger entry and the tape row together; adding
    // the entry here as well wrote every tap twice.
    final item = await s.commitEquals(type: type, categoryId: cat.id, note: s.expression);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    _toast(
      item == null
          ? 'Not added — the expression has an error.'
          : '${type == EntryType.income ? 'Income' : 'Expense'} of ${formatMoney(cents, symbol: s.currencySymbol)} added to ${cat.name}.',
    );
  }

  void _toast(String message) {
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 3)));
  }

  Widget _tape() {
    final tape = s.snapshot.tape;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 26, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHead(
            'Tape',
            subtitle: tape.isEmpty ? 'Results you commit appear here' : '${tape.length} of 200 kept',
            trailing: tape.isEmpty
                ? null
                : GestureDetector(
                    onTap: s.clearTape,
                    child: const Text(
                      'Clear',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Palette.cyan,
                      ),
                    ),
                  ),
          ),
          if (tape.isEmpty)
            Glass(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
              radius: Metrics.r16,
              child: Row(
                children: [
                  GlyphMark(seed: 'tape-empty', size: 26, color: Palette.inkFaint, stroke: 1.5),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      'Each calculation you commit is kept here, newest first, and stays after you close the app.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            )
          else
            Glass(
              padding: const EdgeInsets.symmetric(vertical: 6),
              radius: Metrics.r16,
              child: Column(
                children: [
                  for (var i = 0; i < tape.length; i++) ...[
                    if (i > 0) Container(height: 1, color: Palette.lineFaint),
                    _tapeRow(tape[i]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _tapeRow(CalcTapeItem item) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.expression,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
                fontSize: 12.5,
                color: Palette.inkDim,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            formatMoney(item.resultCents, symbol: s.currencySymbol),
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------- keys

/// What a screen reader says for a key. The glyphs alone are ambiguous
/// ("×" reads as "multiplication sign"), so every operator gets a word.
String _spokenLabel(_Key k) => switch (k.label) {
      'DEL' => 'Backspace',
      'AC' => 'Clear all',
      '×' => 'Multiply',
      '÷' => 'Divide',
      '-' => 'Minus',
      '+' => 'Plus',
      '√' => 'Square root',
      '%' => 'Percent',
      _ => k.label,
    };

enum _KeyKind { digit, op, fn }

class _Key {
  const _Key(this.label, {this.kind = _KeyKind.digit, this.icon});

  final String label;
  final _KeyKind kind;
  final IconData? icon;
}

class _CalcKey extends StatefulWidget {
  const _CalcKey({
    required this.keyDef,
    required this.onTap,
  });

  final _Key keyDef;
  final VoidCallback onTap;

  @override
  State<_CalcKey> createState() => _CalcKeyState();
}

class _CalcKeyState extends State<_CalcKey> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final k = widget.keyDef;
    final text = k.label;

    Color fg;
    Color bg;
    Border? border;
    switch (k.kind) {
      case _KeyKind.op:
        fg = Palette.violet;
        bg = Palette.violet.withValues(alpha: dark ? 0.14 : 0.10);
        border = Border.all(color: Palette.violet.withValues(alpha: 0.35));
      case _KeyKind.fn:
        fg = dark ? Palette.cyan : Palette.violetDeep;
        bg = dark ? Colors.white.withValues(alpha: 0.045) : Colors.white;
        border = Border.all(color: dark ? Palette.line : const Color(0xFFE1E5EE));
      case _KeyKind.digit:
        fg = dark ? Palette.ink : const Color(0xFF0B0D14);
        bg = dark ? Colors.white.withValues(alpha: 0.075) : Colors.white;
        border = Border.all(color: dark ? Palette.line : const Color(0xFFE1E5EE));
    }

    return Semantics(
      button: true,
      label: _spokenLabel(k),
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) {
          setState(() => _down = false);
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _down ? 0.95 : 1,
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 52,
            decoration: BoxDecoration(
              color: _down ? (dark ? Colors.white.withValues(alpha: 0.14) : const Color(0xFFEDF0F7)) : bg,
              borderRadius: BorderRadius.circular(Metrics.r16),
              border: border,
            ),
            child: Center(
              child: k.icon != null
                  ? Icon(k.icon, size: 19, color: fg)
                  : Text(
                      text,
                      style: TextStyle(
                        fontFamily: 'Sora',
                        fontFamilyFallback: kMonoFallback,
                        fontSize: k.kind == _KeyKind.op ? 24 : 21,
                        fontWeight: k.kind == _KeyKind.op ? FontWeight.w500 : FontWeight.w500,
                        letterSpacing: -0.4,
                        color: fg,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EqualsKey extends StatefulWidget {
  const _EqualsKey({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  State<_EqualsKey> createState() => _EqualsKeyState();
}

class _EqualsKeyState extends State<_EqualsKey> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Equals',
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) {
          setState(() => _down = false);
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _down ? 0.96 : 1,
          duration: const Duration(milliseconds: 100),
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              gradient: Palette.accentGradient,
              borderRadius: BorderRadius.circular(Metrics.r16),
              boxShadow: [
                BoxShadow(
                  color: Palette.violet.withValues(alpha: 0.4),
                  blurRadius: 24,
                  spreadRadius: -6,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: const Center(
              child: Text(
                '=',
                style: TextStyle(
                  fontFamily: 'Sora',
                  fontFamilyFallback: kMonoFallback,
                  fontSize: 26,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
