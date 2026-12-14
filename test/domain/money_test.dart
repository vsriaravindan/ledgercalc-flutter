import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/domain/money.dart';

void main() {
  group('Money.tryParse', () {
    test('reads grouping separators and one decimal', () {
      expect(Money.tryParse('1,234.5')?.cents, 123450);
      expect(Money.tryParse('1,234.50')?.cents, 123450);
      expect(Money.tryParse('0.30')?.cents, 30);
      expect(Money.tryParse('7')?.cents, 700);
      expect(Money.tryParse(' 12.05 ')?.cents, 1205);
    });

    test('refuses three decimals instead of rounding them silently', () {
      expect(Money.tryParse('1.234'), isNull);
      expect(Money.tryParse('0.005'), isNull);
    });

    test('refuses junk and empty input', () {
      expect(Money.tryParse(''), isNull);
      expect(Money.tryParse('.'), isNull);
      expect(Money.tryParse('1.2.3'), isNull);
      expect(Money.tryParse('12abc'), isNull);
      expect(Money.tryParse('--1'), isNull);
    });

    test('a negative needs permission', () {
      expect(Money.tryParse('-5.00'), isNull);
      expect(Money.tryParse('-5.00', allowNegative: true)?.cents, -500);
      expect(Money.tryParse('-5.00', allowNegative: true)?.isNegative, isTrue);
    });

    test('a number too large to hold as cents is refused', () {
      expect(Money.tryParse('99999999999999999.00'), isNull);
    });
  });

  group('Money arithmetic', () {
    test('0.1 + 0.2 is exactly 0.3', () {
      final a = Money.tryParse('0.10')!;
      final b = Money.tryParse('0.20')!;
      expect((a + b).cents, 30);
      expect((a + b).toString(), '0.30');
    });

    test('subtract, negate, magnitude', () {
      const m = Money(500);
      expect((m - const Money(700)).cents, -200);
      expect((-m).cents, -500);
      expect(const Money(-350).magnitude.cents, 350);
      expect(const Money(-350).abs().cents, 350);
    });

    test('toString keeps the sign and always two decimals', () {
      expect(const Money(123450).toString(), '1234.50');
      expect(const Money(5).toString(), '0.05');
      expect(const Money(-5).toString(), '-0.05');
      expect(const Money.zero().toString(), '0.00');
    });

    test('equality and ordering are by cents', () {
      expect(const Money(100), const Money(100));
      expect(const Money(100).compareTo(const Money(200)), lessThan(0));
      expect(const Money.zero().isZero, isTrue);
    });
  });

  group('formatMoney', () {
    test('groups thousands and keeps two decimals', () {
      expect(formatMoney(123450), '₹1,234.50');
      expect(formatMoney(100000), '₹1,000.00');
    });

    test('a negative keeps its sign; showSign adds a plus', () {
      expect(formatMoney(-1200), '-₹12.00');
      expect(formatMoney(1200, showSign: true), '+₹12.00');
      expect(formatMoney(0, showSign: true), '₹0.00');
    });

    test('respects the chosen currency symbol', () {
      expect(formatMoney(500, symbol: r'$'), r'$5.00');
    });

    test('compact shows a short form for display', () {
      final s = formatMoney(1234567890, compact: true);
      expect(s.length, lessThan(12));
      expect(s.contains('₹'), isTrue);
    });
  });

  group('parseMoneyToCents', () {
    test('accepts a currency mark the UI may have pasted in', () {
      expect(parseMoneyToCents('₹1,234.50'), 123450);
      expect(parseMoneyToCents(r'$12'), 1200);
    });

    test('half a cent in text is refused, not rounded', () {
      expect(parseMoneyToCents('0.005'), isNull);
    });
  });
}
