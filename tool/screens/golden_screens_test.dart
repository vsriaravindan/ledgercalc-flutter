// Renders the real screens to PNGs at phone size, with the real fonts loaded.
//
// The Xvfb + `import -window root` route proved unreliable on this box: every
// capture came back byte-identical whatever was on screen, i.e. a frozen
// framebuffer rather than a picture of the app. This renders the actual widget
// tree through Flutter's own rasteriser instead, so the pixels are the layout.
//
// Update the images with:
//   flutter test tool/screens/golden_screens_test.dart --update-goldens
// They land in tool/screens/goldens/ next to this file.
//
// Deliberately NOT in test/: the ledger groups rows by "Today"/"Yesterday",
// so the pixels change at midnight and a golden there would fail every day
// without anything being wrong. These are proof-of-layout screenshots, not
// assertions.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/screens/calc_screen.dart';
import 'package:ledgercalc/src/ui/screens/entry_sheet.dart';
import 'package:ledgercalc/src/ui/screens/insights_screen.dart';
import 'package:ledgercalc/src/ui/screens/ledger_screen.dart';
import 'package:ledgercalc/src/ui/screens/settings_screen.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

const _phone = Size(430, 932);

Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async {
  final r = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return r as T;
}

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

  // MaterialIcons ships inside the Flutter SDK, not in this project's assets,
  // and the test binding does not load it. Without it every Icon paints as a
  // hollow box, which made earlier screenshots look like an icon bug in the
  // app. Load the real font so the images show what a phone shows.
  final iconFont = File(
    '${Platform.environment['FLUTTER_ROOT'] ?? '/home/ubuntu/flutter'}'
    '/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (iconFont.existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(iconFont.readAsBytesSync())));
    await loader.load();
  }
}

/// A month of believable entries, so the screenshots show real layout rather
/// than three rows and a lot of air.
Future<LedgerStore> _seeded(WidgetTester tester) async {
  return real(tester, () async {
    final dir = Directory.systemTemp.createTempSync('lc_golden_');
    final db = await Db.openAt('${dir.path}/g.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final s = LedgerStore(repo);
    await s.init();

    final now = DateTime.now();
    int day(int d) => DateTime(now.year, now.month, d, 12).millisecondsSinceEpoch;

    Future<void> add(EntryType t, int rupees, String cat, String note, int d) =>
        s.addEntry(type: t, amountCents: rupees * 100, categoryId: cat, note: note, occurredAt: day(d));

    await add(EntryType.income, 120000, 'salary', 'Salary', 1);
    await add(EntryType.income, 14500, 'business', 'Freelance invoice', 8);
    await add(EntryType.expense, 32000, 'home', 'Rent', 2);
    await add(EntryType.expense, 6840, 'food', 'Groceries', 3);
    await add(EntryType.expense, 1290, 'fun', 'Cinema with friends', 5);
    await add(EntryType.expense, 3620, 'shopping', 'Running shoes', 7);
    await add(EntryType.expense, 2650, 'bills', 'Electricity', 9);
    await add(EntryType.expense, 1850, 'food', 'Dinner out', 10);
    await add(EntryType.expense, 900, 'transport', 'Metro card', 10);

    await s.setBudget(categoryId: 'food', limitCents: 1200000);
    await s.setBudget(categoryId: 'fun', limitCents: 400000);
    await s.setBudget(categoryId: 'home', limitCents: 3500000);

    // Two tape rows, so the calculator shows a tape rather than the empty state.
    await repo.tapePush('2650+340', 299000);
    await repo.tapePush('196000/12', 1633333);
    await s.refresh();
    return s;
  });
}

Widget _frame(Widget child, {Brightness brightness = Brightness.dark}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
      home: Scaffold(body: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    await _loadFonts();
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('ledger, dark', (tester) async {
    phone(tester);
    final s = await _seeded(tester);
    await tester.pumpWidget(_frame(LedgerScreen(store: s, onOpenCalc: () {})));
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(LedgerScreen), matchesGoldenFile('goldens/ledger-dark.png'));
  });

  testWidgets('ledger, light', (tester) async {
    phone(tester);
    final s = await _seeded(tester);
    await tester.pumpWidget(
      _frame(LedgerScreen(store: s, onOpenCalc: () {}), brightness: Brightness.light),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(LedgerScreen), matchesGoldenFile('goldens/ledger-light.png'));
  });

  testWidgets('calculator with a tape', (tester) async {
    phone(tester);
    final s = await _seeded(tester);
    for (final k in ['2', '4', '9', '9', '×', '3']) {
      s.key(k);
    }
    await tester.pumpWidget(_frame(CalcScreen(store: s)));
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(CalcScreen), matchesGoldenFile('goldens/calc-dark.png'));
  });

  testWidgets('calculator error state is honest', (tester) async {
    phone(tester);
    final s = await _seeded(tester);
    for (final k in ['5', '+']) {
      s.key(k);
    }
    await tester.pumpWidget(_frame(CalcScreen(store: s)));
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(CalcScreen), matchesGoldenFile('goldens/calc-error.png'));
  });

  testWidgets('insights', (tester) async {
    phone(tester);
    final s = await _seeded(tester);
    await tester.pumpWidget(_frame(InsightsScreen(store: s)));
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(InsightsScreen), matchesGoldenFile('goldens/insights-dark.png'));
  });

  testWidgets('settings with sharing', (tester) async {
    phone(tester);
    final s = await _seeded(tester);
    await tester.pumpWidget(_frame(SettingsScreen(store: s, onThemeChanged: (_) {})));
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(SettingsScreen), matchesGoldenFile('goldens/settings-dark.png'));
  });

  testWidgets('entry sheet', (tester) async {
    phone(tester);
    final s = await _seeded(tester);
    await tester.pumpWidget(_frame(EntrySheet(store: s)));
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(EntrySheet), matchesGoldenFile('goldens/entry-sheet.png'));
  });
}
