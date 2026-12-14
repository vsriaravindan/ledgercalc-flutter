// The engine's acceptance cases. Every one of these failed in the old app: it
// evaluated with doubles, autosaved junk, and had no notion of an error.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/domain/expr_engine.dart';

const engine = ExprEngine();

int? cents(String input) {
  final r = engine.evaluate(input);
  return r is Ok ? r.value.cents : null;
}

String? reason(String input) {
  final r = engine.evaluate(input);
  return r is Err ? r.reason : null;
}

void main() {
  group('the 12 acceptance cases', () {
    test('0.1+0.2 is exactly 0.30', () {
      expect(cents('0.1+0.2'), 30);
    });

    test('5%2 is a syntax error, not 0.00499', () {
      expect(cents('5%2'), isNull);
      expect(reason('5%2'), isNotNull);
    });

    test('1÷0 is an error, not infinity', () {
      expect(cents('1÷0'), isNull);
      expect(reason('1÷0'), contains('divide'));
    });

    test('5+ is an error, not 5', () {
      expect(cents('5+'), isNull);
    });

    test('5×-3 is -15.00', () {
      expect(cents('5×-3'), -1500);
    });

    test('(2+3)×4 is 20.00', () {
      expect(cents('(2+3)×4'), 2000);
    });

    test('√9 is 3.00', () {
      expect(cents('√9'), 300);
    });

    test('200+10% is 220.00', () {
      expect(cents('200+10%'), 22000);
    });

    test('abc is an error naming the character', () {
      expect(cents('abc'), isNull);
      expect(reason('abc'), contains('a'));
    });

    test('2^10 is 1024.00', () {
      expect(cents('2^10'), 102400);
    });

    test('0.005 rounds half-up to one cent', () {
      expect(cents('0.005'), 1);
      expect(cents('0.004'), 0);
    });

    test('beyond 60 characters is refused', () {
      final long = '${List.filled(31, '1+').join()}1';
      expect(long.length, 63);
      expect(cents(long), isNull);
      expect(reason(long), contains('60'));
    });
  });

  group('percent is postfix', () {
    test('5% alone is five cents', () {
      expect(cents('5%'), 5);
    });

    test('10% of 50 via multiplication', () {
      expect(cents('50*10%'), 500);
    });

    test('a discount subtracts a fraction of the left side', () {
      expect(cents('1000-25%'), 75000);
      expect(cents('250+100%'), 50000);
    });

    test('percent binds before multiplication on the right', () {
      expect(cents('10%*200'), 2000);
    });
  });

  group('square roots', () {
    test('a perfect square is exact', () {
      expect(cents('√(9+7)'), 400);
      expect(cents('√144'), 1200);
    });

    test('binds tighter than multiplication', () {
      expect(cents('√9×2'), 600);
    });

    test('an irrational root still lands on cents', () {
      expect(cents('√2'), 141);
    });

    test('a negative root is an error, not NaN', () {
      expect(cents('√-4'), isNull);
      expect(reason('√-4'), contains('negative'));
    });
  });

  group('honest errors', () {
    test('unbalanced parentheses', () {
      expect(reason('((1+2)'), contains(')'));
      expect(reason('1+2)'), isNotNull);
    });

    test('two decimals in one number', () {
      expect(cents('1..2'), isNull);
      expect(cents('1.2.3'), isNull);
    });

    test('empty input', () {
      expect(cents(''), isNull);
      expect(cents('   '), isNull);
      expect(reason(''), contains('Nothing'));
    });

    test('unknown character', () {
      expect(cents('5 apples'), isNull);
    });

    test('a leading operator', () {
      expect(cents('*5'), isNull);
      expect(cents('/5'), isNull);
      expect(cents('^2'), isNull);
    });

    test('a fractional exponent is refused', () {
      expect(cents('2^0.5'), isNull);
    });

    test('an absurd exponent is refused instead of hanging', () {
      expect(cents('9^99'), isNull);
    });

    test('every error carries a sentence a person can read', () {
      for (final bad in ['5+', 'abc', '1÷0', '((1+2)', '5%2', '']) {
        final r = reason(bad);
        expect(r, isNotNull, reason: bad);
        expect(r!.length, greaterThan(3), reason: bad);
      }
    });
  });

  group('preview and normalisation', () {
    test('preview is the value while typing', () {
      expect(previewValue('10+5')?.cents, 1500);
    });

    test('preview is null when incomplete or wrong', () {
      expect(previewValue('10+'), isNull);
      expect(previewValue('abc'), isNull);
      expect(previewValue(''), isNull);
    });

    test('the stored expression is ASCII', () {
      expect(normalizeExpression('5×3÷2−1'), '5*3/2-1');
      expect(normalizeExpression('1,000'), '1000');
    });

    test('the same value written two ways is the same money', () {
      expect(cents('5×3'), cents('5*3'));
      expect(cents('0.3'), cents('0.1+0.2'));
    });
  });

  group('large and small', () {
    test('a crore-sized sum is exact to the cent', () {
      expect(cents('9999999.99+0.01'), 1000000000);
    });

    test('many small adds do not drift', () {
      expect(cents('0.1+0.1+0.1+0.1+0.1+0.1+0.1+0.1+0.1+0.1'), 100);
    });

    test('rounding is applied once, at the end', () {
      // 1/3 would be 0.33 if each step were rounded.
      expect(cents('1÷3×3'), 100);
    });
  });

  // The calculator must not scold someone mid-keystroke. Every one of these is
  // a half-typed sum, and the phone showed an amber "Expression ends too early"
  // for it; the person reported exactly that with `2209*` on screen.
  group('an unfinished sum is not an error', () {
    test('a trailing operator is incomplete, not wrong', () {
      for (final typing in ['2209*', '5+', '12÷', '7×', '3-', '2^']) {
        final r = engine.evaluate(typing);
        expect(r, isA<Err>(), reason: typing);
        expect((r as Err).incomplete, isTrue, reason: typing);
      }
    });

    test('an open bracket and a bare root are incomplete too', () {
      for (final typing in ['(', '(1+2', '√', '√(', '1+(2×']) {
        final r = engine.evaluate(typing);
        expect((r as Err).incomplete, isTrue, reason: typing);
      }
    });

    test('a real mistake is NOT incomplete, so it still gets a message', () {
      for (final wrong in ['5%2', 'abc', '1÷0', '1+2)', '√-4', '2^0.5']) {
        final r = engine.evaluate(wrong);
        expect(r, isA<Err>(), reason: wrong);
        expect((r as Err).incomplete, isFalse,
            reason: '$wrong is wrong, not unfinished — it must still be explained');
      }
    });

    test('an unfinished sum still yields no value, so nothing can be committed', () {
      for (final typing in ['2209*', '5+', '(1+2', '√']) {
        expect(cents(typing), isNull, reason: typing);
      }
    });
  });
}
