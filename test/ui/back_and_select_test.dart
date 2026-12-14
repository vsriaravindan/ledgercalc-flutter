// The three behaviours the person asked for in this pass, driven the way the
// phone drives them.
//
// 1. Deleting is deliberate. Swipe is gone, so a long-press (or the row menu)
//    starts a selection, the rows carry a tick, and the delete asks for a count
//    before it touches anything. A test that only found the word "Delete" would
//    pass on a button wired to nothing, so each step asserts on the store.
// 2. The all-months view is honest: the hero says the whole-ledger total and the
//    budget ring does not appear (a monthly limit against many months reads as
//    500% and means nothing).
// 3. The back button never exits the app on the first press: from another tab it
//    returns to the ledger, and inside the ledger it closes a selection first.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/app_shell.dart';
import 'package:ledgercalc/src/ui/components/buttons.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// Runs [body] on the real event loop (so SQLite work completes), then pumps the
/// frames it caused. A widget test's fake clock never finishes a database read.
Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async {
  final result = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return result as T;
}

Future<LedgerStore> _freshStore(WidgetTester tester) async {
  final s = (await tester.runAsync(() async {
    final dir = Directory.systemTemp.createTempSync('lc_bselect_');
    final db = await Db.openAt('${dir.path}/s.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final store = LedgerStore(repo);
    await store.init();
    return store;
  }))!;
  await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 120)));
  return s;
}

/// Adds [n] expenses to the current ledger, so the list has rows to select.
Future<void> _seedRows(WidgetTester tester, LedgerStore s, int n) async {
  await tester.runAsync(() async {
    for (var i = 0; i < n; i++) {
      await s.addEntry(
        type: EntryType.expense,
        amountCents: 10000 + i * 500,
        note: 'row $i',
        occurredAt: DateTime.now().millisecondsSinceEpoch - i * 60000,
      );
    }
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
}

Widget _shell(LedgerStore store) => MaterialApp(
      theme: AppTheme.dark(),
      home: AppShell(store: store, onThemeChanged: (_) {}),
    );

Future<void> _boot(WidgetTester tester, LedgerStore store) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_shell(store));
  await tester.pump();
  await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 200)));
}

