// Money is integer cents. No operator in this file ever adds two doubles.
import 'package:intl/intl.dart';

/// Immutable cents. No operator touches a double.
class Money implements Comparable<Money> {
  final int cents;
  const Money(this.cents);
  const Money.zero() : cents = 0;

  factory Money.fromCents(int c) => Money(c);

  /// "1,234.50" -> Money(123450). Rejects >2dp, empty, junk. Null on failure.
  static Money? tryParse(String text, {bool allowNegative = false}) {
    final c = parseMoneyToCents(text, allowNegative: allowNegative);
    return c == null ? null : Money(c);
  }

  Money operator +(Money o) => Money(cents + o.cents);
  Money operator -(Money o) => Money(cents - o.cents);
  Money operator -() => Money(-cents);

  bool get isZero => cents == 0;
  bool get isNegative => cents < 0;
  Money abs() => Money(cents.abs());
  Money get magnitude => abs();

  @override
  int compareTo(Money o) => cents.compareTo(o.cents);

  /// "1234.50" plain, no separators, sign kept so the calculator can continue
  /// from a result.
  @override
  String toString() {
    final a = cents.abs();
    final body = '${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
    return cents < 0 ? '-$body' : body;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Money && other.cents == cents);

  @override
  int get hashCode => cents.hashCode;
}

/// Grouping/currency for display only. Uses `intl` NumberFormat.
String formatMoney(int cents, {String symbol = '₹', bool showSign = false, bool compact = false}) {
  final neg = cents < 0;
  final abs = cents.abs();
  final whole = abs ~/ 100;
  final frac = abs % 100;
  String body;
  if (compact) {
    // Display only; the compacted value is never fed back into a calculation.
    body = NumberFormat.compact(locale: 'en_IN').format(abs / 100);
  } else {
    body = '${NumberFormat.decimalPattern('en_IN').format(whole)}.${frac.toString().padLeft(2, '0')}';
  }
  final sign = neg ? '-' : (showSign && cents > 0 ? '+' : '');
  return '$sign$symbol$body';
}

/// Cents -> a plain "1234.50" decimal string in the app's currency units, no
/// separators and no symbol. Built by integer division, so it is exact for any
/// amount and safe to write into a CSV that a spreadsheet will parse as a
/// number. Negative input keeps its sign.
String formatCentsPlain(int cents) {
  final a = cents.abs();
  final body = '${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
  return cents < 0 ? '-$body' : body;
}

/// Strict text -> cents: at most two decimals, no letters, no double signs.
/// Null for junk, for a negative without `allowNegative`, and for anything
/// that would overflow int64 cents.
int? parseMoneyToCents(String text, {bool allowNegative = false}) {
  var t = text.trim();
  if (t.isEmpty) return null;
  // Grouping separators and the currency marks we render ourselves.
  t = t.replaceAll(',', '').replaceAll(' ', '').replaceAll('\u00A0', '');
  for (final s in const ['₹', r'$', '€', '£', '¥', '₩', '₽']) {
    t = t.replaceAll(s, '');
  }
  var neg = false;
  if (t.startsWith('-') || t.startsWith('−')) {
    if (!allowNegative) return null;
    neg = true;
    t = t.substring(1);
  } else if (t.startsWith('+')) {
    t = t.substring(1);
  }
  if (t.isEmpty || t == '.' || t == '-') return null;
  if (!RegExp(r'^\d*(\.\d{0,2})?$').hasMatch(t)) return null;
  final parts = t.split('.');
  final wholePart = parts[0];
  final fracPart = parts.length > 1 ? parts[1] : '';
  if (wholePart.length > 16) return null;
  final whole = wholePart.isEmpty ? 0 : int.parse(wholePart);
  final frac = fracPart.isEmpty ? 0 : int.parse(fracPart.padRight(2, '0'));
  final c = whole * 100 + frac;
  return neg ? -c : c;
}
