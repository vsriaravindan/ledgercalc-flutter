// The expression engine: exact arithmetic, honest errors.
//
// Every intermediate value is an exact rational (BigInt over BigInt), so
// `0.1 + 0.2` is 3/10 and never 0.30000000000000004. Cents are produced once,
// at the end, with half-up rounding. The only double in the file is the
// fallback square root of a non-perfect square, and its result is pinned to an
// exact decimal before it can become money.
import 'dart:math' as math;

import 'money.dart';

sealed class EvalResult {
  const EvalResult();
}

class Ok extends EvalResult {
  final Money value;
  const Ok(this.value);
}

class Err extends EvalResult {
  final String reason;
  final int? caret;

  /// True when the input is merely unfinished — a trailing operator, an open
  /// bracket, a `√` with nothing after it — rather than wrong.
  ///
  /// The calculator must not scold someone mid-keystroke: typing `2209*` on the
  /// way to `2209*3` is not a mistake, and an amber "Expression ends too early"
  /// under the display reads like a failure. These still evaluate to Err (the
  /// value is unknown), but the UI stays quiet instead of showing the sentence.
  final bool incomplete;

  const Err(this.reason, {this.caret, this.incomplete = false});
}

/// Longest expression accepted; past this the user is not typing a sum.
const int kMaxExpressionLength = 60;

class ExprEngine {
  const ExprEngine();

  EvalResult evaluate(String input) {
    if (input.trim().isEmpty) return const Err('Nothing to evaluate');
    if (input.length > kMaxExpressionLength) {
      return const Err('Too long — 60 characters max', caret: kMaxExpressionLength);
    }
    final List<_Tok> tokens;
    try {
      tokens = _tokenize(normalizeExpression(input));
    } on _SyntaxError catch (e) {
      return Err(e.reason, caret: e.caret, incomplete: e.incomplete);
    }
    if (tokens.isEmpty) return const Err('Nothing to evaluate');
    final p = _Parser(tokens);
    try {
      final r = p.parseExpr();
      if (!p.atEnd) {
        final t = p.peek;
        return Err(
          t.kind == _K.num
              ? 'Two numbers need an operator between them'
              : 'Unexpected "${t.raw}"',
          caret: t.at,
        );
      }
      return Ok(_toMoney(r));
    } on _SyntaxError catch (e) {
      return Err(e.reason, caret: e.caret, incomplete: e.incomplete);
    }
  }
}

/// Live preview: the value shown while typing, or null when the input is
/// incomplete or wrong. A trailing operator is legal; it just yields null.
Money? previewValue(String input) {
  final r = const ExprEngine().evaluate(input);
  return r is Ok ? r.value : null;
}

/// Stored expressions stay ASCII so they survive storage, CSV and sharing.
/// The UI may draw `×`/`÷`; this maps what it draws to what the parser reads.
String normalizeExpression(String input) => input
    .replaceAll('×', '*')
    .replaceAll('÷', '/')
    .replaceAll('−', '-')
    .replaceAll('–', '-')
    .replaceAll(',', '')
    .replaceAll(' ', '');

// ---------------------------------------------------------------- internals

class _SyntaxError implements Exception {
  final String reason;
  final int? caret;

  /// Set for an input that is unfinished rather than wrong; [ExprEngine] copies
  /// it onto the [Err] so the calculator can stay quiet while someone types.
  final bool incomplete;
  const _SyntaxError(this.reason, {this.caret, this.incomplete = false});
}

enum _K { num, plus, minus, times, divide, power, percent, lparen, rparen, sqrt }

class _Tok {
  final _K kind;
  final String raw;
  final int at;
  final _Ratio? value;
  const _Tok(this.kind, this.raw, this.at, [this.value]);
}

