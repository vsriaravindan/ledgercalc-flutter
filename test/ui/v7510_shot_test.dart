// Review shot for the month-rollover empty state: on the 1st of a new month
// the view says nothing was deleted and offers a jump to the previous month.
//
//   flutter test test/ui/v7510_shot_test.dart
//   -> tool/shots/v7510/01-empty-month-jump.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/app_shell.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  testWidgets('capture empty month with jump to earlier entries', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = (await tester.runAsync(() async {
      final dir = Directory.systemTemp.createTempSync('lc_shots7510_');
      final db = await Db.openAt('${dir.path}/s.db');
      final repo = LedgerRepository(db);
      await repo.seedIfEmpty();
      final s = LedgerStore(repo);
      await s.init();
      final now = DateTime.now();
      final prev = DateTime(now.year, now.month - 1, 18, 12);
      await s.addEntry(
        type: EntryType.expense,
        amountCents: 7500,
        categoryId: 'food',
        note: 'Bun butter jam',
        occurredAt: prev.millisecondsSinceEpoch,
      );
      await s.addEntry(
        type: EntryType.income,
        amountCents: 10000,
        categoryId: 'refund',
        note: 'Refund',
        occurredAt: prev.millisecondsSinceEpoch,
      );
      // Open the current (still empty) month.
      await s.setMonth(now.year * 100 + now.month);
      return s;
    }))!;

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
    // Scroll the empty card into view if the hero pushes it down.
    final jump = find.textContaining('View ');
    if (jump.evaluate().isNotEmpty) {
      await tester.ensureVisible(jump);
      await tester.pump();
    }
    final dir = Directory('tool/shots/v7510')..createSync(recursive: true);
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot-boundary')),
      );
      final image = await boundary.toImage(pixelRatio: 2.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${dir.path}/01-empty-month-jump.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    expect(jump, findsOneWidget);
    expect(find.textContaining('Nothing was deleted'), findsOneWidget);
    final prevLabel = DateFormat('MMMM yyyy')
        .format(DateTime(DateTime.now().year, DateTime.now().month - 1));
    expect(find.textContaining(prevLabel), findsWidgets);
  });
}
