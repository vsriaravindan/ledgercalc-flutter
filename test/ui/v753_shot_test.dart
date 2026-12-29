// Review shots for the bottom "Add entry" pill on the real shell (dock
// included), in dark and light. PNGs on disk for a person to look at.
//
//   flutter test test/ui/v753_shot_test.dart
//   -> tool/shots/v753/01-ledger-add-pill.png, 02-ledger-add-pill-light.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Directory('tool/shots/v753')..createSync(recursive: true);
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot-boundary')),
    );
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<LedgerStore> _seeded(WidgetTester tester) async {
  return real(tester, () async {
    final dir = Directory.systemTemp.createTempSync('lc_shots753_');
    final db = await Db.openAt('${dir.path}/s.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final s = LedgerStore(repo);
    await s.init();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final (note, cat, cents) in [
      ('Dinner out', 'food', 184000),
      ('Metro card', 'transport', 50000),
      ('Rent', 'home', 2500000),
    ]) {
      await s.addEntry(
        type: EntryType.expense,
        amountCents: cents,
        note: note,
        categoryId: cat,
        occurredAt: now,
      );
    }
    return s;
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  for (final (name, dark) in [
    ('01-ledger-add-pill', true),
    ('02-ledger-add-pill-light', false),
  ]) {
    testWidgets('capture $name', (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = await _seeded(tester);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('shot-boundary'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? AppTheme.dark() : AppTheme.light(),
            home: AppShell(store: store, onThemeChanged: (_) {}),
          ),
        ),
      );
      await tester.pump();
      await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 250)));
      await _shot(tester, name);
    });
  }
}