List<_Tok> _tokenize(String s) {
  final out = <_Tok>[];
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    final isDigit = c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57;
    if (isDigit || c == '.') {
      final start = i;
      final b = StringBuffer();
      var dots = 0;
      while (i < s.length) {
        final ch = s[i];
        final d = ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;
        if (!d && ch != '.') break;
        if (ch == '.') {
          dots++;
          if (dots > 1) throw _SyntaxError('Malformed number', caret: i);
        }
        b.write(ch);
        i++;
      }
      final text = b.toString();
      if (text == '.' || text.endsWith('.')) {
        throw _SyntaxError('Malformed number', caret: start);
      }
      out.add(_Tok(_K.num, text, start, _Ratio.parseDecimal(text)));
      continue;
    }
    final kind = switch (c) {
      '+' => _K.plus,
      '-' => _K.minus,
      '*' => _K.times,
      '/' => _K.divide,
      '^' => _K.power,
      '%' => _K.percent,
      '(' => _K.lparen,
      ')' => _K.rparen,
      '√' => _K.sqrt,
      _ => null,
    };
    if (kind == null) throw _SyntaxError('Unknown character "$c"', caret: i);
    out.add(_Tok(kind, c, i));
    i++;
  }
  return out;
}

/// A value plus whether it came from a bare postfix percent (`10%`), which is
/// what makes `200+10%` mean 220 rather than 200.10.
class _Val {
  final _Ratio value;
  final bool pct;
  const _Val(this.value, [this.pct = false]);
}

class _Parser {
  _Parser(this.tokens);
  final List<_Tok> tokens;
  int pos = 0;

  bool get atEnd => pos >= tokens.length;
  _Tok get peek => tokens[pos];
  _K _kindAt() => tokens[pos].kind;

  _Ratio parseExpr() {
    var acc = _term();
    while (!atEnd && (_kindAt() == _K.plus || _kindAt() == _K.minus)) {
      final op = tokens[pos++];
      final right = _term();
      // `200+10%` -> 200 + 200*0.10; `200-10%` -> 200 - 200*0.10.
      final rv = right.pct ? acc.value * right.value : right.value;
      acc = _Val(op.kind == _K.plus ? acc.value + rv : acc.value - rv);
    }
    return acc.value;
  }

  _Val _term() {
    var v = _unary();
    var composed = false;
    while (!atEnd && (_kindAt() == _K.times || _kindAt() == _K.divide)) {
      final op = tokens[pos++];
      final rhs = _unary();
      composed = true;
      if (op.kind == _K.times) {
        v = _Val(v.value * rhs.value);
      } else {
        if (rhs.value.isZero) throw _SyntaxError('Cannot divide by zero', caret: op.at);
        v = _Val(v.value / rhs.value);
      }
    }
    return composed ? _Val(v.value) : v;
  }

  _Val _unary() {
    if (!atEnd && _kindAt() == _K.minus) {
      pos++;
      final v = _unary();
      return _Val(-v.value);
    }
    if (!atEnd && _kindAt() == _K.plus) {
      pos++;
      return _unary();
    }
    return _power();
  }

  _Val _power() {
    final base = _postfix();
    if (!atEnd && _kindAt() == _K.power) {
      final t = tokens[pos++];
      final exp = _unary();
      if (exp.value.d != BigInt.one) {
        throw _SyntaxError('Exponent must be a whole number', caret: t.at);
      }
      if (exp.value.n.abs() > BigInt.from(100)) {
        throw _SyntaxError('Exponent is too large', caret: t.at);
      }
      return _Val(base.value.pow(exp.value.n.toInt()));
    }
    return base;
  }

  _Val _postfix() {
    var v = _primary();
    var pct = false;
    while (!atEnd && _kindAt() == _K.percent) {
      pos++;
      v = v / _Ratio.fromInt(100);
      pct = true;
    }
    return _Val(v, pct);
  }

  _Ratio _primary() {
    if (atEnd) throw const _SyntaxError('Expression ends too early', incomplete: true);
    final t = tokens[pos];
    switch (t.kind) {
      case _K.num:
        pos++;
        return t.value!;
      case _K.lparen:
        pos++;
        final v = parseExpr();
        if (atEnd || _kindAt() != _K.rparen) {
          throw _SyntaxError('Missing ")"', caret: t.at, incomplete: true);
        }
        pos++;
        return v;
      case _K.sqrt:
        pos++;
        return _sqrtOperand(t.at);
      case _K.rparen:
        throw _SyntaxError('Unexpected ")"', caret: t.at);
      case _K.plus:
      case _K.minus:
        return _unary().value;
      case _K.times:
      case _K.divide:
      case _K.power:
      case _K.percent:
        throw _SyntaxError('Operator "${t.raw}" has nothing before it', caret: t.at);
    }
  }

