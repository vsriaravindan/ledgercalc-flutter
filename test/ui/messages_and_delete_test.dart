// Two owner-facing behaviours, driven through the real widgets:
//
//   A3 — "Add from messages": a sheet that reads the inbox through the method
//        channel, filters it with the same `spendingFrom` the app ships, offers
//        rows, and writes nothing until confirm.
//   B  — deleting a ledger from the picker: a trailing affordance, a
//        confirmation that names the ledger and its entry count, cancel that
//        changes nothing, a fallback when the open ledger goes, and a refusal
//        for the last one.
//
// Nothing here proves the app runs on a phone — this machine has no device and
// no emulator. What it proves is that the widgets do the right thing when the
// store and the channel behave as they do on one. The channel is mocked with
// the exact map `SmsInboxReader.kt` returns, so the parsing path under test is
// the real one, not a stub of it.
//
// Each test that matters is written so it goes red when its rule is removed;
// the two that must never quietly pass (the confirmation, and the last-ledger
// refusal) were checked by deleting the guard and watching them fail.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/screens/ledger_screen.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// Runs [body] on the real event loop, so SQLite work actually completes.
Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async {
  final r = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return r as T;
}

Future<LedgerStore> _freshStore(WidgetTester tester, {String tag = 'ui'}) async {
  final s = (await tester.runAsync(() async {
    final dir = Directory.systemTemp.createTempSync('lc_${tag}_');
    final db = await Db.openAt('${dir.path}/t.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final store = LedgerStore(repo);
    await store.init();
    // Messages carry their own dates, which can fall in the previous month
    // when the suite runs on the 1st; view all months so snapshot assertions
    // are about what was added, not which month the clock is in.
    await store.setAllMonths(true);
    return store;
  }))!;
  await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 120)));
  return s;
}

Widget _app(LedgerStore store) => MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(
        body: LedgerScreen(store: store, onOpenCalc: () {}),
      ),
    );

/// The real map shape `SmsInboxReader.kt` returns for `readInbox`.
const MethodChannel _sms = MethodChannel('com.aistudio.ledgercalc/sms');

/// The app's real faces.
///
/// The test binding draws every glyph as an em square, roughly twice the width
/// of Inter, which reports overflows that never happen on a phone. The narrow
/// phone test below is the only one where that matters, and it is the one that
/// would otherwise fail for the wrong reason.
Future<void> _loadFonts() async {
  for (final (family, files) in [
    ('Sora', ['Sora-400', 'Sora-500', 'Sora-600', 'Sora-700']),
    ('Inter', ['Inter-400', 'Inter-500', 'Inter-600']),
    (
      'JetBrainsMono',
      ['JetBrainsMono-Regular', 'JetBrainsMono-Medium', 'JetBrainsMono-SemiBold'],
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

void _mockSms(
  Future<Object?> Function(MethodCall call) handler,
) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_sms, (call) async => handler(call));
}

Map<Object?, Object?> _ok(List<Map<String, Object?>> rows) =>
    <Object?, Object?>{'outcome': 'ok', 'messages': rows};

Map<String, Object?> _row(
  String id,
  String sender,
  String body,
  int at,
) =>
    <String, Object?>{
      'id': id,
      'sender': sender,
      'body': body,
      'receivedAt': at,
    };

/// A UPI debit, the owner's main case.
Map<String, Object?> _upi(String id, int at, {String who = 'Big Bazaar'}) => _row(
      id,
      'JD-INDBNK-S',
      'Sent Rs.1,240.00 from A/c *1547 on 04-12-26 to $who.'
      'RRN 633890678899.Avl Bal Rs.182.06.Not you?SMS BLOCK to 9',
      at,
    );

/// A card repayment: already counted by whatever the card bought, so it must
/// never be offered as spending.
Map<String, Object?> _repayment(String id, int at) => _row(
      id,
      'AX-ICICIT-S',
      'Repayment of Rs 5,000.00 received for the ICICI Bank Credit Card XX5005 '
      'on 04-Dec-26. Thank you.',
      at,
    );

Future<void> _openPicker(WidgetTester tester) async {
  // The header's own "open the ledger list" chevron: unique on the screen, so
  // the test opens the picker the same way whatever ledger is open.
  await tester.tap(find.byIcon(Icons.unfold_more_rounded));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Boots the screen with the real frame size of a phone.
Future<void> _boot(WidgetTester tester, LedgerStore store) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(store));
  await tester.pump();
  await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 200)));
}

