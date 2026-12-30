// Review shots for the sharing redesign: Private/Shared chip in the header,
// status chips in the ledger picker, and the per-ledger share sheet.
//
//   flutter test test/ui/v757_shot_test.dart
//   -> tool/shots/v757/01..04.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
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
  final r = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return r as T;
}

Future<void> _loadFonts() async {
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(
      File('/home/ubuntu/flutter/bin/cache/artifacts/material_fonts/'
              'MaterialIcons-Regular.otf')
          .readAsBytesSync(),
    )));
  await icons.load();
  for (final (family, files) in [
    ('Sora', ['Sora-400', 'Sora-500', 'Sora-600', 'Sora-700']),
    ('Inter', ['Inter-400', 'Inter-500', 'Inter-600']),
    (
      'JetBrainsMono',
      [
        'JetBrainsMono-Regular',
        'JetBrainsMono-Medium',
        'JetBrainsMono-SemiBold',
        'JetBrainsMono-Bold',
      ],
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

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Directory('tool/shots/v757')..createSync(recursive: true);
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot-boundary')),
    );
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _tapAndSettle(WidgetTester tester, Finder f, {int frames = 18}) async {
  await tester.tap(f);
  await tester.pump();
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<(LedgerStore, String)> _seeded(WidgetTester tester) async {
  return (await tester.runAsync(() async {
    final dir = Directory.systemTemp.createTempSync('lc_shots757_');
    final db = await Db.openAt('${dir.path}/s.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    await repo.setSetting('device_id', 'dev-owner');
    await repo.setSetting('display_name', 'Visakan');
    final s = LedgerStore(repo);
    await s.init();
    s.attachSync(SharedLedgerRepository(
      transport: FakeTransport(),
      ids: SettingSyncIdStore(repo),
      sink: LedgerRepositorySink(repo),
      deviceId: 'dev-owner',
      displayName: await repo.setting('display_name', ''),
    ));
    final visaId = s.activeGroupId!;
    await s.renameGroup(visaId, 'visa');
    final now = DateTime.now().millisecondsSinceEpoch;
    await s.addEntry(
      type: EntryType.expense,
      amountCents: 7500,
      categoryId: 'food',
      note: 'Bun butter jam',
      occurredAt: now,
    );
    await s.addEntry(
      type: EntryType.income,
      amountCents: 10000,
      categoryId: 'refund',
      note: 'Refund',
      occurredAt: now - 86400000,
    );
    await s.createGroup('a2 calc');
    final a2 = s.snapshot.groups.firstWhere((g) => g.name == 'a2 calc');
    await s.addEntry(
      type: EntryType.expense,
      amountCents: 40500,
      categoryId: 'food',
      note: 'Poori',
      occurredAt: now,
    );
    final share = await s.shareGroupById(a2.id);
    await s.flushPendingPushes();
    await s.selectGroup(visaId);
    return (s, share.code!);
  }))!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  testWidgets('capture sharing redesign', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final (store, a2Code) = await _seeded(tester);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot-boundary'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark(),
          home: AppShell(store: store, onThemeChanged: (_) {}),
        ),
      ),
    );
    await tester.pump();
    await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 250)));

    await _shot(tester, '01-header-private');
    await _tapAndSettle(tester, find.byIcon(Icons.unfold_more_rounded));
    await _shot(tester, '02-picker-statuses');
    await _tapAndSettle(tester, find.byTooltip('Close').last);
    await _tapAndSettle(tester, find.text('Private'));
    await _shot(tester, '03-share-private');
    await _tapAndSettle(tester, find.byTooltip('Close').last);
    await _tapAndSettle(tester, find.byIcon(Icons.unfold_more_rounded));
    await _tapAndSettle(tester, find.text('Shared · $a2Code'));
    await _shot(tester, '04-share-shared');
    await _tapAndSettle(tester, find.text('Stop sharing'));
    await _shot(tester, '06-stop-sharing-dialog');
  });

  testWidgets('capture settings sharing list', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final (store, _) = await _seeded(tester);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot-boundary'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark(),
          home: AppShell(store: store, onThemeChanged: (_) {}),
        ),
      ),
    );
    await tester.pump();
    await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 250)));
    await _tapAndSettle(tester, find.byIcon(Icons.settings_rounded).first);
    await tester.drag(find.text('Set it up once'), const Offset(0, -420));
    await tester.pump();
    await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 150)));
    await _shot(tester, '05-settings-sharing');
  });
}
