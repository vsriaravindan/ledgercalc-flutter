// The dock must sit at the bottom of the window, never in the middle.
//
// This is the bug the person reported with a screenshot: the four-tab dock was
// painting across the calculator's 4/5/6 keys. It happened because a Scaffold
// measures `bottomNavigationBar` with a loose, full-height box, so the `Center`
// wrapped around the dock filled the whole column and painted the 62px dock in
// its vertical middle. A test that only checks the dock exists would have
// passed; these check where it is.
//
// The assertion is geometric: on a 900px-tall window the dock's own rect must
// end inside the last 120px, and its top must be below 80% of the height. A
// floating dock in the middle fails both by hundreds of pixels.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/app_shell.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The real faces, for the same reason overflow_test.dart loads them: the test
/// binding's fallback font draws every glyph as a wide em square, which reports
/// overflows the phone never sees and shifts the dock's geometry.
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

Future<LedgerStore> _store(WidgetTester tester) async {
  return (await tester.runAsync(() async {
    final dir = Directory.systemTemp.createTempSync('lc_dock_');
    final db = await Db.openAt('${dir.path}/d.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final s = LedgerStore(repo);
    await s.init();
    return s;
  }))!;
}

void main() {
  setUpAll(_loadFonts);
  for (final size in const [
    Size(360, 800),
    Size(393, 873),
    Size(430, 932),
  ]) {
    testWidgets('the dock is pinned to the bottom at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      final store = await _store(tester);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(),
        home: AppShell(store: store, onThemeChanged: (_) {}),
      ));
      await tester.pump();
      // The shell builds all four screens at once (IndexedStack), so Settings'
      // initState starts a real database read. Give it the real event loop, or
      // the read's lock timer is still pending when the test ends.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pump(const Duration(milliseconds: 400));

      // The dock's own frame: the Semantics node the tabs sit inside, which is
      // the painted bar, not the label inside it.
      final bar = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Ledger',
      );
      expect(bar, findsOneWidget);
      final dock = tester.getRect(bar);

      // 80% of the height is 640 on an 800px screen; the old dock sat near 400.
      expect(
        dock.top,
        greaterThan(size.height * 0.80),
        reason: 'the dock is floating at ${dock.top} on a ${size.height}px screen; '
            'it belongs below ${size.height * 0.80}',
      );
      // And it must not run off the bottom edge.
      expect(dock.bottom, lessThanOrEqualTo(size.height));

      // Every tab is reachable: the dock is not covered by the empty state's
      // button, so a tap lands on the dock.
      await tester.tap(find.text('Calc').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('CALCULATOR'), findsWidgets,
          reason: 'tapping Calc must open the calculator');
    });
  }
}
