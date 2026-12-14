import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../domain/category.dart';
import '../../domain/money.dart';
import '../../state/ledger_store.dart';
import '../components/glass.dart';
import '../components/glyph_mark.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';

/// Insights: six months of income vs expense, where the money went, and the
/// single biggest expense. All drawn with Canvas — no chart package.
class InsightsScreen extends StatelessWidget {
  const InsightsScreen({super.key, required this.store});

  final LedgerStore store;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final snap = store.snapshot;
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _head(context)),
            SliverToBoxAdapter(child: _chartCard(context, snap)),
            SliverToBoxAdapter(child: _categories(context, snap)),
            SliverToBoxAdapter(child: _extremes(context, snap)),
            const SliverToBoxAdapter(child: SizedBox(height: 110)),
          ],
        );
      },
    );
  }

  Widget _head(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 14, Metrics.pad, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlyphMark(seed: 'insights', size: 18, color: Palette.cyan, stroke: 1.5),
              const SizedBox(width: 9),
              Text(
                'INSIGHTS',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontFamily: 'Sora',
                      fontFamilyFallback: kMonoFallback,
                      letterSpacing: 2.6,
                      fontWeight: FontWeight.w600,
                      color: Palette.inkDim,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text('Where it goes', style: Theme.of(context).textTheme.displaySmall),
          const SizedBox(height: 4),
          Text(
            'Six months of movement in ${store.snapshot.activeGroup?.name ?? 'all ledgers'}.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _chartCard(BuildContext context, LedgerSnapshot snap) {
    final keys = snap.monthly.keys.toList()..sort();
    final months = keys.map((k) => snap.monthly[k]!).toList();
    final maxV = months.fold<int>(0, (m, e) {
      final v = e.income > e.expense ? e.income : e.expense;
      return v > m ? v : m;
    });
    final totalIn = months.fold<int>(0, (a, e) => a + e.income);
    final totalOut = months.fold<int>(0, (a, e) => a + e.expense);
    // The bar the readout reports is the month the person selected, which is
    // the one the chart highlights.
    final selIdx = keys.indexOf(store.monthKey);
    final selectedMonth = selIdx >= 0 ? months[selIdx] : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 16, Metrics.pad, 0),
      child: Glass(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        radius: Metrics.r24,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const MicroLabel('6-month flow'),
                      const SizedBox(height: 6),
                      Text(
                        'In ${formatMoney(totalIn, symbol: store.currencySymbol, compact: true)}  ·  Out ${formatMoney(totalOut, symbol: store.currencySymbol, compact: true)}',
                        style: TextStyle(
                          fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const _Legend(),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 168,
              child: CustomPaint(
                size: Size.infinite,
                painter: _BarsPainter(
                  months: months,
                  keys: keys,
                  maxV: maxV,
                  dark: Theme.of(context).brightness == Brightness.dark,
                  selected: store.monthKey,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (var i = 0; i < keys.length; i++)
                  Expanded(
                    child: Center(
                      child: Text(
                        _monthLabel(keys[i]),
                        style: TextStyle(
                          fontFamily: 'JetBrainsMono',
                          fontFamilyFallback: kMonoFallback,
                          fontSize: 9.5,
                          letterSpacing: 0.3,
                          color: keys[i] == store.monthKey ? Palette.cyan : Palette.inkFaint,
                          fontWeight: keys[i] == store.monthKey ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            // The bars carry no axis, so the month they belong to is spelled
            // out here; otherwise the chart shows shapes you cannot read.
            if (selectedMonth != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Palette.ink.withValues(alpha: 0.04)
                      : const Color(0xFF000000).withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(Metrics.r12),
                ),
                child: Row(
                  children: [
                    Text(
                      _monthFullName(store.monthKey),
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    _readout(Palette.gain, 'In', selectedMonth.income),
                    const SizedBox(width: 14),
                    _readout(Palette.loss, 'Out', selectedMonth.expense),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _readout(Color c, String label, int cents) => Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 5),
          Text(
            '$label ${formatMoney(cents, symbol: store.currencySymbol, compact: true)}',
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
              fontSize: 11.5,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      );

  String _monthFullName(int key) {
    const names = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return names[(key % 100) - 1];
  }

  String _monthLabel(int key) {
    const names = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
    return names[(key % 100) - 1];
  }

  /// Whole percentages for [values] that add up to exactly 100.
  ///
  /// Rounding each share on its own looked right per row and wrong as a list:
  /// Home 92 + Food 3 + Bills 2 + Shopping 1 + Fun 1 + other 0 = 99, which reads
  /// as a bug to anyone who adds them up. This is largest-remainder rounding —
  /// every row gets its floor, then the leftover points go to the rows that were
  /// rounded down hardest — so the column always totals 100.
  static List<int> wholePercentages(List<int> values) {
    final total = values.fold<int>(0, (a, b) => a + b);
    if (total <= 0) return List<int>.filled(values.length, 0);
    final exact = values.map((v) => v * 100 / total).toList();
    final floors = exact.map((v) => v.floor()).toList();
    var left = 100 - floors.fold<int>(0, (a, b) => a + b);
    final order = List<int>.generate(values.length, (i) => i)
      ..sort((a, b) => (exact[b] - floors[b]).compareTo(exact[a] - floors[a]));
    for (var k = 0; k < order.length && left > 0; k++) {
      floors[order[k]] += 1;
      left -= 1;
    }
    return floors;
  }

  Widget _categories(BuildContext context, LedgerSnapshot snap) {
    final spend = snap.spendByCategory.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = spend.take(5).toList();
    final total = spend.fold<int>(0, (a, e) => a + e.value);
    // Everything past the fifth category used to vanish, so the five visible
    // percentages silently summed to less than 100 with nothing to explain it.
    final restCents = spend.skip(5).fold<int>(0, (a, e) => a + e.value);
    final restLabel = spend.length - top.length;

    // One rounding pass for the whole list, so the visible percentages add up
    // to exactly 100 instead of 99.
    final values = [...top.map((e) => e.value), if (restCents > 0) restCents];
    final pcts = wholePercentages(values);

    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 24, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHead('Top spend', subtitle: 'This month, by category'),
          if (top.isEmpty)
            Glass(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
              radius: Metrics.r16,
              child: Row(
                children: [
                  GlyphMark(seed: 'no-spend', size: 26, color: Palette.inkFaint, stroke: 1.5),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      'No spending recorded this month yet.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            )
          else
            Glass(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              radius: Metrics.r20,
              child: Column(
                children: [
                  for (var i = 0; i < top.length; i++) ...[
                    if (i > 0) const SizedBox(height: 14),
                    _catRow(context, top[i].key, top[i].value, total, i, pcts[i]),
                  ],
                  if (restCents > 0) ...[
                    const SizedBox(height: 14),
                    _otherRow(context, restCents, total, restLabel,
                        pcts[pcts.length - 1]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _catRow(BuildContext context, String categoryId, int cents, int total,
      int index, int percent) {
    final cat = Categories.byId(categoryId) ?? Categories.fallback;
    final ratio = total == 0 ? 0.0 : cents / total;
    return Row(
      children: [
        CategoryPlate(id: cat.id, colorHex: cat.colorHex, size: 32),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      cat.name,
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Text(
                    formatMoney(cents, symbol: store.currencySymbol),
                    style: TextStyle(
                      fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: Stack(
                  children: [
                    Container(
                      height: 4,
                      color: Theme.of(context).brightness == Brightness.dark
                        ? Palette.ink.withValues(alpha: 0.06)
                        : const Color(0xFF000000).withValues(alpha: 0.06),
                    ),
                    FractionallySizedBox(
                      widthFactor: ratio.clamp(0.0, 1.0),
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Color(cat.colorHex), Color(cat.colorHex).withValues(alpha: 0.45)],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 34,
          child: Text(
            '$percent%',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
              fontSize: 10.5,
              color: Palette.inkFaint,
            ),
          ),
        ),
      ],
    );
  }

  /// The tail past the fifth category, so the percentages add up to 100.
  Widget _otherRow(BuildContext context, int cents, int total, int count,
      int percent) {
    final ratio = total == 0 ? 0.0 : cents / total;
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                        ? Palette.ink.withValues(alpha: 0.06)
                        : const Color(0xFF000000).withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(Metrics.r10),
          ),
          child: const Icon(Icons.more_horiz_rounded, size: 16, color: Palette.inkFaint),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      count == 1 ? '1 other category' : '$count other categories',
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: Palette.inkDim,
                      ),
                    ),
                  ),
                  Text(
                    formatMoney(cents, symbol: store.currencySymbol),
                    style: TextStyle(
                      fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Palette.inkDim,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: Stack(
                  children: [
                    Container(height: 4, color: Palette.ink.withValues(alpha: 0.06)),
                    FractionallySizedBox(
                      widthFactor: ratio.clamp(0.0, 1.0),
                      child: Container(height: 4, color: Palette.inkFaint),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 34,
          child: Text(
            '$percent%',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
              fontSize: 10.5,
              color: Palette.inkFaint,
            ),
          ),
        ),
      ],
    );
  }

  Widget _extremes(BuildContext context, LedgerSnapshot snap) {
    final expenses = snap.entries.where((e) => e.type == EntryType.expense).toList()
      ..sort((a, b) => b.amountCents.compareTo(a.amountCents));
    final biggest = expenses.isEmpty ? null : expenses.first;
    final avg = expenses.isEmpty
        ? 0
        : expenses.fold<int>(0, (a, e) => a + e.amountCents) ~/ expenses.length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 24, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHead('Day to day', subtitle: 'From the entries in view'),
          Row(
            children: [
              Expanded(
                child: _stat(
                  context,
                  label: 'Average expense',
                  value: formatMoney(avg, symbol: store.currencySymbol),
                  note: '${expenses.length} entries',
                  accent: Palette.cyan,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _stat(
                  context,
                  label: 'Largest',
                  value: biggest == null ? '—' : formatMoney(biggest.amountCents, symbol: store.currencySymbol),
                  note: biggest == null
                      ? 'nothing yet'
                      : Categories.byId(biggest.categoryId ?? Categories.fallback.id)?.name ?? 'Uncategorised',
                  accent: Palette.loss,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(
    BuildContext context, {
    required String label,
    required String value,
    required String note,
    required Color accent,
  }) {
    return Glass(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 15),
      radius: Metrics.r20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MicroLabel(label),
          const SizedBox(height: 9),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontFamily: 'Sora',
                fontFamilyFallback: kMonoFallback,
                fontSize: 22,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.7,
                color: accent,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(note, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _dot(Palette.gain, 'In'),
        const SizedBox(width: 10),
        _dot(Palette.loss, 'Out'),
      ],
    );
  }

  Widget _dot(Color c, String label) => Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: Palette.inkDim,
            ),
          ),
        ],
      );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.months,
    required this.keys,
    required this.maxV,
    required this.dark,
    required this.selected,
  });

  final List<({int income, int expense})> months;
  final List<int> keys;
  final int maxV;
  final bool dark;
  final int selected;

  @override
  void paint(Canvas canvas, Size size) {
    if (months.isEmpty) return;

    const bottomPad = 0.0;
    final chartH = size.height - bottomPad;

    // grid: 3 hairlines
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: dark ? 0.055 : 0.0)
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final y = chartH - chartH * (i / 3);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final slot = size.width / months.length;
    final barW = (slot * 0.30).clamp(6.0, 22.0);
    final gap = 3.0;

    for (var i = 0; i < months.length; i++) {
      final m = months[i];
      final isSel = keys[i] == selected;
      final cx = slot * i + slot / 2;

      final maxScale = maxV == 0 ? 1.0 : maxV.toDouble();

      final inH = (m.income / maxScale) * (chartH - 16);
      final outH = (m.expense / maxScale) * (chartH - 16);

      // income bar
      _bar(
        canvas,
        Rect.fromLTWH(cx - barW - gap / 2, chartH - inH, barW, inH.clamp(2.0, chartH)),
        const LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xFF1F8F6B), Palette.gain],
        ),
        isSel,
      );
      // expense bar
      _bar(
        canvas,
        Rect.fromLTWH(cx + gap / 2, chartH - outH, barW, outH.clamp(2.0, chartH)),
        const LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xFF7A2035), Palette.loss],
        ),
        isSel,
      );

      if (isSel) {
        final p = Paint()
          ..color = Palette.cyan.withValues(alpha: 0.5)
          ..strokeWidth = 1;
        final path = Path();
        for (var y = 0.0; y < chartH; y += 5) {
          path.moveTo(cx - slot / 2 + 3, y);
          path.lineTo(cx - slot / 2 + 3, y + 2.4);
        }
        canvas.drawPath(path, p);
      }
    }
  }

  void _bar(Canvas canvas, Rect r, Gradient g, bool selected) {
    final rr = RRect.fromRectAndCorners(
      Rect.fromLTWH(r.left, r.top, r.width, r.height),
      topLeft: const Radius.circular(4),
      topRight: const Radius.circular(4),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..shader = g.createShader(r)
        ..color = Colors.white.withValues(alpha: selected ? 1 : 0.82),
    );
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.months != months || old.maxV != maxV || old.selected != selected || old.dark != dark;
}
