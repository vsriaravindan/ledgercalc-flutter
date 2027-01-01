// UI interaction tests: they tap the real widgets and assert on the real store,
// against a real SQLite database (sqflite_common_ffi).
//
// Real IO cannot complete inside the fake-async zone a widget test runs in, so
// every step that touches the database goes through [real], which hands the work
// to the real event loop and then pumps frames.
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/domain/expr_engine.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/screens/calc_screen.dart';
import 'package:ledgercalc/src/ui/screens/entry_sheet.dart';
import 'package:ledgercalc/src/ui/screens/ledger_screen.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// Runs [body] on the real event loop (so SQLite work completes) then waits for
/// the frames it caused.
Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async {
  final result = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return result as T;
}

Future<LedgerStore> _freshStore(WidgetTester tester) async {
  return real(tester, () async {
    final dir = Directory.systemTemp.createTempSync('lc_ui_');
    final db = await Db.openAt('${dir.path}/t.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final store = LedgerStore(repo);
    await store.init();
    return store;
  });
}

/// A phone-sized surface. The default 800x600 test window hides the lower half
/// of every screen here, so a widget that renders correctly looks missing.
void _phoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(LedgerStore store, Widget home) => MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(body: home),
    );

/// One key press on the calculator, resolved on the real loop.
Future<void> _press(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).first);
  await tester.pump();
  await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  group('calculator', () {
    testWidgets('tapping keys builds an expression and shows a live result', (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, CalcScreen(store: store)));
      await tester.pump();

      for (final label in ['1', '2', '3', '×', '4']) {
        await _press(tester, label);
      }

      expect(store.expression, '123*4', reason: 'the engine keeps ASCII operators');
      final eval = store.eval;
      expect(eval, isA<Ok>(), reason: '123×4 must evaluate');
      expect((eval as Ok).value.cents, 49200);
      expect(find.textContaining('492'), findsWidgets);
    });

    testWidgets('an incomplete expression is an error, not a silent number', (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, CalcScreen(store: store)));
      await tester.pump();

      await _press(tester, '5');
      await _press(tester, '+');

      expect(store.eval, isA<Err>());
      expect(store.preview, isNull);

      final item = await real(tester, () => store.commitEquals(type: EntryType.expense));
      expect(item, isNull, reason: 'nothing may be written for a broken expression');
      expect(store.snapshot.tape, isEmpty);
      expect(store.snapshot.entries, isEmpty);
    });

    testWidgets('equals pushes the tape, writes no ledger entry, and continues from the result',
        (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, CalcScreen(store: store)));
      await tester.pump();

      for (final label in ['2', '5', '0', '×', '4']) {
        await _press(tester, label);
      }
      await tester.tap(find.byKey(const ValueKey('calc-equals')));
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 80)));

      expect(store.snapshot.tape, hasLength(1));
      expect(store.snapshot.tape.first.resultCents, 100000);
      expect(store.expression, '1000.00', reason: 'typing continues from the result');
      expect(store.snapshot.entries, isEmpty, reason: 'equals alone is not a ledger write');
    });

    testWidgets('undo restores the previous expression and clears the error state',
        (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, CalcScreen(store: store)));
      await tester.pump();

      await _press(tester, '5');
      await _press(tester, '+');
      expect(store.hasError, isTrue);

      store.undo();
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));

      expect(store.expression, '5');
      expect(store.hasError, isFalse);
      expect(store.preview?.cents, 500);
    });

    testWidgets('commit writes exactly one entry and one tape row', (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, CalcScreen(store: store)));
      await tester.pump();

      for (final label in ['4', '0', '0', '+', '1', '0', '0']) {
        await _press(tester, label);
      }
      await tester.tap(find.text('Add as expense'));
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 250)));

      // One tap, one entry. The screen used to call addEntry and then
      // commitEquals, writing the same expense twice.
      expect(store.snapshot.entries, hasLength(1));
      expect(store.snapshot.entries.first.amountCents, 50000);
      expect(store.snapshot.entries.first.type, EntryType.expense);
      expect(store.snapshot.tape, hasLength(1));
      expect(store.snapshot.expenseCents, 50000);
    });
  });

  group('entry sheet', () {
    testWidgets('adds an expense with the typed amount, and the balance moves', (tester) async {
      final store = await _freshStore(tester);

      await tester.pumpWidget(_app(store, EntrySheet(store: store)));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '1234.56');
      await tester.pump();

      await tester.enterText(find.byType(TextField).last, 'Groceries');
      await tester.pump();

      await tester.tap(find.text('Add expense'));
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 250)));

      final added = store.snapshot.entries.first;
      expect(added.amountCents, 123456);
      expect(added.type, EntryType.expense);
      expect(added.note, 'Groceries');
      expect(store.snapshot.balanceCents, -123456);
    });

    testWidgets('rejects an empty amount instead of writing a zero entry', (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, EntrySheet(store: store)));
      await tester.pump();

      await tester.tap(find.text('Add expense'));
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 120)));

      expect(store.snapshot.entries, isEmpty);
      expect(find.textContaining('above zero'), findsOneWidget);
    });

    testWidgets('switching to Money in records income', (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, EntrySheet(store: store)));
      await tester.pump();

      await tester.tap(find.text('Money in'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '5000');
      await tester.pump();
      await tester.tap(find.text('Add income'));
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 250)));

      expect(store.snapshot.entries.first.type, EntryType.income);
      expect(store.snapshot.incomeCents, 500000);
      expect(store.snapshot.expenseCents, 0);
    });
  });

  group('ledger screen', () {
    testWidgets('shows entries and the month totals', (tester) async {
      final store = await _freshStore(tester);
      await real(tester, () async {
        await store.addEntry(
          type: EntryType.expense,
          amountCents: 250000,
          categoryId: 'food',
          note: 'Rent week',
        );
        await store.addEntry(
          type: EntryType.income,
          amountCents: 900000,
          categoryId: 'salary',
          note: 'Salary',
        );
      });

      await tester.pumpWidget(_app(store, LedgerScreen(store: store, onOpenCalc: () {})));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // The list is lazy: the second row is below the fold until you scroll,
      // exactly as it is on a phone.
      expect(find.text('Salary'), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('Rent week'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.text('Rent week'), findsOneWidget);
      expect(find.textContaining('6,500'), findsWidgets); // 9000 − 2500
    });

    testWidgets('empty state offers the first action', (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, LedgerScreen(store: store, onOpenCalc: () {})));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('No entries this month'), findsOneWidget);
      expect(find.text('Add entry'), findsOneWidget);
      expect(find.text('Add an entry'), findsNothing);
    });

    testWidgets('an empty new month points to earlier entries instead of looking deleted',
        (tester) async {
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      final now = DateTime.now();
      final prev = DateTime(now.year, now.month - 1, 15, 12);
      final prevLabel = DateFormat('MMMM yyyy').format(prev);
      await real(tester, () async {
        await store.addEntry(
          type: EntryType.expense,
          amountCents: 7500,
          categoryId: 'food',
          note: 'Earlier month entry',
          occurredAt: prev.millisecondsSinceEpoch,
        );
        await store.setMonth(now.year * 100 + now.month);
      });
      await tester.pumpWidget(
          _app(store, LedgerScreen(store: store, onOpenCalc: () {})));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('No entries this month'), findsOneWidget);
      expect(find.textContaining('Nothing was deleted'), findsOneWidget);
      expect(find.text('View $prevLabel'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('View $prevLabel'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('View $prevLabel'));
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 120)));
      expect(find.text('Earlier month entry'), findsOneWidget);
      expect(find.text('No entries this month'), findsNothing);
    });

    testWidgets('delete removes the row and undo puts it back', (tester) async {
      final store = await _freshStore(tester);
      final entry = await real(
        tester,
        () => store.addEntry(
          type: EntryType.expense,
          amountCents: 12345,
          categoryId: 'food',
          note: 'Undo probe',
        ),
      );

      await tester.pumpWidget(_app(store, LedgerScreen(store: store, onOpenCalc: () {})));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Undo probe'), findsOneWidget);

      final handle = await real(tester, () => store.deleteEntry(entry!.id));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Undo probe'), findsNothing);

      await real(tester, handle.undo);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Undo probe'), findsOneWidget);
    });
  });

  group('accessibility', () {
    testWidgets('calculator keys expose semantic labels', (tester) async {
      final handle = tester.ensureSemantics();
      _phoneSurface(tester);
      final store = await _freshStore(tester);
      await tester.pumpWidget(_app(store, CalcScreen(store: store)));
      await tester.pump();

      // The equals and delete keys are the two the user cannot read from a glyph.
      final labels = <String>{};
      void walk(SemanticsNode node) {
        if (node.label.isNotEmpty) labels.add(node.label);
        node.visitChildren((child) {
          walk(child);
          return true;
        });
      }

      walk(tester.getSemantics(find.byType(CalcScreen)));
      expect(labels, contains('Equals'));
      expect(labels, contains('Backspace'));

      handle.dispose();
    });
  });
}