/// Taps, then pumps frames *and* real time until the work behind it lands.
///
/// A dialog closing needs frames to run its pop animation, and the delete behind
/// it needs the real event loop for SQLite. Doing only one of the two leaves the
/// future unresolved and the test passes on a screen that never changed.
Future<void> _tapAndSettle(WidgetTester tester, Finder finder,
    {int frames = 14}) async {
  await tester.tap(finder);
  await tester.pump();
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(() =>
        Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Presses the Android back button the way the platform does.
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  group('back button', () {
    testWidgets('one press on the Calc tab returns to the ledger', (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 2);
      await _boot(tester, store);

      // Onto the calculator, the way the dock does it.
      await tester.tap(find.text('Calc').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('CALCULATOR'), findsWidgets);

      await _back(tester);

      // The ledger's own header is the proof we are back on tab 0, not that the
      // calculator merely stopped rendering.
      expect(find.text('Activity'), findsOneWidget);
      expect(find.text('row 0'), findsOneWidget);
    });

    testWidgets('one press on Insights returns to the ledger', (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 2);
      await _boot(tester, store);

      await tester.tap(find.text('Insights').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Where it goes'), findsOneWidget);

      await _back(tester);
      expect(find.text('row 0'), findsOneWidget);
    });

    testWidgets('one press on Settings returns to the ledger', (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 2);
      await _boot(tester, store);

      await tester.tap(find.text('Settings').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Set it up once'), findsOneWidget);

      await _back(tester);
      expect(find.text('row 0'), findsOneWidget);
    });

    testWidgets('a selection eats the first press, and the rows stay',
        (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 3);
      final before = store.snapshot.entries.length;
      await _boot(tester, store);

      // Long-press is how select mode starts on a phone.
      await tester.longPress(find.text('row 0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Select entries'), findsOneWidget,
          reason: 'the selection bar must appear on a long-press');
      expect(store.snapshot.entries.length, before,
          reason: 'entering select mode must never delete anything');

      await _back(tester);

      // One press closed the selection, not the screen and not the app.
      expect(find.text('Select entries'), findsNothing);
      expect(find.text('row 0'), findsOneWidget);
      expect(store.snapshot.entries.length, before);
    });
  });

  group('select mode', () {
    testWidgets('long-press ticks the row, and ticking more counts them',
        (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 3);
      await _boot(tester, store);

      await tester.longPress(find.text('row 0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Long-press opens select mode empty; the ticks are the person's.
      expect(find.text('Select entries'), findsOneWidget);

      await tester.tap(find.text('row 0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1 of 3 selected'), findsOneWidget);

      await tester.tap(find.text('row 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('2 of 3 selected'), findsOneWidget);

      // A tap in select mode must not open the entry sheet.
      expect(find.text('Amount'), findsNothing);
      expect(store.snapshot.entries.length, 3);
    });

    testWidgets('delete asks first, and cancel leaves every row alone',
        (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 3);
      await _boot(tester, store);

      await tester.longPress(find.text('row 0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('row 0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.widgetWithText(Btn3, 'Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Delete this entry?'), findsOneWidget,
          reason: 'the confirmation names the count');
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(store.snapshot.entries.length, 3,
          reason: 'cancel must not delete');
    });

    testWidgets('confirming deletes the ticked rows in one undoable action',
        (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 3);
      await _boot(tester, store);

      await tester.longPress(find.text('row 0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('row 0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('row 2'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.widgetWithText(Btn3, 'Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Delete 2 entries?'), findsOneWidget);

      await _tapAndSettle(tester, find.widgetWithText(TextButton, 'Delete'));

      expect(store.snapshot.entries.length, 1, reason: 'two of three are gone');
      expect(store.snapshot.entries.single.note, 'row 1');
      expect(find.textContaining('Deleted 2 entries'), findsOneWidget);

      // One undo brings both back: that is the whole point of deleting as a
      // batch rather than as two separate presses.
      final snack = tester.widget<SnackBar>(find.byType(SnackBar));
      snack.action!.onPressed();
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() =>
            Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(store.snapshot.entries.length, 3);
    });

    testWidgets('the row menu reaches select mode without a long-press',
        (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 2);
      await _boot(tester, store);

      await tester.tap(find.byTooltip('Entry actions').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Select entries'), findsOneWidget);

      await tester.tap(find.text('Select entries'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('1 of 2 selected'), findsOneWidget);
    });

    testWidgets('there is no Dismissible left in the list', (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 3);
      await _boot(tester, store);
      expect(find.byType(Dismissible), findsNothing,
          reason: 'swipe-to-delete was removed on purpose');
    });
  });

  group('all months', () {
    testWidgets('the hero says every month and the budget card is hidden',
        (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 2);
      await real(tester, () async {
        await store.setBudget(limitCents: 500000);
      });
      await _boot(tester, store);

      // A budget exists in this month, so its card is on screen to begin with.
      expect(find.text('Budgets'), findsOneWidget);

      await _tapAndSettle(tester, find.text('All months'));

      expect(store.allMonths, isTrue);
      // MicroLabel upper-cases, so the hero reads EVERY MONTH.
      expect(find.text('EVERY MONTH'), findsWidgets);
      expect(find.textContaining('across every month'), findsWidgets);
      expect(find.text('Budgets'), findsNothing,
          reason: 'a monthly limit cannot be measured across many months');
    });

    testWidgets('picking a month leaves the all-months view', (tester) async {
      final store = await _freshStore(tester);
      await _seedRows(tester, store, 2);
      await _boot(tester, store);

      await real(tester, () => store.setAllMonths(true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.allMonths, isTrue);

      await real(tester, () => store.setMonth(store.monthKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.allMonths, isFalse,
          reason: 'choosing a month must clear the combined view');
    });
  });
}
