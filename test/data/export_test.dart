// Proves the exports produce real content, land in a real folder through the
// real storage layer, and keep the naming and quoting contracts.
//
// The old tests only checked that a file appeared in the app's temp dir, which
// is exactly where a person cannot reach it — so they passed while the feature
// was broken on the phone. These check the folder the person is told about, the
// file name they will read, and the numbers in the file.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/export/csv_exporter.dart';
import 'package:ledgercalc/src/data/export/export_storage.dart';
import 'package:ledgercalc/src/data/export/pdf_exporter.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:ledgercalc/src/domain/money.dart';

Future<LedgerRepository> _repo() async {
  final dir = Directory.systemTemp.createTempSync('lc_export_');
  final db = await Db.openAt('${dir.path}/e.db');
  final repo = LedgerRepository(db);
  await repo.seedIfEmpty();
  return repo;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('CSV is a real file with a header and one row per entry, RFC 4180 quoted', () async {
    final repo = await _repo();
    final g = await repo.load();
    final gid = g.activeGroup!.id;
    await repo.addEntry(
      groupId: gid,
      type: EntryType.expense,
      amountCents: 123456,
      categoryId: 'food',
      note: 'Lunch, with a comma and "quotes"',
    );
    await repo.addEntry(
      groupId: gid,
      type: EntryType.income,
      amountCents: 900000,
      categoryId: 'salary',
      note: 'Salary',
    );

    final snap = await repo.load();
    final saved = await ExportStorage.save(
      bytes: CsvExporter.bytes(
        snap.entries,
        currencySymbol: '₹',
        categoryNames: {for (final c in ['food', 'salary']) c: c},
      ),
      fileName: CsvExporter.fileNameFor('Personal'),
      folder: kDefaultExportFolder,
      mime: 'text/csv',
    );
    final f = File(saved.path);
    expect(f.existsSync(), isTrue, reason: 'the export must write a file');
    expect(saved.location, startsWith('Download/'));
    expect(saved.location, contains(kDefaultExportFolder));

    final text = f.readAsStringSync();
    final lines = text.trim().split('\n');
    expect(lines.length, 3, reason: 'a header and two entries');
    // The comma and the quotes in the note must be escaped, not break columns.
    expect(text, contains('"Lunch, with a comma and ""quotes"""'));
    expect(text, contains('1234.56'));
    expect(text, contains('9000.00'));
  });

  test('an amount is written from cents, exactly, with no float drift', () {
    // 0.1 + 0.2 as cents is 30, and the CSV must say 0.30, never 0.30000000004.
    expect(formatCentsPlain(30), '0.30');
    expect(formatCentsPlain(1), '0.01');
    expect(formatCentsPlain(100000), '1000.00');
    expect(formatCentsPlain(123456789), '1234567.89');
    expect(formatCentsPlain(-4599), '-45.99');
    // The one the old app got wrong: 0.1 + 0.2 must not print as 0.30000000004.
    expect(formatCentsPlain(10 + 20), '0.30');
  });

  test('CSV name carries the ledger and the minute, and has no spaces', () {
    final name = CsvExporter.fileNameFor('Personal',
        at: DateTime(2026, 12, 12, 10, 15));
    expect(name, 'LedgerCalc-Personal-20261212-1015.csv');
    // A name with punctuation must not produce a broken file name.
    final messy = CsvExporter.fileNameFor('Mom & Dad / home',
        at: DateTime(2026, 1, 2, 3, 4));
    expect(messy, 'LedgerCalc-Mom-Dad-home-20260102-0304.csv');
    expect(messy, isNot(contains(' ')));
    expect(messy, isNot(contains('/')));
  });

  test('PDF is a real PDF, named for the ledger', () async {
    final repo = await _repo();
    final g = await repo.load();
    final gid = g.activeGroup!.id;
    await repo.addEntry(
      groupId: gid,
      type: EntryType.expense,
      amountCents: 250000,
      categoryId: 'home',
      note: 'Rent',
    );
    final snap = await repo.load();

    final bytes = await PdfExporter.bytes(
      groupName: snap.activeGroup?.name ?? 'Ledger',
      entries: snap.entries,
      categoryNames: const {'home': 'Home'},
      currencySymbol: '₹',
      incomeCents: snap.incomeCents,
      expenseCents: snap.expenseCents,
      fromMs: DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch,
      toMs: DateTime.now().millisecondsSinceEpoch,
    );
    expect(bytes.length, greaterThan(1000), reason: 'a real document, not an empty file');
    // Every PDF starts with the %PDF- magic number.
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');

    final saved = await ExportStorage.save(
      bytes: bytes,
      fileName: PdfExporter.fileNameFor('Personal', at: DateTime(2026, 12, 12)),
      folder: kDefaultExportFolder,
      mime: 'application/pdf',
    );
    expect(saved.location.endsWith('.pdf'), isTrue);
    expect(saved.location, contains(kDefaultExportFolder));
    expect(File(saved.path).existsSync(), isTrue);
  });

  test('the folder name cannot escape Download or be left empty', () {
    // A path fragment here would write outside Download, so it is refused.
    expect(ExportStorage.validateFolder('ledgercalc'), isNull);
    expect(ExportStorage.validateFolder('books 2026'), isNull);
    expect(ExportStorage.validateFolder(''), isNotNull);
    expect(ExportStorage.validateFolder('   '), isNotNull);
    expect(ExportStorage.validateFolder('../etc'), isNotNull);
    expect(ExportStorage.validateFolder('a/b'), isNotNull);
    expect(ExportStorage.validateFolder(r'a\b'), isNotNull);
    expect(ExportStorage.validateFolder('.hidden'), isNotNull);
    expect(ExportStorage.validateFolder('x' * 41), isNotNull);
  });
}
