// A fixture that looks like the old Kotlin app's Room database, built at test
// time so the repository has something real to read.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/legacy_import.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The same DDL Room generated, with the junk rows the old app wrote.
Future<void> _buildLegacyFile(String path) async {
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(version: 3),
  );
  await db.execute('CREATE TABLE global_history(id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'expression TEXT NOT NULL, result REAL NOT NULL, note TEXT NOT NULL DEFAULT "", '
      'timestamp INTEGER NOT NULL)');
  await db.execute('CREATE TABLE ledger_group(id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'name TEXT NOT NULL, color INTEGER NOT NULL, timestamp INTEGER NOT NULL)');
  await db.execute('CREATE TABLE transaction_entry(id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'groupId INTEGER NOT NULL, amount REAL NOT NULL, label TEXT NOT NULL DEFAULT "", '
      'expression TEXT NOT NULL DEFAULT "", timestamp INTEGER NOT NULL)');

  await db.insert('ledger_group', {
    'name': 'Personal',
    'color': 4278236370,
    'timestamp': 1700000000000,
  });
  await db.insert('ledger_group', {
    'name': 'Trip',
    'color': 0xFF00AA88,
    'timestamp': 1700000001000,
  });

  final personal = 1;
  final trip = 2;
  await db.insert('transaction_entry', {
    'groupId': personal,
    'amount': 500.0, // income
    'label': 'salary',
    'expression': '500',
    'timestamp': 1700000010000,
  });
  await db.insert('transaction_entry', {
    'groupId': personal,
    'amount': -200.0, // expense
    'label': 'petrol',
    'expression': '200',
    'timestamp': 1700000020000,
  });
  await db.insert('transaction_entry', {
    'groupId': trip,
    'amount': 0.0, // half-typed: skipped
    'label': '',
    'expression': '',
    'timestamp': 1700000030000,
  });

  // The two autosave bugs, plus one real history row.
  await db.insert('global_history', {
    'expression': '12+',
    'result': 0.0,
    'note': 'Not saved',
    'timestamp': 1700000040000,
  });
  await db.insert('global_history', {
    'expression': '9*9',
    'result': 81.0,
    'note': 'Not completed',
    'timestamp': 1700000050000,
  });
  await db.insert('global_history', {
    'expression': '120+30',
    'result': 150.0,
    'note': '',
    'timestamp': 1700000060000,
  });

  await db.close();
}

void main() {
  late Database db;
  late LedgerRepository repo;
  late Directory tmp;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await Db.openAt(inMemoryDatabasePath);
    repo = LedgerRepository(db);
    tmp = await Directory.systemTemp.createTemp('legacy_fixture');
  });

  tearDown(() async {
    await db.close();
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  test('imports groups and typed entries, counting junk', () async {
    final path = p.join(tmp.path, 'calculator-db');
    await _buildLegacyFile(path);

    final report = await LegacyImport.runIfNeeded(repo: repo, pathOverride: path);
    expect(report.ran, isTrue);
    expect(report.entries, 2, reason: 'the zero row is skipped');
    expect(report.skippedJunk, 3, reason: 'Not saved + Not completed + the zero row');
    expect(report.groups, 1, reason: 'Trip is new; Personal already exists');

    // The fixture's rows are dated November 2023, so that is the month to read.
    const imported = 202311;
    final snap = await repo.load(monthKey: imported);
    final personal = snap.groups.firstWhere((g) => g.name == 'Personal');
    final personalEntries =
        (await repo.load(groupId: personal.id, monthKey: imported)).entries;
    expect(personalEntries, hasLength(2));

    final income = personalEntries.firstWhere((e) => e.type == EntryType.income);
    final expense = personalEntries.firstWhere((e) => e.type == EntryType.expense);
    expect(income.amountCents, 50000);
    expect(expense.amountCents, 20000);
    expect(expense.note, 'petrol');

    final trip = snap.groups.firstWhere((g) => g.name == 'Trip');
    expect((await repo.load(groupId: trip.id, monthKey: imported)).entries, isEmpty);
  });

  test('the imported balance is income minus expense', () async {
    final path = p.join(tmp.path, 'calculator-db');
    await _buildLegacyFile(path);
    await LegacyImport.runIfNeeded(repo: repo, pathOverride: path);

    final snap = await repo.load(monthKey: 202311);
    final personal = snap.groups.firstWhere((g) => g.name == 'Personal');
    final s = await repo.load(groupId: personal.id, monthKey: 202311);
    expect(s.balanceCents, 30000);
  });

  test('the calculator history survives, junk filtered out', () async {
    final path = p.join(tmp.path, 'calculator-db');
    await _buildLegacyFile(path);
    await LegacyImport.runIfNeeded(repo: repo, pathOverride: path);

    final tape = (await repo.load()).tape;
    expect(tape, hasLength(1));
    expect(tape.single.expression, '120+30');
    expect(tape.single.resultCents, 15000);
  });

  test('runs once: a second call reports nothing', () async {
    final path = p.join(tmp.path, 'calculator-db');
    await _buildLegacyFile(path);
    await LegacyImport.runIfNeeded(repo: repo, pathOverride: path);
    final again = await LegacyImport.runIfNeeded(repo: repo, pathOverride: path);
    expect(again.ran, isFalse);
    expect((await repo.load()).groups.length, 2, reason: 'no second Trip');
  });

  test('a missing legacy database is not an error', () async {
    final report = await LegacyImport.runIfNeeded(
      repo: repo,
      pathOverride: p.join(tmp.path, 'does-not-exist'),
    );
    expect(report.ran, isFalse);
    expect(report.entries, 0);
  });

  test('a corrupt legacy file does not crash the app', () async {
    final path = p.join(tmp.path, 'calculator-db');
    File(path).writeAsStringSync('this is not a database');
    final report = await LegacyImport.runIfNeeded(repo: repo, pathOverride: path);
    expect(report.ran, isFalse);
    expect(report.note, isNotNull);
  });
}
