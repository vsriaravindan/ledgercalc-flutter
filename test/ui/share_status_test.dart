// Sharing status, where the person looks: the Private / Shared chip next to
// the ledger title, the chip on every ledger-picker row, and the one-tap share
// sheet that opens from either.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/ui/app_shell.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

import '../sync/fake_transport.dart';

Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async {
  final result = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return result as T;
}

Future<void> _tapAndSettle(WidgetTester tester, Finder finder,
    {int frames = 18}) async {
  await tester.tap(finder);
  await tester.pump();
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(() =>
        Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<LedgerStore> _store(
  WidgetTester tester, {
  FakeTransport? transport,
  String deviceId = 'dev-owner',
  String name = 'Sri',
}) async {
  return (await tester.runAsync(() async {
    final dir = Directory.systemTemp.createTempSync('lc_share_status_');
    final db = await Db.openAt('${dir.path}/s.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    await repo.setSetting('device_id', deviceId);
    await repo.setSetting('display_name', name);
    final store = LedgerStore(repo);
    await store.init();
    store.attachSync(SharedLedgerRepository(
      transport: transport ?? FakeTransport(),
      ids: SettingSyncIdStore(repo),
      sink: LedgerRepositorySink(repo),
      deviceId: deviceId,
      displayName: await repo.setting('display_name', ''),
    ));
    return store;
  }))!;
}

/// visa (private) + a2 calc (shared); visa is selected unless [activeName] says
/// otherwise.
Future<String> _twoLedgers(
  WidgetTester tester,
  LedgerStore store, {
  String activeName = 'visa',
}) async {
  return (await tester.runAsync(() async {
    final visaId = store.activeGroupId!;
    await store.renameGroup(visaId, 'visa');
    await store.createGroup('a2 calc');
    final a2 = store.snapshot.groups.firstWhere((g) => g.name == 'a2 calc');
    await store.addEntry(
      type: EntryType.expense,
      amountCents: 40500,
      categoryId: 'food',
      note: 'Poori',
    );
    final r = await store.shareGroupById(a2.id);
    expect(r.ok, isTrue, reason: r.error ?? '');
    await store.flushPendingPushes();
    await store.selectGroup(activeName == 'a2 calc' ? a2.id : visaId);
    return r.code!;
  }))!;
}

Future<void> _boot(WidgetTester tester, LedgerStore store) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.dark(),
    home: AppShell(store: store, onThemeChanged: (_) {}),
  ));
  await tester.pump();
  await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 250)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  testWidgets('the header shows Private and sharing from it turns it Shared',
      (tester) async {
    final store = await _store(tester);
    await _twoLedgers(tester, store);
    await _boot(tester, store);

    // visa is private; the shared a2 calc is not the open ledger.
    expect(find.text('Private'), findsOneWidget);
    expect(find.text('Shared'), findsNothing);

    await _tapAndSettle(tester, find.text('Private'));
    expect(find.text('Private ledger'), findsOneWidget);
    expect(find.text('Share ledger'), findsOneWidget);
    expect(find.text('Join with code'), findsOneWidget);

    await _tapAndSettle(tester, find.text('Share ledger'));
    final visaId = store.snapshot.activeGroup!.id;
    final code =
        store.snapshot.groups.firstWhere((g) => g.id == visaId).shareCode;
    expect(code, isNotNull);
    expect(code!.length, 6);
    expect(find.text(code), findsOneWidget);
    expect(find.text('On your friend’s phone too'), findsOneWidget);
    expect(store.snapshot.activeGroup?.id, visaId);

    await _tapAndSettle(tester, find.byTooltip('Close').last);
    expect(find.text('Shared'), findsOneWidget);
    expect(find.text('Private'), findsNothing);
  });

  testWidgets('stopping sharing confirms, then turns the ledger Private',
      (tester) async {
    final store = await _store(tester);
    await _twoLedgers(tester, store, activeName: 'a2 calc');
    final a2 = store.snapshot.groups.firstWhere((g) => g.name == 'a2 calc');
    await _boot(tester, store);

    expect(find.text('Shared'), findsOneWidget);
    await _tapAndSettle(tester, find.text('Shared'));
    expect(find.text('Stop sharing'), findsOneWidget);

    await _tapAndSettle(tester, find.text('Stop sharing'));
    expect(find.text("Stop sharing 'a2 calc'?"), findsOneWidget);
    expect(find.textContaining('The six-digit code stops working'), findsOneWidget);

    await _tapAndSettle(
        tester, find.widgetWithText(TextButton, 'Stop sharing'));
    expect(find.text('Private ledger'), findsOneWidget);
    expect(find.text('Share ledger'), findsOneWidget);
    expect(find.text('Join with code'), findsOneWidget);
    expect(find.text('Sharing stopped. This ledger is Private now.'), findsOneWidget);
    expect(await tester.runAsync(() => store.shareCodeFor(a2.id)), isNull);
    expect(store.snapshot.groups.firstWhere((g) => g.id == a2.id).shareCode,
        isNull);

    await _tapAndSettle(tester, find.byTooltip('Close').last);
    expect(find.text('Private'), findsOneWidget);
    expect(find.text('Shared'), findsNothing);
  });

  testWidgets('the picker marks every ledger and shares a row without switching',
      (tester) async {
    final store = await _store(tester);
    final a2Code = await _twoLedgers(tester, store);
    await _boot(tester, store);

    await _tapAndSettle(tester, find.byIcon(Icons.unfold_more_rounded));
    expect(find.text('Ledgers'), findsOneWidget);
    // One Private chip on the header behind the sheet, one on visa's row.
    expect(find.text('Private'), findsNWidgets(2));
    expect(find.text('Shared · $a2Code'), findsOneWidget);
    expect(find.text('Join with code'), findsOneWidget);

    // Share visa from its row chip; the picker stays on top of visa's page.
    await _tapAndSettle(tester, find.text('Private').last);
    expect(find.text('Private ledger'), findsOneWidget);
    await _tapAndSettle(tester, find.text('Share ledger'));
    final visaId = store.snapshot.groups.firstWhere((g) => g.name == 'visa').id;
    final visaCode =
        store.snapshot.groups.firstWhere((g) => g.id == visaId).shareCode!;
    expect(store.snapshot.activeGroup?.id, visaId,
        reason: 'sharing from the picker row must not change the open ledger');

    await _tapAndSettle(tester, find.byTooltip('Close').last);
    // Back on the picker: both ledgers now carry their code.
    expect(find.text('Private'), findsNothing);
    expect(find.text('Shared · $a2Code'), findsOneWidget);
    expect(find.text('Shared · $visaCode'), findsOneWidget);
  });

  testWidgets('Join with code sits next to Share ledger and joins a friend ledger',
      (tester) async {
    final server = FakeTransport();
    final owner =
        await _store(tester, transport: server, deviceId: 'dev-owner', name: 'Sri');
    final code = (await tester.runAsync(() async {
      await owner.addEntry(
        type: EntryType.expense,
        amountCents: 40500,
        categoryId: 'food',
        note: 'Poori',
      );
      final r = await owner.shareActiveGroup();
      await owner.flushPendingPushes();
      return r.code!;
    }))!;
    final mate =
        await _store(tester, transport: server, deviceId: 'dev-visga', name: 'Visga');
    await _boot(tester, mate);

    await _tapAndSettle(tester, find.text('Private'));
    expect(find.text('Share ledger'), findsOneWidget);
    expect(find.text('Join with code'), findsOneWidget);

    await _tapAndSettle(tester, find.text('Join with code'));
    expect(find.text('Join a ledger'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, code);
    await _tapAndSettle(tester, find.widgetWithText(TextButton, 'Join'));

    expect(mate.snapshot.activeGroup?.name, 'Personal');
    expect(mate.snapshot.entries.any((e) => e.note == 'Poori'), isTrue);
    expect(find.text('Poori'), findsOneWidget);
    expect(find.textContaining('Joined Personal'), findsOneWidget);
  });
}
