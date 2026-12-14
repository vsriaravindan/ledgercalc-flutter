// The backup file on a real disk: written, found again, read back and restored.
//
// The in-memory tests prove the document is right. These prove the part the
// person actually touches — a file that exists at the reported path, opens, and
// restores into a second, empty database.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/backup.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/export/backup_io.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tmp;
  late Database db;
  late LedgerRepository repo;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('lc_backup_io_');
    db = await databaseFactory.openDatabase(
      '${tmp.path}/a.db',
      options: OpenDatabaseOptions(
        version: Db.schemaVersion,
        onCreate: (d, _) async {
          final b = d.batch();
          b.execute('''CREATE TABLE ledger_group(
            id TEXT PRIMARY KEY, name TEXT NOT NULL, color_hex INTEGER NOT NULL,
            created_at INTEGER NOT NULL, share_code TEXT,
            sort_order INTEGER NOT NULL DEFAULT 0)''');
          b.execute('''CREATE TABLE ledger_entry(
            id TEXT PRIMARY KEY, group_id TEXT NOT NULL, type TEXT NOT NULL,
            amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
            category_id TEXT, note TEXT NOT NULL DEFAULT '',
            expression TEXT NOT NULL DEFAULT '', occurred_at INTEGER NOT NULL,
            recurrence TEXT NOT NULL DEFAULT 'none', deleted_at INTEGER,
            sync_key TEXT, CHECK (type IN ('income','expense')))''');
          b.execute('''CREATE TABLE budget(
            id TEXT PRIMARY KEY, category_id TEXT, limit_cents INTEGER NOT NULL,
            month_key INTEGER NOT NULL, created_at INTEGER NOT NULL)''');
          b.execute('''CREATE TABLE calc_tape(
            id TEXT PRIMARY KEY, expression TEXT NOT NULL,
            result_cents INTEGER NOT NULL, at INTEGER NOT NULL)''');
          b.execute('CREATE TABLE setting(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
          await b.commit(noResult: true);
        },
      ),
    );
    repo = LedgerRepository(db);
    await repo.seedIfEmpty();
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('a backup is a real file at the reported path, and it opens', () async {
    final g = (await repo.load()).groups.first;
    await repo.addEntry(
      groupId: g.id,
      type: EntryType.expense,
      amountCents: 16000,
      categoryId: 'transport',
      note: 'petrol',
      occurredAt: DateTime.now().millisecondsSinceEpoch,
    );

    final doc = await repo.createBackup();
    final saved = await BackupIo.save(doc, folder: 'ledgercalc_backup_test');

    expect(saved.fileName, endsWith('.json'));
    expect(saved.fileName, startsWith('ledgercalc-backup-'));
    expect(saved.entryCount, 1);
    expect(saved.bytes, greaterThan(100));
    expect(saved.location, startsWith('Download/'));

    final file = File(saved.saved.path);
    expect(await file.exists(), isTrue, reason: 'the reported path must exist');
    final text = await file.readAsString();
    expect(text, contains('"app": "ledgercalc"'));
    expect(text, contains('"amountCents": 16000'));
  });

  test('the file reads back into an empty app with the same money', () async {
    final g = (await repo.load()).groups.first;
    await repo.addEntry(
      groupId: g.id,
      type: EntryType.income,
      amountCents: 50000,
      note: 'salary',
      occurredAt: DateTime.now().millisecondsSinceEpoch,
    );
    await repo.setSetting('display_name', 'Sri');

    final saved = await BackupIo.save(await repo.createBackup(), folder: 'lc_rt');
    final picked = await BackupIo.readFile(saved.saved.path);
    expect(picked.name, saved.fileName);

    // A second, empty database — a new phone.
    final db2 = await databaseFactory.openDatabase(
      '${tmp.path}/b.db',
      options: OpenDatabaseOptions(
        version: Db.schemaVersion,
        onCreate: (d, _) async {
          final b = d.batch();
          b.execute('''CREATE TABLE ledger_group(
            id TEXT PRIMARY KEY, name TEXT NOT NULL, color_hex INTEGER NOT NULL,
            created_at INTEGER NOT NULL, share_code TEXT,
            sort_order INTEGER NOT NULL DEFAULT 0)''');
          b.execute('''CREATE TABLE ledger_entry(
            id TEXT PRIMARY KEY, group_id TEXT NOT NULL, type TEXT NOT NULL,
            amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
            category_id TEXT, note TEXT NOT NULL DEFAULT '',
            expression TEXT NOT NULL DEFAULT '', occurred_at INTEGER NOT NULL,
            recurrence TEXT NOT NULL DEFAULT 'none', deleted_at INTEGER,
            sync_key TEXT, CHECK (type IN ('income','expense')))''');
          b.execute('''CREATE TABLE budget(
            id TEXT PRIMARY KEY, category_id TEXT, limit_cents INTEGER NOT NULL,
            month_key INTEGER NOT NULL, created_at INTEGER NOT NULL)''');
          b.execute('''CREATE TABLE calc_tape(
            id TEXT PRIMARY KEY, expression TEXT NOT NULL,
            result_cents INTEGER NOT NULL, at INTEGER NOT NULL)''');
          b.execute('CREATE TABLE setting(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
          await b.commit(noResult: true);
        },
      ),
    );
    final repo2 = LedgerRepository(db2);
    await repo2.seedIfEmpty();
    final outcome = await repo2.restoreBackup(BackupDocument.parse(picked.text), replace: true);
    expect(outcome.entries, 1);

    final now = DateTime.now();
    final snap = await repo2.load(monthKey: now.year * 100 + now.month);
    expect(snap.incomeCents, 50000);
    expect(snap.entries.single.note, 'salary');
    expect(await repo2.setting('display_name', ''), 'Sri',
        reason: 'the restored name is the one the backup carried');
    await repo2.dispose();
    await db2.close();
  });

  test('an older backup in the folder is listed, newest first', () async {
    // A folder of its own: this test reads whatever is on disk, so a file left
    // behind by an earlier run made it fail with a name from yesterday.
    final folder = 'lc_list_${DateTime.now().microsecondsSinceEpoch}';
    final saved = await BackupIo.save(await repo.createBackup(), folder: folder);
    final dir = File(saved.saved.path).parent;
    // A second, older-looking file beside it.
    final older = File('${dir.path}/ledgercalc-backup-20200101-0000.json');
    await older.writeAsString(await File(saved.saved.path).readAsString());

    final found = await BackupIo.listIn(folder);
    expect(found.length, greaterThanOrEqualTo(2));
    expect(found.first.name, saved.fileName, reason: 'newest name first');
    expect(found.last.name, 'ledgercalc-backup-20200101-0000.json');
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  test('a file that is not a backup is refused, not half-read', () async {
    final saved = await BackupIo.save(await repo.createBackup(), folder: 'lc_bad');
    final impostor = File('${File(saved.saved.path).parent.path}/notes.json');
    await impostor.writeAsString('{"hello":"world"}');
    final picked = await BackupIo.readFile(impostor.path);
    expect(() => BackupDocument.parse(picked.text), throwsA(isA<BackupException>()));
  });

  test('a missing file says where it looked', () async {
    expect(
      () => BackupIo.readFile('${tmp.path}/nothing-here.json'),
      throwsA(isA<BackupException>()
          .having((e) => e.message, 'message', contains('nothing-here.json'))),
    );
  });

  test('the file name sorts by date and has no spaces', () async {
    final name = BackupIo.fileNameFor(DateTime(2026, 12, 12, 7, 30));
    expect(name, 'ledgercalc-backup-20261212-0730.json');
    expect(name, isNot(contains(' ')));
  });
}
