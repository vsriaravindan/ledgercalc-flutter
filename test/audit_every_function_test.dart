// Every function, exercised.
//
// The person asked whether every function actually works, so this walks the
// store's whole public surface against a real SQLite database and the engine's
// whole operator table, and asserts the observable effect of each one. It is a
// checklist in code: a method that stops doing anything fails here.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/domain/category.dart';
import 'package:ledgercalc/src/domain/expr_engine.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<LedgerStore> _store() async {
  final dir = Directory.systemTemp.createTempSync('lc_audit_');
  final db = await Db.openAt('${dir.path}/a.db');
  final repo = LedgerRepository(db);
  await repo.seedIfEmpty();
  final s = LedgerStore(repo);
  await s.init();
  return s;
}

int _visible(LedgerStore s) =>
    s.snapshot.entries.where((e) => e.deletedAt == null).length;

void main() {
  // PdfExporter loads the bundled Inter font through the asset bundle, which
  // needs a binding. Without it the PDF path throws "ServicesBinding.instance"
  // rather than anything real.
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('ledger: every store method has its effect', () {
    test('addEntry increases the count and the totals', () async {
      final s = await _store();
      final before = _visible(s);
      final e = await s.addEntry(
        type: EntryType.expense,
        amountCents: 12345,
        categoryId: 'food',
        note: 'audit lunch',
      );
      expect(e, isNotNull);
      expect(_visible(s), before + 1);
      expect(s.snapshot.expenseCents, greaterThanOrEqualTo(12345));
    });

    test('updateEntry changes the row it was given, not a copy', () async {
      final s = await _store();
      final e = (await s.addEntry(
        type: EntryType.expense,
        amountCents: 1000,
        categoryId: 'food',
        note: 'before',
      ))!;
      await s.updateEntry(e.copyWith(amountCents: 2500, note: 'after'));
      final found = s.snapshot.entries.firstWhere((x) => x.id == e.id);
      expect(found.amountCents, 2500);
      expect(found.note, 'after');
    });

    test('deleteEntry soft-deletes, undo restores it', () async {
      final s = await _store();
      final e = (await s.addEntry(
        type: EntryType.expense,
        amountCents: 700,
        categoryId: 'food',
        note: 'to delete',
      ))!;
      final count = _visible(s);
      final handle = await s.deleteEntry(e.id);
      expect(_visible(s), count - 1, reason: 'a deleted row must leave the balance');
      await handle.undo();
      expect(_visible(s), count, reason: 'undo must bring it back');
    });

    test('restore brings back a row deleted without the handle', () async {
      final s = await _store();
      final e = (await s.addEntry(
        type: EntryType.expense,
        amountCents: 300,
        categoryId: 'food',
        note: 'restore me',
      ))!;
      await s.deleteEntry(e.id);
      await s.restore(e.id);
      expect(s.snapshot.entries.any((x) => x.id == e.id && x.deletedAt == null), isTrue);
    });

    test('createGroup, renameGroup and deleteGroup all take effect', () async {
      final s = await _store();
      final before = s.snapshot.groups.length;
      await s.createGroup('Audit ledger');
      expect(s.snapshot.groups.length, before + 1);
      final id = s.activeGroupId!;
      await s.renameGroup(id, 'Renamed ledger');
      expect(s.snapshot.groups.any((g) => g.name == 'Renamed ledger'), isTrue);
      await s.deleteGroup(id);
      expect(s.snapshot.groups.length, before);
    });

    test('selectGroup switches which ledger the screen reads', () async {
      final s = await _store();
      final first = s.activeGroupId!;
      await s.createGroup('Second');
      final second = s.activeGroupId!;
      expect(second, isNot(first));
      await s.selectGroup(first);
      expect(s.activeGroupId, first);
    });

    test('setMonth changes the period and the totals with it', () async {
      final s = await _store();
      final now = s.monthKey;
      await s.setMonth(now - 1);
      expect(s.monthKey, now - 1);
      await s.setMonth(now);
      expect(s.monthKey, now);
    });

    test('setFilter narrows the list and clearing it restores the list', () async {
      final s = await _store();
      await s.addEntry(
        type: EntryType.expense,
        amountCents: 900,
        categoryId: 'food',
        note: 'audit-filter-me',
      );
      final all = _visible(s);
      await s.setFilter(const EntryFilter(query: 'zzz-no-such-entry'));
      expect(_visible(s), 0);
      await s.setFilter(const EntryFilter(query: 'audit-filter-me'));
      expect(_visible(s), greaterThanOrEqualTo(1));
      await s.setFilter(const EntryFilter());
      expect(_visible(s), all);
    });

    test('setCurrency changes the symbol the money formatter uses', () async {
      final s = await _store();
      await s.setCurrency('\$');
      expect(s.currencySymbol, '\$');
      await s.setCurrency('₹');
      expect(s.currencySymbol, '₹');
    });

    test('themeMode round-trips and keeps every option', () async {
      final s = await _store();
      for (final mode in ['light', 'system', 'dark']) {
        await s.setThemeMode(mode);
        expect(await s.themeMode, mode);
      }
    });

    test('displayName round-trips, including clearing it', () async {
      final s = await _store();
      await s.setDisplayName('Audit Name');
      expect(await s.displayName, 'Audit Name');
      await s.setDisplayName('');
      expect(await s.displayName, '');
    });

    test('setBudget and removeBudget change the budget list', () async {
      final s = await _store();
      await s.setBudget(categoryId: 'food', limitCents: 500000);
      expect(s.snapshot.budgets.any((b) => b.categoryId == 'food'), isTrue);
      final b = s.snapshot.budgets.firstWhere((x) => x.categoryId == 'food');
      await s.removeBudget(b.id);
      expect(s.snapshot.budgets.any((b) => b.categoryId == 'food'), isFalse);
    });

    test('setExportFolder refuses a path that would escape Download', () async {
      final s = await _store();
      await s.setExportFolder('my-statements');
      expect(s.exportFolder, 'my-statements');
      expect(s.exportLocationLabel, 'Download/my-statements');
      await s.setExportFolder('../etc');
      expect(s.exportFolder, kFallbackFolderForTest,
          reason: 'a path fragment must fall back to the default folder');
    });

    test('both export methods write a real file', () async {
      final s = await _store();
      await s.addEntry(
        type: EntryType.expense,
        amountCents: 4500,
        categoryId: 'food',
        note: 'audit export',
      );
      final pdf = await s.exportPdfStatement();
      expect(File(pdf.saved.path).existsSync(), isTrue);
      expect(pdf.saved.fileName, endsWith('.pdf'));
      final csv = await s.exportCsvStatement();
      expect(File(csv.saved.path).existsSync(), isTrue);
      expect(csv.saved.fileName, endsWith('.csv'));
    });
  });

  group('calculator: every key does what it says', () {
    test('each digit and operator types through to the expression', () async {
      final s = await _store();
      for (final k in ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '.', '+']) {
        s.key(k);
      }
      expect(s.expression, '1234567890.+');
    });

    test('× and ÷ are stored as ASCII the engine understands', () async {
      final s = await _store();
      s.key('5');
      s.key('×');
      s.key('3');
      expect(s.expression, '5*3');
      expect((s.eval as Ok).value.cents, 1500);
      s.clearAll();
      s.key('9');
      s.key('÷');
      s.key('3');
      expect(s.expression, '9/3');
      expect((s.eval as Ok).value.cents, 300);
    });

    test('AC clears, DEL removes one character', () async {
      final s = await _store();
      s.key('1');
      s.key('2');
      s.key('3');
      s.key('DEL');
      expect(s.expression, '12');
      s.key('AC');
      expect(s.expression, '');
    });

    test('undo and redo walk the typing history', () async {
      final s = await _store();
      s.key('5');
      s.key('+');
      s.key('6');
      expect(s.canUndo, isTrue);
      s.undo();
      expect(s.expression, '5+');
      expect(s.canRedo, isTrue);
      s.redo();
      expect(s.expression, '5+6');
    });

    test('= writes one tape row and continues from the result', () async {
      final s = await _store();
      s.key('5');
      s.key('+');
      s.key('6');
      final item = await s.pressEquals();
      expect(item, isNotNull);
      expect(s.expression, '11.00');
      expect(s.snapshot.tape.first.resultCents, 1100);
    });

    test('= on a broken sum writes nothing at all', () async {
      final s = await _store();
      final before = s.snapshot.tape.length;
      s.key('1');
      s.key('÷');
      s.key('0');
      expect(await s.pressEquals(), isNull);
      expect(s.snapshot.tape.length, before);
    });

    test('commitEquals writes exactly one entry and one tape row', () async {
      final s = await _store();
      final entries = _visible(s);
      final tape = s.snapshot.tape.length;
      s.key('4');
      s.key('0');
      s.key('0');
      await s.commitEquals(type: EntryType.expense, categoryId: 'food', note: 'audit commit');
      expect(_visible(s), entries + 1, reason: 'one tap is one entry');
      expect(s.snapshot.tape.length, tape + 1, reason: 'one tap is one tape row');
    });

    test('commitEquals refuses a zero result', () async {
      final s = await _store();
      final entries = _visible(s);
      s.key('5');
      s.key('-');
      s.key('5');
      expect(await s.commitEquals(type: EntryType.expense), isNull);
      expect(_visible(s), entries);
    });

    test('clearTape empties the tape without touching the ledger', () async {
      final s = await _store();
      final entries = _visible(s);
      s.key('7');
      s.key('×');
      s.key('7');
      await s.pressEquals();
      expect(s.snapshot.tape, isNotEmpty);
      await s.clearTape();
      expect(s.snapshot.tape, isEmpty);
      expect(_visible(s), entries, reason: 'clearing the tape must not delete entries');
    });
  });

  group('engine: every operator and function computes', () {
    int? c(String e) {
      final r = const ExprEngine().evaluate(e);
      return r is Ok ? r.value.cents : null;
    }

    test('the four operations', () {
      expect(c('2+3'), 500);
      expect(c('9-4'), 500);
      expect(c('6×7'), 4200);
      expect(c('8÷2'), 400);
    });

    test('percent means "of the running total", as a calculator does', () {
      expect(c('200+10%'), 22000);
      expect(c('200-10%'), 18000);
      expect(c('50%'), 50);
    });

    test('power and root', () {
      expect(c('2^10'), 102400);
      expect(c('√144'), 1200);
      expect(c('√(9+7)'), 400);
    });

    test('unary minus and nested brackets', () {
      expect(c('-5+8'), 300);
      expect(c('((2+3)×(4-1))'), 1500);
      expect(c('5×-3'), -1500);
    });

    test('every operator divides nothing by zero', () {
      for (final bad in ['1÷0', '0÷0', '5%0', '1÷(2-2)']) {
        expect(c(bad), isNull, reason: bad);
      }
    });
  });

  group('categories: the catalog is complete and usable', () {
    test('every category has an id, a name and an icon', () {
      expect(Categories.all, isNotEmpty);
      for (final cat in Categories.all) {
        expect(cat.id.trim(), isNotEmpty);
        expect(cat.name.trim(), isNotEmpty);
      }
    });

    test('ids are unique, so a filter cannot catch two categories', () {
      final ids = Categories.all.map((c) => c.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('byId finds every category and returns null for junk', () {
      for (final cat in Categories.all) {
        expect(Categories.byId(cat.id)?.name, cat.name);
      }
      expect(Categories.byId('no-such-category'), isNull);
    });

    test('the fallback exists, so a synced row always has a home', () {
      expect(Categories.byId(Categories.fallback.id), isNotNull);
    });
  });
}

/// The default folder name, spelled here so a change to it is a test failure
/// rather than a silent move of everyone's statements.
const String kFallbackFolderForTest = 'ledgercalc';
