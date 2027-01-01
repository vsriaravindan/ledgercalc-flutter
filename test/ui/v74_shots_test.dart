// Photograph the two states this pass is about, through the same widget tree the
// phone builds, so the picture cannot drift from the code.
//
// These are PNGs on disk rather than golden comparisons: the app's fonts and its
// Impeller rendering on a desktop window differ from the test binding by a few
// pixels, and a golden that has to be regenerated on every element change stops
// being a check. The picture is for a person to look at; the assertions next to
// it are what fail a build.
//
//   flutter test test/ui/v74_shots_test.dart
//   -> tool/shots/v74/10-select-mode.png, 11-confirm.png, 12-all-months.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/notice.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/app_shell.dart';
import 'package:ledgercalc/src/ui/components/buttons.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async {
  final result = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return result as T;
}

/// The real faces, or every glyph is a fallback em square and the shot is a lie.
Future<void> _loadFonts() async {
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
  final dir = Directory('tool/shots/v74')..createSync(recursive: true);
  final path = '${dir.path}/$name.png';
  await tester.runAsync(() async {
    final view = tester.view;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot-boundary')),
    );
    final image = await boundary.toImage(pixelRatio: 1.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
    // Keep the analyzer honest about the unused `view` binding.
    assert(view.devicePixelRatio > 0);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  testWidgets('capture select mode, the confirm, and all months', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = (await tester.runAsync(() async {
      final dir = Directory.systemTemp.createTempSync('lc_shots74_');
      final db = await Db.openAt('${dir.path}/s.db');
      final repo = LedgerRepository(db);
      await repo.seedIfEmpty();
      final s = LedgerStore(repo);
      await s.init();
      // Real rows, so the list is the thing the shot is about. seedIfEmpty only
      // creates the ledger and its categories.
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final (note, cat, cents, income) in [
        ('Dinner out', 'food', 184000, false),
        ('Flight refund', 'other', 750000, true),
        ('Metro card', 'transport', 50000, false),
        ('Rent', 'home', 2500000, false),
      ]) {
        await s.addEntry(
          type: income ? EntryType.income : EntryType.expense,
          amountCents: cents,
          note: note,
          categoryId: cat,
          occurredAt: now,
        );
      }
      await s.setBudget(limitCents: 500000);
      // Three changes the other phone made, so the badge and the list have
      // something real to show in the picture.
      final gid = s.activeGroupId ?? 'g1';
      final t = DateTime.now().millisecondsSinceEpoch;
      for (final n in [
        SyncNotice(
          id: 'sn1',
          groupId: gid,
          kind: SyncNoticeKind.deleted,
          actorName: 'Sri',
          entryLocalId: '',
          at: t - 120000,
          amountCents: 120000,
          entryType: EntryType.expense,
          label: 'Petrol',
          expression: '2209*3',
        ),
        SyncNotice(
          id: 'sn2',
          groupId: gid,
          kind: SyncNoticeKind.edited,
          actorName: 'Ravi',
          entryLocalId: '',
          at: t - 900000,
          amountCents: 40000,
          entryType: EntryType.expense,
          label: 'Petrol',
          oldAmountCents: 90000,
        ),
        SyncNotice(
          id: 'sn3',
          groupId: gid,
          kind: SyncNoticeKind.restored,
          actorName: 'Ravi',
          entryLocalId: '',
          at: t - 3600000,
          amountCents: 120000,
          entryType: EntryType.expense,
          label: 'Petrol',
        ),
      ]) {
        await repo.addNotice(n);
      }
      await s.refreshNotices();
      return s;
    }))!;

    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot-boundary'),
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: AppShell(store: store, onThemeChanged: (_) {}),
        ),
      ),
    );
    await tester.pump();
    await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 400)));

    // All months first: the hero must say EVERY MONTH and no budget card.
    await tester.tap(find.text('All months'));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() =>
          Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(store.allMonths, isTrue);
    expect(find.text('EVERY MONTH'), findsWidgets);
    expect(find.text('Budgets'), findsNothing);
    await _shot(tester, '10-all-months');

    // Back to the current month (today's month, wherever the clock is), then select mode.
    await tester.tap(find.text(DateFormat('MMM').format(DateTime.now())).first);
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() =>
          Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('Budgets'), findsOneWidget, reason: 'the card is back in a month');

    // The first entry row, by its own key. 'Food' is both a filter chip and a
    // row subtitle, so text alone would long-press the chip and do nothing.
    final id = store.snapshot.entries.first.id;
    final firstRow = find.byKey(ValueKey(id));
    expect(firstRow, findsOneWidget);
    await tester.longPress(firstRow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Select entries'), findsOneWidget);
    await _shot(tester, '11-select-mode');

    // Tick one row, then the confirmation.
    await tester.tap(firstRow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('selected'), findsWidgets);
    await tester.tap(find.widgetWithText(Btn3, 'Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Delete'), findsWidgets);
    await _shot(tester, '12-confirm');

    // Cancel the dialog, leave select mode, then open the notice list.
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    if (find.byTooltip('Cancel selection').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Cancel selection'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('3'), findsWidgets, reason: 'the badge counts unseen');
    await _shot(tester, '13-badge');

    await tester.tap(find.bySemanticsLabel('3 changes from the other phone'));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() =>
          Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('What changed'), findsOneWidget);
    await _shot(tester, '14-notices');
  });
}