/// Taps and lets real time run, so a dialog's pop and a store write both land.
Future<void> _tapAndSettle(WidgetTester tester, Finder f, {int frames = 16}) async {
  await tester.tap(f);
  await tester.pump();
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(_loadFonts);

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_sms, null);
  });

  // ------------------------------------------------------ A3 review sheet

  group('add from messages', () {
    testWidgets('offers a UPI debit, leaves out the card repayment, and adds nothing until confirm',
        (tester) async {
      final at = DateTime.now().subtract(const Duration(days: 2)).millisecondsSinceEpoch;
      _mockSms((call) async => _ok(<Map<String, Object?>>[
            _upi('m1', at),
            _repayment('m2', at),
          ]));
      final store = await _freshStore(tester, tag: 'msg');
      await _boot(tester, store);
      final before = store.snapshot.entries.length;

      await _tapAndSettle(tester, find.byTooltip('Add from messages'));

      // The UPI row is offered by its beneficiary…
      expect(find.text('Big Bazaar'), findsOneWidget);
      expect(find.textContaining('1,240.00'), findsWidgets);
      // …and the repayment is not, because the filter drops it.
      expect(find.textContaining('Repayment'), findsNothing);
      expect(find.text('1 message selected'), findsNothing);

      // Opening the sheet wrote nothing.
      expect(store.snapshot.entries.length, before);
      expect(await real(tester, () => store.entryCountForGroup(store.activeGroupId!)), 0);

      await _tapAndSettle(tester, find.text('Big Bazaar'));
      expect(find.text('1 message selected'), findsOneWidget);

      // Still nothing written: ticking a row is not confirming it.
      expect(store.snapshot.entries.length, before);

      await _tapAndSettle(tester, find.text('Add to ledger'));
      expect(store.snapshot.entries.length, before + 1);
      final added = store.snapshot.entries.firstWhere((e) => e.note == 'Big Bazaar');
      expect(added.type, EntryType.expense);
      expect(added.amountCents, 124000);
      expect(
        DateTime.fromMillisecondsSinceEpoch(added.occurredAt).day,
        DateTime.fromMillisecondsSinceEpoch(at).day,
        reason: 'the entry belongs on the day the money moved, not today',
      );
    });

    testWidgets('a message already added is never offered again', (tester) async {
      final at = DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch;
      _mockSms((call) async => _ok(<Map<String, Object?>>[_upi('m1', at)]));
      final store = await _freshStore(tester, tag: 'dedupe');
      await _boot(tester, store);

      await _tapAndSettle(tester, find.byTooltip('Add from messages'));
      await _tapAndSettle(tester, find.text('Big Bazaar'));
      await _tapAndSettle(tester, find.text('Add to ledger'));
      expect(store.snapshot.entries, hasLength(1));

      // Same inbox, second visit. The message must not be on offer again: no
      // row, so no confirm bar either, and the sheet says why it is empty.
      await _tapAndSettle(tester, find.byTooltip('Add from messages'));
      expect(find.text('Add to ledger'), findsNothing);
      expect(
        find.text('Every spending message in this range is already in the ledger.'),
        findsOneWidget,
      );
      // And nothing was written a second time.
      expect(store.snapshot.entries, hasLength(1));
    });

    testWidgets('a refused permission is said in words, not shown as an empty list',
        (tester) async {
      _mockSms((call) async => <Object?, Object?>{
            'outcome': 'permissionDenied',
            'messages': <Object?>[],
          });
      final store = await _freshStore(tester, tag: 'perm');
      await _boot(tester, store);

      await _tapAndSettle(tester, find.byTooltip('Add from messages'));

      expect(find.text('Messages are not allowed'), findsOneWidget);
      expect(find.textContaining('Android settings'), findsOneWidget);
      // The distinction that matters: never "nothing found" for this case.
      expect(find.textContaining('Nothing to add'), findsNothing);
      expect(find.textContaining('Try again'), findsOneWidget);
    });

    testWidgets('a device with no SMS provider says so and offers no rows', (tester) async {
      _mockSms((call) async => <Object?, Object?>{
            'outcome': 'noProvider',
            'messages': <Object?>[],
          });
      final store = await _freshStore(tester, tag: 'noprov');
      await _boot(tester, store);

      await _tapAndSettle(tester, find.byTooltip('Add from messages'));
      expect(find.text('No messages on this device'), findsOneWidget);
      expect(find.text('Nothing selected'), findsNothing);
    });

    testWidgets('messages that carry no spending say nothing was found in the range',
        (tester) async {
      final at = DateTime.now().subtract(const Duration(days: 3)).millisecondsSinceEpoch;
      _mockSms((call) async => _ok(<Map<String, Object?>>[
            _row('p1', 'AD-AMZNIN-P', 'Big savings this week. Shop now on Amazon.', at),
            _repayment('p2', at),
          ]));
      final store = await _freshStore(tester, tag: 'none');
      await _boot(tester, store);

      await _tapAndSettle(tester, find.byTooltip('Add from messages'));
      expect(find.textContaining('Nothing to add in the last 30 days'), findsOneWidget);
    });

    testWidgets('income arrives as income, spending as expense', (tester) async {
      final at = DateTime.now().subtract(const Duration(days: 5)).millisecondsSinceEpoch;
      _mockSms((call) async => _ok(<Map<String, Object?>>[
            _upi('in1', at, who: 'Big Bazaar'),
            _row(
              'in2',
              'VM-HDFCBK-S',
              'Rs.500.00 credited to your account XX1547 on 04-12-26 by UPI ref 1234. '
              'Avl Bal Rs.2,000.00.',
              at,
            ),
          ]));
      final store = await _freshStore(tester, tag: 'income');
      await _boot(tester, store);

      await _tapAndSettle(tester, find.byTooltip('Add from messages'));
      await _tapAndSettle(tester, find.text('Big Bazaar'));
      // The credit row, selected by its amount label.
      await _tapAndSettle(tester, find.textContaining('+₹500.00').first);
      expect(find.text('2 messages selected'), findsOneWidget);

      await _tapAndSettle(tester, find.text('Add to ledger'));
      final types = store.snapshot.entries.map((e) => e.type).toSet();
      expect(types, containsAll(<EntryType>[EntryType.income, EntryType.expense]));
    });

    testWidgets('the sheet and its confirm bar fit a 320px phone', (tester) async {
      // The narrowest width the spec names. Long merchant names and a five-figure
      // total are where a Row-based bar overflows, so this is the case to pin.
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final at = DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch;
      _mockSms((call) async => _ok(<Map<String, Object?>>[
            _upi('m1', at,
                who: 'Sri Balaji Whole Sale Provisions and General Merchants'),
            _upi('m2', at - 60000, who: 'Swiggy'),
          ]));
      final store = await _freshStore(tester, tag: 'narrow');
      await tester.pumpWidget(_app(store));
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 200)));

      await _tapAndSettle(tester, find.byTooltip('Add from messages'));
      // The long name is the case that overflows a naive Row: tick it, which
      // brings the confirm bar's running total on screen at the same time.
      await _tapAndSettle(tester, find.textContaining('Sri Balaji'));

      expect(find.text('1 message selected'), findsOneWidget);
      expect(find.textContaining('1,240.00 out'), findsOneWidget);
      // A 20px RenderFlex overflow is reported as an exception, not a silent
      // clip, so this is the assertion that catches it.
      expect(tester.takeException(), isNull);
    });

    testWidgets('the date range is a choice, and it is passed to the read', (tester) async {
      final asked = <int>[];
      _mockSms((call) async {
        final args = (call.arguments as Map<Object?, Object?>?) ?? const {};
        asked.add((args['sinceMs'] as num?)?.toInt() ?? 0);
        return <Object?, Object?>{
          'outcome': 'empty',
          'messages': <Object?>[],
        };
      });
      final store = await _freshStore(tester, tag: 'range');
      await _boot(tester, store);

      await _tapAndSettle(tester, find.byTooltip('Add from messages'));
      expect(asked, hasLength(1));
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final firstWindowDays = (nowMs - asked.first) / 86400000;
      expect(firstWindowDays, closeTo(30, 1), reason: 'the default window is 30 days');

      await _tapAndSettle(tester, find.text('7 days'));
      expect(asked, hasLength(2));
      final secondWindowDays = (nowMs - asked.last) / 86400000;
      expect(secondWindowDays, closeTo(7, 1));
      // The read came back with no messages at all in the narrower window,
      // which is a different sentence from "nothing in it was spending".
      expect(find.text('No messages in the last 7 days'), findsOneWidget);
    });
  });

  // ------------------------------------------------- B2 rename a ledger

  group('edit a ledger name', () {
    testWidgets('the pencil is visible on every row and renames in place',
        (tester) async {
      final store = await _freshStore(tester, tag: 'rename');
      await real(tester, () async {
        await store.createGroup('Trip');
        store.selectGroup(store.snapshot.groups.first.id);
      });
      await _boot(tester, store);

      await _openPicker(tester);
      // Both ledgers carry an edit control, including the last ledger that has
      // no delete button.
      expect(find.byTooltip('Edit name of Trip'), findsOneWidget);
      expect(find.byTooltip('Edit name of Personal'), findsOneWidget);

      await _tapAndSettle(tester, find.byTooltip('Edit name of Trip'));
      expect(find.text('Rename ledger'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'Goa trip');
      await tester.pump();
      await _tapAndSettle(tester, find.widgetWithText(TextButton, 'Save'));

      expect(store.snapshot.groups.any((g) => g.name == 'Goa trip'), isTrue);
      expect(store.snapshot.groups.any((g) => g.name == 'Trip'), isFalse);
      // The open picker shows the new name straight away.
      expect(find.text('Goa trip'), findsOneWidget);
    });
  });

  // -------------------------------------------------------- B delete ledger

  group('delete a ledger', () {
    testWidgets('the confirmation names the ledger and its real entry count', (tester) async {
      final store = await _freshStore(tester, tag: 'del_confirm');
      // Two entries in a second ledger, written through the real store.
      await real(tester, () async {
        await store.createGroup('Trip');
        await store.addEntry(type: EntryType.expense, amountCents: 500, note: 'tea');
        await store.addEntry(type: EntryType.expense, amountCents: 700, note: 'bus');
        store.selectGroup(store.snapshot.groups.first.id);
      });
      await _boot(tester, store);

      await _openPicker(tester);
      expect(find.text('Trip'), findsOneWidget);

      await _tapAndSettle(tester, find.byTooltip('Delete Trip'));

      // The title names the ledger; the body counts what will go with it.
      expect(find.text("Delete 'Trip'?"), findsOneWidget);
      expect(find.textContaining('all 2 entries'), findsOneWidget);
      expect(find.textContaining('cannot be undone'), findsOneWidget);

      // Cancel is the focused control, never the destructive one.
      final cancel = tester.widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'));
      expect(cancel.autofocus, isTrue);
      final del = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Delete ledger'),
      );
      expect(del.autofocus, isFalse);

      // Cancel changes nothing.
      await _tapAndSettle(tester, find.text('Cancel'));
      expect(store.snapshot.groups.any((g) => g.name == 'Trip'), isTrue);
    });

    testWidgets('confirming deletes the ledger and its entries', (tester) async {
      final store = await _freshStore(tester, tag: 'del_go');
      await real(tester, () async {
        await store.createGroup('Trip');
        await store.addEntry(type: EntryType.expense, amountCents: 500, note: 'tea');
        store.selectGroup(store.snapshot.groups.first.id);
      });
      final tripId = store.snapshot.groups.firstWhere((g) => g.name == 'Trip').id;
      await _boot(tester, store);

      await _openPicker(tester);
      await _tapAndSettle(tester, find.byTooltip('Delete Trip'));
      await _tapAndSettle(tester, find.text('Delete ledger'));

      expect(store.snapshot.groups.any((g) => g.name == 'Trip'), isFalse);
      // The entries went with it, not orphaned under a dead group id.
      expect(await real(tester, () => store.entryCountForGroup(tripId)), 0);
      // The sheet closed, so nothing on screen still points at the gone ledger.
      expect(find.text('Ledgers'), findsNothing);
    });

    testWidgets('deleting the open ledger falls back to a ledger that still exists',
        (tester) async {
      final store = await _freshStore(tester, tag: 'del_active');
      await real(tester, () async {
        await store.createGroup('Trip');
      });
      final tripId = store.activeGroupId!;
      await _boot(tester, store);
      // The header shows the open ledger, which is "Trip".
      expect(find.text('Trip'), findsOneWidget);

      await _openPicker(tester);
      await _tapAndSettle(tester, find.byTooltip('Delete Trip'));
      await _tapAndSettle(tester, find.text('Delete ledger'));

      // The store moved off the deleted group…
      expect(store.activeGroupId, isNotNull);
      expect(store.activeGroupId, isNot(tripId));
      // …to a group it actually holds, so a reopen (which persists this id)
      // cannot land back on a deleted one.
      expect(
        store.snapshot.groups.any((g) => g.id == store.activeGroupId),
        isTrue,
      );
      // …and the screen now names a ledger that exists, not the dead one.
      expect(find.text('Trip'), findsNothing);
      expect(find.text('Personal'), findsWidgets);
      expect(find.text('All ledgers'), findsNothing);
    });

    testWidgets('the last ledger has no delete, and the reason is on screen', (tester) async {
      final store = await _freshStore(tester, tag: 'del_last');
      await _boot(tester, store);
      expect(store.snapshot.groups, hasLength(1));

      await _openPicker(tester);
      expect(find.byTooltip('Delete Personal'), findsNothing);
      expect(
        find.textContaining('Your only ledger stays'),
        findsOneWidget,
      );

      // And the rule is enforced under the UI too: a second caller cannot
      // empty the list either.
      final ok = await real(tester, () => store.deleteGroup(store.activeGroupId!));
      expect(ok, isFalse);
      expect(store.snapshot.groups, hasLength(1));
    });
  });
}
