// Photographs the two new pieces for a person to look at: the "add from
// messages" sheet with rows ticked, and the delete-ledger confirmation.
//
// These are PNGs on disk, not goldens: the picture is for review, and the
// assertions in messages_and_delete_test.dart are what fails a build.
//
//   flutter test test/ui/v75_shots_test.dart
//   -> tool/shots/v75/10-messages-sheet.png, 11-delete-ledger.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/screens/ledger_screen.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async {
  final r = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return r as T;
}

Future<void> _loadFonts() async {
  // The icon face too: without it every Icon paints an empty box and the shot
  // would libel the screen.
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
  final dir = Directory('tool/shots/v75')..createSync(recursive: true);
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot-boundary')),
    );
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

const MethodChannel _sms = MethodChannel('com.aistudio.ledgercalc/sms');

Map<String, Object?> _row(String id, String sender, String body, int at) =>
    <String, Object?>{'id': id, 'sender': sender, 'body': body, 'receivedAt': at};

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

  setUpAll(() async {
    await _loadFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  testWidgets('capture the messages sheet and the delete confirmation', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final at = now.subtract(const Duration(days: 2)).millisecondsSinceEpoch;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_sms, (call) async => <Object?, Object?>{
              'outcome': 'ok',
              'messages': <Map<String, Object?>>[
                _row('m1', 'JD-INDBNK-S',
                    'Sent Rs.1,240.00 from A/c *1547 on 04-12-26 to Big Bazaar. '
                        'RRN 633890678899.Avl Bal Rs.182.06.Not you?SMS BLOCK to 9', at),
                _row('m2', 'AX-ICBCBK-S',
                    'INR 349.00 spent using ICICI Bank Card XX5005 on 04-Dec-26 on '
                        'SWIGGY. Avl Limit: INR 1,15,844.89.', at - 7200000),
                _row('m3', 'VM-HDFCBK-S',
                    'Rs.2,100.00 debited from A/c XX1547 on 03-12-26 to VPA '
                        'bescom@ybl (BESCOM). Avl Bal Rs.4,912.00.', at - 86400000),
                _row('m4', 'AD-AMZNIN-P',
                    'Big savings this week. Shop now on Amazon.', at),
              ],
            });

    final store = (await tester.runAsync(() async {
      final dir = Directory.systemTemp.createTempSync('lc_shots75_');
      final db = await Db.openAt('${dir.path}/s.db');
      final repo = LedgerRepository(db);
      await repo.seedIfEmpty();
      final s = LedgerStore(repo);
      await s.init();
      for (final (note, cat, cents, income) in [
        ('Dinner out', 'food', 184000, false),
        ('Metro card', 'transport', 50000, false),
        ('Rent', 'home', 2500000, false),
      ]) {
        await s.addEntry(
          type: income ? EntryType.income : EntryType.expense,
          amountCents: cents,
          note: note,
          categoryId: cat,
          occurredAt: now.millisecondsSinceEpoch,
        );
      }
      await s.createGroup('Trip');
      await s.selectGroup(s.snapshot.groups.first.id);
      return s;
    }))!;

    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot-boundary'),
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(body: LedgerScreen(store: store, onOpenCalc: () {})),
        ),
      ),
    );
    await tester.pump();
    await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 250)));

    // The ledger screen with the add-from-messages button in its header.
    await _shot(tester, '09-ledger-with-button');

    await _tapAndSettle(tester, find.byTooltip('Add from messages'));
    await _shot(tester, '10-messages-sheet');
    await _tapAndSettle(tester, find.text('Big Bazaar'));
    await _tapAndSettle(tester, find.text('Bescom'));
    await _shot(tester, '11-messages-selected');

    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await _tapAndSettle(tester, find.byIcon(Icons.unfold_more_rounded));
    await _shot(tester, '12-ledger-picker');
    await _tapAndSettle(tester, find.byTooltip('Delete Trip'));
    await _shot(tester, '13-delete-confirm');

    // Cancel, then the state with one ledger left: the row has no delete and
    // the sheet says why, which is the rule the owner asked for.
    await _tapAndSettle(tester, find.text('Cancel'));
    await _tapAndSettle(tester, find.byTooltip('Delete Personal'));
    await _tapAndSettle(tester, find.text('Delete ledger'));
    await _tapAndSettle(tester, find.byIcon(Icons.unfold_more_rounded));
    await _shot(tester, '14-last-ledger');
  });
}
