// The top-spend percentages must add up to 100.
//
// On a real ledger the screen showed 92 + 3 + 2 + 1 + 1 + 0 = 99, because each
// share was rounded on its own. Anyone who adds the column reads that as a bug,
// and it is one. These pin the arithmetic, including the exact list that failed.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/ui/screens/insights_screen.dart';

void main() {
  test('the real ledger that showed 99 now shows 100', () {
    // Home, Food, Bills, Shopping, Fun, other — read off the app's own database.
    const cents = [22400000, 743725, 530000, 362000, 129000, 96000];
    final pct = InsightsScreen.wholePercentages(cents);
    expect(pct.reduce((a, b) => a + b), 100);
    // Each row stays within one point of its true share: the fix must not
    // distort a figure to make the column add up.
    final total = cents.reduce((a, b) => a + b);
    for (var i = 0; i < cents.length; i++) {
      final exact = cents[i] * 100 / total;
      expect((pct[i] - exact).abs(), lessThan(1.0), reason: 'row $i');
    }
  });

  test('percentages always total 100, for any list', () {
    final cases = <List<int>>[
      [1, 1, 1],
      [1, 2, 3, 4],
      [7],
      [1, 1, 1, 1, 1, 1, 1],
      [900, 50, 50],
      [33, 33, 34],
      [100000000, 1, 1, 1, 1, 1],
      [5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5],
    ];
    for (final c in cases) {
      final pct = InsightsScreen.wholePercentages(c);
      expect(pct.reduce((a, b) => a + b), 100, reason: '$c -> $pct');
      expect(pct.every((p) => p >= 0 && p <= 100), isTrue, reason: '$c -> $pct');
    }
  });

  test('an empty month is all zeros rather than a division by zero', () {
    expect(InsightsScreen.wholePercentages([0, 0]), [0, 0]);
    expect(InsightsScreen.wholePercentages([]), isEmpty);
  });

  test('a single category is 100%, not a rounding error', () {
    expect(InsightsScreen.wholePercentages([123456]), [100]);
  });

  test('a tiny share can round to 0% without hiding the row', () {
    // 0% is legitimate for a rounding crumb; the amount is still shown beside it.
    final pct = InsightsScreen.wholePercentages([10000000, 1]);
    expect(pct.reduce((a, b) => a + b), 100);
    expect(pct.last, 0);
  });
}
