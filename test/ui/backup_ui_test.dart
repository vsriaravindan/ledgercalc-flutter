// The two backup rows in Settings, driven the way a person drives them.
//
// These are the acceptance checks for the backup feature's UI half: the rows
// exist under "Your data", "Back up now" really writes a file and shows the
// sheet that says where, and "Restore a backup" reads that same file back,
// shows the confirm sheet with the right counts, and then writes to the store
// only when Merge or Replace is chosen. A test that only found the text "Back
// up now" would pass on a row wired to nothing, which is exactly what shipped
// before this file existed.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/backup.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/export/export_storage.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/ui/screens/settings_screen.dart';
import 'package:ledgercalc/src/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async {
  final result = await tester.runAsync(body);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  return result as T;
}

/// The export root is shared with every other run on this box, so a leftover
/// file from an earlier test would be the one this test reads back. Clearing the
/// backups first is what makes "the file I just wrote" unambiguous.
Future<void> _clearBackups(WidgetTester tester, LedgerStore store) async {
  await tester.runAsync(() async {
    final root = await ExportStorage.exportRoot();
    final dir = Directory('${root.path}/${store.exportFolder}');
    if (!dir.existsSync()) return;
    for (final f in dir.listSync().whereType<File>()) {
      if (f.path.toLowerCase().endsWith('.json')) f.deleteSync();
    }
  });
}

Future<LedgerStore> _freshStore(WidgetTester tester) async {
  return (await tester.runAsync(() async {
    final dir = Directory.systemTemp.createTempSync('lc_backup_ui_');
    final db = await Db.openAt('${dir.path}/b.db');
    final repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    final store = LedgerStore(repo);
    await store.init();
    return store;
  }))!;
}

Widget _app(LedgerStore store) => MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(
        body: SettingsScreen(store: store, onThemeChanged: (_) {}),
      ),
    );

/// Settings is a long scroll; the backup rows sit below the fold, so every test
/// reaches them the way a thumb does rather than by trusting the first frame.
///
/// Scrolling until the row merely exists in the tree is not enough: a sliver
/// builds the whole section, so the first frame already contains a row at
/// y=1154 on a 932px screen, and tapping it misses. This scrolls until the row
/// is inside the viewport, then taps it.
Future<void> _scrollToRows(WidgetTester tester, String label) async {
  final finder = find.text(label);
  for (var i = 0; i < 20; i++) {
    if (finder.evaluate().isNotEmpty) {
      final r = tester.getRect(finder);
      if (r.top > 40 && r.bottom < 880) return;
    }
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
  }
  expect(finder, findsOneWidget, reason: '$label must be reachable in Settings');
  final r = tester.getRect(finder);
  expect(r.top > 40 && r.bottom < 880, isTrue,
      reason: '$label is still off-screen at $r');
}