  /// `√` binds tighter than `×`: `√9×2` is 6, `√(9+7)` is 4.
  ///
  /// The sign belongs to the operand, not to the root: `√-4` is the root of a
  /// negative number (an error), never `-√4`.
  _Ratio _sqrtOperand(int at) {
    if (atEnd) {
      throw _SyntaxError('"√" needs a number after it', caret: at, incomplete: true);
    }
    var negative = false;
    while (!atEnd && (_kindAt() == _K.minus || _kindAt() == _K.plus)) {
      if (_kindAt() == _K.minus) negative = !negative;
      pos++;
    }
    final v = _postfix().value;
    return (negative ? -v : v).sqrt(at);
  }
}

/// Exact rational number, always normalised with a positive denominator.
class _Ratio {
  final BigInt n;
  final BigInt d;
  const _Ratio._(this.n, this.d);

  factory _Ratio.fromInt(int v) => _Ratio._(BigInt.from(v), BigInt.one);

  factory _Ratio._normalized(BigInt n, BigInt d) {
    if (d == BigInt.zero) throw _SyntaxError('Cannot divide by zero');
    if (d.isNegative) {
      n = -n;
      d = -d;
    }
    final g = n.gcd(d);
    if (g > BigInt.one) {
      n = n ~/ g;
      d = d ~/ g;
    }
    return _Ratio._(n, d);
  }

  static _Ratio parseDecimal(String text) {
    final dot = text.indexOf('.');
    if (dot < 0) return _Ratio._(BigInt.parse(text), BigInt.one);
    final whole = text.substring(0, dot);
    final frac = text.substring(dot + 1);
    final scale = BigInt.from(10).pow(frac.length);
    final n = (whole.isEmpty ? BigInt.zero : BigInt.parse(whole)) * scale +
        (frac.isEmpty ? BigInt.zero : BigInt.parse(frac));
    return _Ratio._normalized(n, scale);
  }

  bool get isZero => n == BigInt.zero;

  _Ratio operator +(_Ratio o) => _Ratio._normalized(n * o.d + o.n * d, d * o.d);
  _Ratio operator -(_Ratio o) => _Ratio._normalized(n * o.d - o.n * d, d * o.d);
  _Ratio operator *(_Ratio o) => _Ratio._normalized(n * o.n, d * o.d);
  _Ratio operator /(_Ratio o) {
    if (o.isZero) throw _SyntaxError('Cannot divide by zero');
    return _Ratio._normalized(n * o.d, d * o.n);
  }

  _Ratio operator -() => _Ratio._(-n, d);

  _Ratio pow(int e) {
    if (e == 0) return _Ratio.fromInt(1);
    if (e < 0) {
      final p = pow(-e);
      if (p.isZero) throw _SyntaxError('Cannot divide by zero');
      return _Ratio.fromInt(1) / p;
    }
    return _Ratio._normalized(n.pow(e), d.pow(e));
  }

  _Ratio sqrt(int caret) {
    if (n.isNegative) {
      throw _SyntaxError('Cannot take the root of a negative number', caret: caret);
    }
    final rn = _isqrt(n);
    final rd = _isqrt(d);
    if (rn * rn == n && rd * rd == d) return _Ratio._normalized(rn, rd);
    // Irrational: hold a 12-decimal approximation exactly so the only rounding
    // that decides the answer is the final cents step.
    final v = math.sqrt(n.toDouble() / d.toDouble());
    if (v.isNaN || v.isInfinite) throw _SyntaxError('Bad square root', caret: caret);
    return parseDecimal(v.toStringAsFixed(12));
  }

  static BigInt _isqrt(BigInt v) {
    if (v < BigInt.from(2)) return v;
    var x = v;
    var y = (x + BigInt.one) >> 1;
    while (y < x) {
      x = y;
      y = (x + v ~/ x) >> 1;
    }
    return x;
  }
}

/// Exact rational -> cents, half-up away from zero (`0.005` is one cent).
Money _toMoney(_Ratio r) {
  final scaled = r.n * BigInt.from(100);
  final absN = scaled.abs();
  var cents = absN ~/ r.d;
  if ((absN % r.d) * BigInt.two >= r.d) cents += BigInt.one;
  final signed = scaled.isNegative ? -cents : cents;
  if (signed.abs() > BigInt.from(9007199254740991)) {
    throw _SyntaxError('Number is too large');
  }
  return Money(signed.toInt());
}
