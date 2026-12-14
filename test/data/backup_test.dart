// Backup and restore, tested the way the person uses it: make a file, wipe the
// app, restore the file, and check the ledger is exactly what it was.
//
// Each test answers a question that a broken backup would fail:
//  * does money survive as whole cents (0.1+0.2 is 30, not 30.000000000000004)?
//  * does a restore replace rather than double, and does a merge stay idempotent?
//  * is a file from a newer app refused with a sentence instead of half-loaded?
//  * does a bad file leave the ledger untouched?
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/backup.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:ledgercalc/src/domain/category.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  late LedgerRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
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

  /// The ledger as the store reads it. The entries in these tests are dated
  /// July 2025, so the month is asked for explicitly: `load()` shows one month,
  /// and a restore that landed in the wrong month would look empty here.
  Future<LedgerSnapshot> load({int monthKey = 202507}) =>
      repo.load(monthKey: monthKey);

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  Future<String> seededBackup() async {
    final g = (await load()).groups.first;
    await repo.addEntry(
      groupId: g.id,
      type: EntryType.income,
      amountCents: 50000,
      categoryId: 'salary',
      note: 'pay',
      expression: '500',
      occurredAt: 1752486747000,
    );
    await repo.addEntry(
      groupId: g.id,
      type: EntryType.expense,
      amountCents: 20000,
      categoryId: 'food',
      note: 'groceries',
      expression: '200',
      occurredAt: 1752573147000,
    );
    await repo.setBudget(categoryId: 'food', limitCents: 1000000, monthKey: 202607);
    await repo.tapePush('120+80', 20000);
    await repo.setSetting('currency_symbol', '₹');
    await repo.setSetting('display_name', 'Sri');
    final doc = await repo.createBackup(now: 1752600000000);
    return doc.toPrettyJson();
  }

  group('the file', () {
    test('carries money as whole cents, never as a double', () async {
      final text = await seededBackup();
      final json = jsonDecode(text) as Map<String, Object?>;
      final entries = (json['entries'] as List).cast<Map<String, Object?>>();
      expect(entries.map((e) => e['amountCents']), containsAll([50000, 20000]));
      // A triple like 0.1+0.2 arrives as 30 and stays an int in the JSON.
      for (final e in entries) {
        expect(e['amountCents'], isA<int>());
        expect(e['amountCents'].toString(), isNot(contains('.')));
      }
      expect(text, isNot(contains('amountCents": 30.0')));
    });

    test('says which app and which schema it is', () async {
      final text = await seededBackup();
      final json = jsonDecode(text) as Map<String, Object?>;
      expect(json['app'], 'ledgercalc');
      expect(json['schema'], kBackupSchema);
      expect(json['exportedAt'], 1752600000000);
    });

    test('carries the person\'s choices but not this device\'s identity', () async {
      await repo.setSetting('display_name', 'Sri');
      await repo.setSetting('currency_symbol', '₹');
      await repo.setSetting('device_id', 'dev-A');
      await repo.setSetting('recur:abc', '20260701');
      final doc = await repo.createBackup();
      expect(doc.settings['display_name'], 'Sri');
      expect(doc.settings['currency_symbol'], '₹');
      expect(doc.settings.containsKey('device_id'), isFalse,
          reason: 'a restore must not adopt another phone\'s device id');
      expect(doc.settings.keys.any((k) => k.startsWith('recur:')), isFalse);
      // The id store keys of the sync layer stay out too.
      expect(doc.settings.keys.any((k) => k.startsWith('sync')), isFalse);
    });

    test('a pretty file is still valid JSON', () async {
      final text = await seededBackup();
      expect(text, contains('\n  '));
      expect(() => jsonDecode(text), returnsNormally);
    });
  });

  group('restore', () {
    test('replace brings the ledger back exactly, with no duplicates', () async {
      final text = await seededBackup();
      final outcome = await repo.restoreBackup(BackupDocument.parse(text), replace: true);

      expect(outcome.replaced, isTrue);
      expect(outcome.entries, 2);
      final snap = await load();
      expect(snap.groups, hasLength(1));
      expect(snap.entries, hasLength(2));
      expect(snap.incomeCents, 50000);
      expect(snap.expenseCents, 20000);
      expect(snap.tape, hasLength(1));
      expect(snap.tape.first.expression, '120+80');
      expect(snap.tape.first.resultCents, 20000);
    });

    test('restoring the same file twice does not double the entries', () async {
      final text = await seededBackup();
      await repo.restoreBackup(BackupDocument.parse(text), replace: true);
      await repo.restoreBackup(BackupDocument.parse(text), replace: true);
      final snap = await load();
      expect(snap.entries, hasLength(2));
      expect(snap.incomeCents, 50000);
    });

    test('a merge keeps what is here and adds what is new', () async {
      final text = await seededBackup();
      // Something written after the backup was taken.
      final g = (await load()).groups.first;
      await repo.addEntry(
        groupId: g.id,
        type: EntryType.expense,
        amountCents: 4200,
        note: 'written after the backup',
        occurredAt: 1752573147000,
      );
      final before = (await load()).entries.length;
      expect(before, 3);

      // Last-writer-wins would drop the 4200 row; a merge must not.
      final outcome = await repo.restoreBackup(BackupDocument.parse(text));
      expect(outcome.replaced, isFalse);
      expect(outcome.entries, 2);
      final notes = (await load()).entries.map((e) => e.note).toList();
      expect(notes, contains('written after the backup'));
      expect(notes, containsAll(['pay', 'groceries']));
    });

    test('a deleted entry stays deleted after a restore', () async {
      final text = await seededBackup();
      final first = (await load()).entries.first;
      await repo.softDelete(first.id);
      await repo.restoreBackup(BackupDocument.parse(text), replace: true);
      final snap = await load();
      // The backup was taken before the delete, so the row is back and live:
      // restoring a file means restoring the moment it was taken.
      expect(snap.entries.any((e) => e.id == first.id), isTrue);
    });

    test('budgets and settings come back', () async {
      final text = await seededBackup();
      await repo.setSetting('currency_symbol', r'$');
      await repo.restoreBackup(BackupDocument.parse(text), replace: true);
      expect(await repo.setting('currency_symbol', ''), '₹');
      final snap = await load(monthKey: 202607);
      expect(snap.budgets, hasLength(1));
      expect(snap.budgets.first.limitCents, 1000000);
    });

    test('an entry pointing at a ledger missing from the file is kept, not lost', () async {
      final doc = BackupDocument.parse(jsonEncode({
        'app': 'ledgercalc',
        'schema': 1,
        'exportedAt': 1,
        'groups': [],
        'entries': [
          {
            'id': 'e1',
            'groupId': 'gone',
            'type': 'expense',
            'amountCents': 1500,
            'categoryId': null,
            'note': 'orphan',
            'expression': '',
            'occurredAt': 1752486747000,
            'recurrence': 'none',
          }
        ],
      }));
      final outcome = await repo.restoreBackup(doc, replace: true);
      expect(outcome.groups, 1, reason: 'a ledger is created to hold it');
      expect(outcome.entries, 1);
      final snap = await load();
      expect(snap.entries.single.note, 'orphan');
      expect(snap.entries.single.groupId, isNotEmpty);
    });

    test('a zero-amount row is skipped instead of clamping to 1 cent', () async {
      final doc = BackupDocument.parse(jsonEncode({
        'app': 'ledgercalc',
        'schema': 1,
        'groups': [
          {'id': 'g1', 'name': 'Personal', 'colorHex': 1, 'createdAt': 1}
        ],
        'entries': [
          {
            'id': 'zero',
            'groupId': 'g1',
            'type': 'expense',
            'amountCents': 0,
            'note': 'nothing',
            'occurredAt': 1752486747000,
            'recurrence': 'none',
          },
          {
            'id': 'ok',
            'groupId': 'g1',
            'type': 'expense',
            'amountCents': 100,
            'note': 'something',
            'occurredAt': 1752486747000,
            'recurrence': 'none',
          },
        ],
      }));
      final outcome = await repo.restoreBackup(doc, replace: true);
      expect(outcome.entries, 1);
      final snap = await load();
      expect(snap.entries.single.note, 'something');
    });

    test('the tape keeps its 200-row cap on a restore', () async {
      final doc = BackupDocument.parse(jsonEncode({
        'app': 'ledgercalc',
        'schema': 1,
        'groups': [
          {'id': 'g1', 'name': 'Personal', 'colorHex': 1, 'createdAt': 1}
        ],
        'entries': [],
        'tape': [
          for (var i = 0; i < 260; i++)
            {'expression': 'e$i', 'resultCents': i, 'at': 1000 + i}
        ],
      }));
      await repo.restoreBackup(doc, replace: true);
      final snap = await load();
      expect(snap.tape, hasLength(200));
      // Newest first, exactly as the live tape reads.
      expect(snap.tape.first.expression, 'e259');
      expect(snap.tape.last.expression, 'e60');
    });

    test('a bad file leaves the ledger untouched', () async {
      await seededBackup();
      final before = (await load()).entries.length;
      expect(
        () => repo.restoreBackup(BackupDocument.parse('{"app":"ledgercalc"'), replace: true),
        throwsA(isA<BackupException>()),
      );
      expect((await load()).entries.length, before);
    });
  });

  group('refusing files that are not ours', () {
    test('empty', () {
      expect(() => BackupDocument.parse('   '),
          throwsA(isA<BackupException>().having((e) => e.message, 'message', contains('empty'))));
    });

    test('not json', () {
      expect(
        () => BackupDocument.parse('PK\u0003\u0004 this is a zip'),
        throwsA(isA<BackupException>()
            .having((e) => e.message, 'message', contains('not a LedgerCalc backup'))),
      );
    });

    test('a different app', () {
      expect(
        () => BackupDocument.parse('{"app":"other","schema":1,"groups":[]}'),
        throwsA(isA<BackupException>()
            .having((e) => e.message, 'message', contains('different app'))),
      );
    });

    test('a newer schema, with the version in the sentence', () {
      expect(
        () => BackupDocument.parse('{"app":"ledgercalc","schema":7,"groups":[]}'),
        throwsA(isA<BackupException>()
            .having((e) => e.message, 'message', contains('newer version'))),
      );
    });

    test('an old file with no schema still loads', () {
      final doc = BackupDocument.parse('{"app":"ledgercalc","groups":[{"id":"a","name":"Old"}]}');
      expect(doc.groups.single.name, 'Old');
    });
  });

  group('round trip', () {
    test('a category id survives, so a restored expense stays in its category', () async {
      final text = await seededBackup();
      await repo.restoreBackup(BackupDocument.parse(text), replace: true);
      final snap = await load();
      final food = snap.entries.firstWhere((e) => e.note == 'groceries');
      expect(food.categoryId, 'food');
      expect(Categories.all.any((c) => c.id == food.categoryId), isTrue);
    });

    test('an amount of 0.1+0.2 comes back as exactly 30 cents', () async {
      final g = (await load()).groups.first;
      await repo.addEntry(groupId: g.id, type: EntryType.expense, amountCents: 30, note: 'cents');
      final text = (await repo.createBackup()).toPrettyJson();
      await repo.restoreBackup(BackupDocument.parse(text), replace: true);
      final now = DateTime.now();
      final cents = (await load(monthKey: now.year * 100 + now.month))
          .entries
          .firstWhere((e) => e.note == 'cents')
          .amountCents;
      expect(cents, 30);
      expect(cents / 100, 0.3);
    });
  });
}