/// Taps [finder] and lets whatever it started run on the real event loop.
///
/// A bare `tap()` followed by a delay is not enough: the handler's future is
/// created inside the fake-async zone a widget test runs in, so its continuations
/// sit in the fake microtask queue while the real file write happens elsewhere.
/// Tapping inside `runAsync` puts the whole chain on the real loop, which is how
/// the person's own tap behaves on a phone.
Future<void> _tapAndWait(WidgetTester tester, Finder finder,
    [int ms = 700]) async {
  await tester.runAsync(() async {
    await tester.tap(finder);
    await Future<void>.delayed(Duration(milliseconds: ms));
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Pumps Settings and lets its initState database reads finish on the real event
/// loop, then settles. Without this the reads' lock timer is still pending when
/// the test ends, and every test in the file reports a pending-timer failure.
Future<void> _pumpSettings(WidgetTester tester, LedgerStore store) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(store));
  await tester.pump();
  await real(tester, () => Future<void>.delayed(const Duration(milliseconds: 150)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  testWidgets('both backup rows are in Settings under Your data', (tester) async {
    final store = await _freshStore(tester);
    await _pumpSettings(tester, store);

    await _scrollToRows(tester, 'Back up now');
    await _scrollToRows(tester, 'Restore a backup');
  });

  testWidgets('Back up now writes a real file and shows where it went',
      (tester) async {
    final store = await _freshStore(tester);
    final entries = store.snapshot.entries.length;
    await _clearBackups(tester, store);
    await _pumpSettings(tester, store);
    await _scrollToRows(tester, 'Back up now');

    await _tapAndWait(tester, find.text('Back up now'));

    // The sheet, not a toast: the person has to be able to read the location.
    expect(find.text('Backup saved'), findsOneWidget);
    expect(find.text('SAVED TO'), findsOneWidget);
    expect(find.text('Share now'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);

    // And the file is really on disk, at the path the sheet printed.
    final folder = store.exportFolder;
    final root = await tester.runAsync(ExportStorage.exportRoot);
    final dir = Directory('${root!.path}/$folder');
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();
    expect(files, isNotEmpty, reason: 'no backup file in ${dir.path}');
    final text = files.first.readAsStringSync();
    final doc = BackupDocument.parse(text);
    expect(doc.entryCount, entries);
    // The sheet's own line has to match the file's real counts, not a guess.
    expect(
      find.textContaining(
        '${doc.entryCount} ${doc.entryCount == 1 ? 'entry' : 'entries'} in '
        '${doc.groups.length} ${doc.groups.length == 1 ? 'ledger' : 'ledgers'}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Restore reads the backup, confirms, and only writes on Merge',
      (tester) async {
    final store = await _freshStore(tester);
    final before = store.snapshot.entries.length;

    // A backup made by an earlier app: two ledgers, three entries, one of them
    // in a ledger this phone has never seen.
    final at = DateTime.now().millisecondsSinceEpoch;
    final json = jsonEncode({
      'app': 'ledgercalc',
      'schema': 1,
      'exportedAt': at,
      'groups': [
        {'id': 'g-old', 'name': 'Old phone', 'colorHex': 0xFF3366FF, 'createdAt': at},
      ],
      'entries': [
        {
          'id': 'e-1',
          'groupId': 'g-old',
          'type': 'income',
          'amountCents': 250000,
          'note': 'salary',
          'occurredAt': at,
          'recurrence': 'none',
        },
        {
          'id': 'e-2',
          'groupId': 'g-old',
          'type': 'expense',
          'amountCents': 129900,
          'note': 'rent',
          'occurredAt': at,
          'recurrence': 'none',
        },
      ],
      'tape': [],
      'budgets': [],
      'settings': {'currency_symbol': '₹'},
    });

    await _clearBackups(tester, store);
    await tester.runAsync(() async {
      final root = await ExportStorage.exportRoot();
      final dir = Directory('${root.path}/${store.exportFolder}');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      File('${dir.path}/ledgercalc-backup-20260101-0900.json')
          .writeAsStringSync(json);
    });

    await _pumpSettings(tester, store);
    await _scrollToRows(tester, 'Restore a backup');

    await _tapAndWait(tester, find.text('Restore a backup'));

    // Desktop has no system picker, so the backups in the folder are offered.
    expect(find.text('Choose a backup'), findsOneWidget);
    expect(find.text('ledgercalc-backup-20260101-0900.json'), findsOneWidget);
    await _tapAndWait(tester, find.text('ledgercalc-backup-20260101-0900.json'));

    // The confirm sheet: counts from the file itself, Replace worded as the
    // destructive choice it is.
    expect(find.text('Restore backup'), findsOneWidget);
    expect(find.textContaining('1 ledger'), findsOneWidget);
    expect(find.textContaining('2 entries'), findsOneWidget);
    expect(find.text('Merge'), findsOneWidget);
    expect(find.text('Replace everything'), findsOneWidget);
    expect(find.textContaining('cannot be undone'), findsOneWidget);

    // Nothing has been written yet: cancelling must leave the ledger alone.
    expect(store.snapshot.entries.length, before);

    await _tapAndWait(tester, find.text('Merge'), 900);

    // Merged: the two rows arrived and the phone's own rows are still there.
    final notes = store.snapshot.entries.map((e) => e.note).toList();
    expect(notes, contains('salary'));
    expect(notes, contains('rent'));
    expect(store.snapshot.entries.length, before + 2);
  });

  testWidgets('a file that is not a backup is refused before anything changes',
      (tester) async {
    final store = await _freshStore(tester);
    final before = store.snapshot.entries.length;

    await _clearBackups(tester, store);
    await tester.runAsync(() async {
      final root = await ExportStorage.exportRoot();
      final dir = Directory('${root.path}/${store.exportFolder}');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      File('${dir.path}/ledgercalc-backup-junk.json').writeAsStringSync('{"hello":1}');
    });

    await _pumpSettings(tester, store);
    await _scrollToRows(tester, 'Restore a backup');
    await _tapAndWait(tester, find.text('Restore a backup'));
    await _tapAndWait(tester, find.text('ledgercalc-backup-junk.json'));

    // A sentence, not a confirm sheet and not a silent half-restore.
    expect(find.text('Restore backup'), findsNothing);
    expect(
      find.textContaining('not a LedgerCalc backup'),
      findsOneWidget,
      reason: 'a junk file must be named as junk',
    );
    expect(store.snapshot.entries.length, before);
  });
}
