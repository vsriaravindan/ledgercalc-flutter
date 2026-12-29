// Layout regressions found on the real 360×760 emulator pass:
//  - Add/Edit entry footer sat under the system nav bar.
//  - Ledger picker "New ledger" sat under the system nav bar.
//  - Calc commit row needed scrolling and truncated "Add as expense".
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/app_shell.dart';
import 'package:ledgercalc/src/ui/components/buttons.dart';
import 'package:ledgercalc/src/ui/screens/entry_sheet.dart';
import 'package:ledgercalc/src/ui/screens/ledger_screen.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

Future<T> _real<T>(WidgetTester tester, Future<T> Function() body) async {
  final r = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return r as T;
}

Future<LedgerStore> _store(WidgetTester tester) async {
  return _real(tester, () async {
    final dir = Directory.systemTemp.createTempSync('lc_layout_');
    final db = await Db.openAt('${dir.path}/l.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final s = LedgerStore(repo);
    await s.init();
    await s.addEntry(
      type: EntryType.expense,
      amountCents: 25000,
      categoryId: 'transport',
      note: 'Metro card',
    );
    return s;
  });
}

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

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 760);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

const _navBar = 48.0;

Widget _withNavBar(Widget home) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          padding: const EdgeInsets.only(bottom: _navBar),
          viewPadding: const EdgeInsets.only(bottom: _navBar),
        ),
        child: child!,
      ),
      home: home,
    );

Rect _buttonRect(WidgetTester tester, String label) => tester.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(Btn3)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(_loadFonts);

  testWidgets('entry sheet footer clears the system navigation bar',
      (tester) async {
    _phone(tester);
    final store = await _store(tester);
    await tester.pumpWidget(
      _withNavBar(const Scaffold(body: SizedBox.shrink())),
    );
    // Rebuild with the sheet so the media query is the one the sheet sees.
    await tester.pumpWidget(
      _withNavBar(Scaffold(body: EntrySheet(store: store))),
    );
    await tester.pump();

    final bottom = _buttonRect(tester, 'Add expense').bottom;
    expect(bottom, lessThanOrEqualTo(760 - _navBar),
        reason: 'the Add expense button must sit above the nav bar');
  });

  testWidgets('ledger picker New ledger clears the system navigation bar',
      (tester) async {
    _phone(tester);
    final store = await _store(tester);
    await tester.pumpWidget(
      _withNavBar(Scaffold(body: LedgerScreen(store: store, onOpenCalc: () {}))),
    );
    await tester.pump();

    await tester.tap(find.text('Personal').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('New ledger'), findsOneWidget);

    final bottom = _buttonRect(tester, 'New ledger').bottom;
    expect(bottom, lessThanOrEqualTo(760 - _navBar),
        reason: 'New ledger must not be cut off by the nav bar');
  });

  testWidgets('ledger picker keeps New ledger pinned with many ledgers',
      (tester) async {
    _phone(tester);
    final store = await _store(tester);
    await _real(tester, () async {
      for (final name in [
        'visa', 'siva', 'dinesh', 'IDFC CC', 'Amazon pay',
        'HDFC', 'Ravi', 'Office', 'Home', 'Gifts', 'Travel', 'Last ledger',
      ]) {
        await store.createGroup(name);
      }
      await store.selectGroup(store.snapshot.groups.first.id);
    });
    await tester.pumpWidget(
      _withNavBar(Scaffold(body: LedgerScreen(store: store, onOpenCalc: () {}))),
    );
    await tester.pump();

    await tester.tap(find.text('Personal').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final newLedger = _buttonRect(tester, 'New ledger');
    expect(newLedger.bottom, lessThanOrEqualTo(760 - _navBar),
        reason: 'the New ledger box must stay on screen above the nav bar');
    expect(newLedger.height, greaterThanOrEqualTo(46),
        reason: 'the whole button, not just its top edge, must be visible');

    // The list scrolls inside the sheet so the last ledger stays reachable.
    final lastBefore = tester.getRect(find.text('Last ledger').last).top;
    await tester.drag(find.text('dinesh').last, const Offset(0, -300));
    await tester.pump();
    final lastAfter = tester.getRect(find.text('Last ledger').last).top;
    expect(lastAfter, lessThan(lastBefore));
    // New ledger stayed pinned while the list scrolled.
    expect(_buttonRect(tester, 'New ledger').bottom,
        lessThanOrEqualTo(760 - _navBar));
  });

  testWidgets('add entry pill floats above the dock, not in the header',
      (tester) async {
    _phone(tester);
    final store = await _store(tester);
    await tester.pumpWidget(
      _withNavBar(AppShell(store: store, onThemeChanged: (_) {})),
    );
    await tester.pump();
    await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 120)));

    // Exactly one add action, and it lives at the bottom.
    final add = find.text('Add entry');
    expect(add, findsOneWidget);
    final pill = tester.getRect(
      find.ancestor(of: add, matching: find.byType(AnimatedScale)),
    );
    final dock = tester.getRect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Ledger',
      ),
    );

    expect(pill.top, greaterThan(760 * 0.70),
        reason: 'the add pill belongs near the bottom of the screen');
    expect(pill.bottom, lessThanOrEqualTo(dock.top - 8),
        reason: 'the pill must clear the dock, got ${pill.bottom} vs dock ${dock.top}');
    expect((pill.center.dx - 180).abs(), lessThan(1),
        reason: 'the pill is centred on the phone');
    expect(pill.left, greaterThanOrEqualTo(16));
    expect(pill.right, lessThanOrEqualTo(360 - 16));
    expect(pill.height, greaterThanOrEqualTo(48),
        reason: 'a thumb-sized target, not a small chip');

    // And it actually opens the entry sheet.
    await tester.tap(add);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Add expense'), findsOneWidget);
  });

  testWidgets('calc commit row is on screen above the dock at 360x760',
      (tester) async {
    _phone(tester);
    final store = await _store(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: AppShell(store: store, onThemeChanged: (_) {}),
      ),
    );
    await tester.pump();
    await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 120)));

    await tester.tap(find.byIcon(Icons.calculate_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final commit = _buttonRect(tester, 'Add as expense');
    // Test view has no system insets; the dock is 62 tall plus its 12 bottom
    // margin, so its top is 760 - 12 - 62.
    const dockTop = 760.0 - 12 - 62;
    expect(commit.bottom, lessThanOrEqualTo(dockTop),
        reason: 'commit buttons must be visible above the dock without scrolling');
    expect(find.text('Add as expense'), findsOneWidget);
  });
}
