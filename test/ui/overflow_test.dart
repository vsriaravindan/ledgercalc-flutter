// Layout regression: the four screens must not overflow horizontally on a
// small phone.
//
// Originally this failed on every screen that draws the calculator's commit
// row: `Btn3` put icon + 8px gap + Text in a `Row(mainAxisSize: min)` inside a
// 20px-padded Container, and the callers wrap it in `Expanded`. "Add as
// expense" / "Add as income" cannot shrink, so the row overflowed by 73px at
// 430 logical px and worse at 320 — a real clip on a 5-inch phone, not a test
// artifact. The fix lives in `lib/src/ui/components/buttons.dart`; this test is
// what would have caught it.
//
// Widths are the ones the spec names: 320, 360, 393, 430. Test fonts are
// monospace-square, i.e. wider than the real face, so a pass here is a
// conservative result.
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/screens/calc_screen.dart';
import 'package:ledgercalc/src/ui/screens/entry_sheet.dart';
import 'package:ledgercalc/src/ui/screens/insights_screen.dart';
import 'package:ledgercalc/src/ui/screens/ledger_screen.dart';
import 'package:ledgercalc/src/ui/screens/settings_screen.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

const _widths = <double>[320, 360, 393, 430];

Future<T> _real<T>(WidgetTester tester, Future<T> Function() body) async {
  final r = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return r as T;
}

/// Loads the app's real faces. Without this the test binding draws every
/// glyph as an em square (the "Ahem" test font), which is roughly twice as
/// wide as Inter and reports overflows that never happen on a phone. The
/// golden harness loads fonts the same way, for the same reason.
Future<void> _loadFonts() async {
  for (final (family, files) in [
    ('Sora', ['Sora-400', 'Sora-500', 'Sora-600', 'Sora-700']),
    ('Inter', ['Inter-400', 'Inter-500', 'Inter-600']),
    (
      'JetBrainsMono',
      ['JetBrainsMono-Regular', 'JetBrainsMono-Medium', 'JetBrainsMono-SemiBold', 'JetBrainsMono-Bold'],
    ),
  ]) {
    final loader = FontLoader(family);
    for (final f in files) {
      final bytes = File('assets/fonts/$f.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

Future<LedgerStore> _store(WidgetTester tester) async {
  return _real(tester, () async {
    final dir = Directory.systemTemp.createTempSync('lc_overflow_');
    final db = await Db.openAt('${dir.path}/o.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final s = LedgerStore(repo);
    await s.init();
    // Enough content that rows wrap and totals get long.
    await s.addEntry(
      type: EntryType.income,
      amountCents: 12000000,
      categoryId: 'salary',
      note: 'Salary for the month',
    );
    await s.addEntry(
      type: EntryType.expense,
      amountCents: 32000,
      categoryId: 'home',
      note: 'Rent paid to the landlord',
    );
    return s;
  });
}

void _view(WidgetTester tester, double width) {
  tester.view.physicalSize = Size(width, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _frame(Widget child, Brightness brightness) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
      home: Scaffold(body: child),
    );

/// Pumps [screen] at every width in both themes and fails on any render-tree
/// overflow. Returns nothing: an overflow is a test failure with the width and
/// the offending widget's message printed.
Future<void> expectNoOverflow(
  WidgetTester tester,
  String name,
  Widget Function(LedgerStore) build,
) async {
  for (final brightness in Brightness.values) {
    for (final width in _widths) {
      final store = await _store(tester);
      _view(tester, width);

      final caught = <String>[];
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        // Keep more than the summary line: the summary says how many pixels
        // overflowed, the context and collector say which Row did it, and the
        // Row is what gets fixed.
        final parts = <String>[details.exceptionAsString()];
        if (details.context != null) parts.add(details.context.toString());
        final info = details.informationCollector?.call();
        if (info != null) {
          for (final node in info) {
            parts.add(node.toStringDeep());
          }
        }
        caught.add(parts.join('\n'));
      };
      try {
        // A fresh key per configuration so no State survives from the previous
        // width or theme: an implicit animation (AnimatedContainer lerping
        // a width) would otherwise report an overflow that is mid-tween
        // rather than what the screen actually lays out.
        await tester.pumpWidget(
          _frame(
            KeyedSubtree(key: UniqueKey(), child: build(store)),
            brightness,
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        // Let any pending frame errors surface into the collector.
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull);
      } finally {
        FlutterError.onError = previous;
      }

      // Dispose the tree and let any timer the screen armed (a toast, a
      // debounce) fire against nothing. Otherwise the binding fails the test
      // with "A Timer is still pending" even though the layout was fine.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));

      final overflows =
          caught.where((e) => e.contains('overflowed by')).toList(growable: false);
      expect(
        overflows,
        isEmpty,
        reason: '$name at ${width.toInt()} logical px '
            '(${brightness == Brightness.dark ? 'dark' : 'light'}) overflowed:\n'
            '${overflows.join('\n---\n')}',
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    await _loadFonts();
  });

  testWidgets('calculator has no overflow from 320 to 430 logical px',
      (tester) async {
    await expectNoOverflow(tester, 'calculator', (s) => CalcScreen(store: s));
  });

  testWidgets('ledger has no overflow from 320 to 430 logical px', (tester) async {
    await expectNoOverflow(
      tester,
      'ledger',
      (s) => LedgerScreen(store: s, onOpenCalc: () {}),
    );
  });

  testWidgets('entry sheet has no overflow from 320 to 430 logical px',
      (tester) async {
    await expectNoOverflow(tester, 'entry sheet', (s) => EntrySheet(store: s));
  });

  testWidgets('insights has no overflow from 320 to 430 logical px', (tester) async {
    await expectNoOverflow(tester, 'insights', (s) => InsightsScreen(store: s));
  });

  testWidgets('settings has no overflow from 320 to 430 logical px', (tester) async {
    await expectNoOverflow(
      tester,
      'settings',
      (s) => SettingsScreen(store: s, onThemeChanged: (_) {}),
    );
  });

  testWidgets('a squeezed commit button still announces its whole label',
      (tester) async {
    // The visual text may ellipsize; the accessibility label may not.
    final handle = tester.ensureSemantics();
    _view(tester, 320);
    final store = await _store(tester);
    await tester.pumpWidget(_frame(CalcScreen(store: store), Brightness.dark));
    await tester.pump(const Duration(milliseconds: 600));

    final labels = <String>{};
    void walk(SemanticsNode node) {
      if (node.label.isNotEmpty) labels.add(node.label);
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    walk(tester.getSemantics(find.byType(CalcScreen)));
    expect(labels, contains('Add as expense'));
    expect(labels, contains('Add as income'));
    handle.dispose();
  });
}
