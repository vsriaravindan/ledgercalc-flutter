// The store is what the UI binds to, so these tests walk the exact sequences the
// screens use: type a sum, add it, delete it, undo it. Plus the rule that a
// shared-ledger push never blocks a local write.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:ledgercalc/src/data/notice.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/sync_transport.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../sync/fake_transport.dart';

class _NoopSink implements SharedEntrySink {
  @override
  Future<void> upsertEntry(LedgerEntry entry) async {}

  @override
  Future<LedgerEntry?> entryById(String id) async => null;

  @override
  Future<void> recordNotice(SyncNotice notice) async {}

  @override
  Future<bool> hasSeenFolder(int folderId) async => true;

  @override
  Future<void> markFolderSeen(int folderId) async {}

  @override
  Future<void> removeEntry(String id) async {}

  @override
  Future<List<String>> entryIdsForGroup(String groupId) async => const [];
}

void main() {
  late Database db;
  late LedgerRepository repo;
  late LedgerStore store;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await Db.openAt(inMemoryDatabasePath);
    repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    store = LedgerStore(repo);
    await store.init();
  });

  tearDown(() async {
    store.dispose();
    await db.close();
  });

  group('typing on the calculator', () {
    test('keys build an expression and a live preview', () {
      for (final k in ['1', '0', '0', '+', '2', '5', '%']) {
        store.key(k);
      }
      expect(store.expression, '100+25%');
      expect(store.preview?.cents, 12500);
    });

    test('× and ÷ are stored as ASCII', () {
      store.key('6');
      store.key('×');
      store.key('7');
      expect(store.expression, '6*7');
      expect(store.preview?.cents, 4200);
    });

    test('a trailing operator shows no value but is not an error state', () {
      store.key('5');
      store.key('+');
      expect(store.preview, isNull);
      expect(store.expression, '5+');
    });

    test('undo and redo walk the typing history', () {
      store.key('1');
      store.key('2');
      store.key('3');
      expect(store.expression, '123');
      store.undo();
      expect(store.expression, '12');
      store.undo();
      expect(store.expression, '1');
      store.redo();
      expect(store.expression, '12');
      expect(store.canUndo, isTrue);
      expect(store.canRedo, isTrue);
    });

    test('AC clears, DEL removes one character', () {
      store.key('9');
      store.key('8');
      store.backspace();
      expect(store.expression, '9');
      store.clearAll();
      expect(store.expression, '');
    });

    test('typing stops at the 60-character limit', () {
      for (var i = 0; i < 80; i++) {
        store.key(i.isEven ? '1' : '+');
      }
      expect(store.expression.length, 60);
    });
  });

  group("'=' is a tape row, not an entry", () {
    test('pressEquals pushes one row and continues from the result', () async {
      for (final k in ['2', '5', '×', '4']) {
        store.key(k);
      }
      final item = await store.pressEquals();
      expect(item?.resultCents, 10000);
      expect(store.expression, '100.00');
      expect(store.snapshot.entries, isEmpty);
      expect((await repo.load()).tape, hasLength(1));
    });

    test('an error writes nothing and keeps the tape', () async {
      await store.pressEquals();
      store.key('5');
      store.key('+');
      final before = (await repo.load()).tape.length;
      final item = await store.pressEquals();
      expect(item, isNull);
      expect((await repo.load()).tape, hasLength(before));
    });

    test("'=' again on the result does not lose the earlier rows", () async {
      store.key('2');
      store.key('+');
      store.key('2');
      await store.pressEquals();
      await store.pressEquals();
      expect((await repo.load()).tape, hasLength(2));
    });
  });

  group('commitEquals writes exactly one entry and one tape row', () {
    test('adds the result as an expense', () async {
      for (final k in ['1', '6', '0']) {
        store.key(k);
      }
      final item = await store.commitEquals(
        type: EntryType.expense,
        categoryId: 'transport',
        note: 'petrol',
      );
      expect(item, isNotNull);
      final snap = store.snapshot;
      expect(snap.entries, hasLength(1));
      expect(snap.entries.single.amountCents, 16000);
      expect(snap.entries.single.categoryId, 'transport');
      expect(snap.entries.single.note, 'petrol');
      expect(snap.entries.single.expression, '160');
      expect(snap.expenseCents, 16000);
      expect(snap.tape, hasLength(1), reason: 'one tape row, not two');
    });

    test('does not clear the tape', () async {
      store.key('5');
      await store.pressEquals();
      store.key('9');
      await store.commitEquals(type: EntryType.expense);
      expect((await repo.load()).tape, hasLength(2));
    });

    test('an error writes neither entry nor tape row', () async {
      store.key('5');
      store.key('+');
      final item = await store.commitEquals(type: EntryType.expense);
      expect(item, isNull);
      expect(store.snapshot.entries, isEmpty);
      expect((await repo.load()).tape, isEmpty);
    });

    test('a zero result writes nothing', () async {
      store.key('5');
      store.key('-');
      store.key('5');
      final item = await store.commitEquals(type: EntryType.expense);
      expect(item, isNull);
      expect(store.snapshot.entries, isEmpty);
    });

    test('the entry keeps a positive magnitude in both directions', () async {
      store.key('7');
      store.key('5');
      await store.commitEquals(type: EntryType.income);
      final e = store.snapshot.entries.single;
      expect(e.type, EntryType.income);
      expect(e.amountCents, 7500);
      expect(store.snapshot.balanceCents, 7500);
    });
  });

  group('the ledger', () {
    test('add, delete and undo round-trips the balance', () async {
      await store.addEntry(type: EntryType.income, amountCents: 50000, note: 'salary');
      await store.addEntry(type: EntryType.expense, amountCents: 20000, note: 'rent');
      expect(store.snapshot.balanceCents, 30000);

      final id = store.snapshot.entries.first.id;
      final handle = await store.deleteEntry(id);
      expect(store.snapshot.balanceCents, 50000);

      await handle.undo();
      expect(store.snapshot.balanceCents, 30000);
      expect(handle.entryId, id);
    });

    test('editing an entry updates the totals', () async {
      final e = await store.addEntry(
        type: EntryType.expense,
        amountCents: 1000,
        note: 'tea',
      );
      await store.updateEntry(e!.copyWith(amountCents: 2500));
      expect(store.snapshot.expenseCents, 2500);
    });

    test('a filter narrows the list without changing the totals', () async {
      await store.addEntry(type: EntryType.income, amountCents: 9000, note: 'bonus');
      await store.addEntry(type: EntryType.expense, amountCents: 1000, note: 'tea');
      await store.setFilter(const EntryFilter(type: EntryType.expense));
      expect(store.snapshot.entries, hasLength(1));
      expect(store.snapshot.entries.single.note, 'tea');
      expect(store.snapshot.balanceCents, 8000, reason: 'totals are the month, not the filter');
    });

    test('switching months keeps the entries of each month', () async {
      final now = DateTime.now();
      final thisMonth = now.year * 100 + now.month;
      final lastMonth = DateTime(now.year, now.month - 1);
      await store.addEntry(
        type: EntryType.expense,
        amountCents: 100,
        occurredAt: lastMonth.millisecondsSinceEpoch,
      );
      await store.setMonth(thisMonth);
      expect(store.snapshot.entries, isEmpty);
      await store.setMonth(lastMonth.year * 100 + lastMonth.month);
      expect(store.snapshot.entries, hasLength(1));
    });

    test('a budget can be set for the shown month and removed', () async {
      await store.setBudget(categoryId: 'food', limitCents: 5000);
      final b = store.snapshot.budgets.single;
      expect(b.limitCents, 5000);
      await store.removeBudget(b.id);
      expect(store.snapshot.budgets, isEmpty);
    });

    test('the currency symbol is remembered', () async {
      await store.setCurrency(r'$');
      expect(store.currencySymbol, r'$');
      expect(await repo.setting('currency_symbol', '₹'), r'$');
    });
  });

  group('shared sync never blocks a local write', () {
    test('an entry is saved locally even when every push fails', () async {
      final net = FakeTransport()..failWith = const SyncException('offline');
      final ids = MemoryIdStore();
      final sync = SharedLedgerRepository(
        transport: net,
        ids: ids,
        sink: _NoopSink(),
        deviceId: 'device-A',
        displayName: 'Sri',
      );
      // Share first while the network still works.
      net.failWith = null;
      final shared = await sync.shareGroup(store.snapshot.activeGroup!);
      expect(shared.ok, isTrue);

      net.failWith = const SyncException('offline');
      store.attachSync(sync);
      final e = await store.addEntry(type: EntryType.expense, amountCents: 4200);
      expect(e, isNotNull);
      expect(store.snapshot.entries, hasLength(1));
      expect(store.snapshot.expenseCents, 4200);
      // Give the fire-and-forget push a turn to fail; it must not surface.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(store.snapshot.entries, hasLength(1));
    });

    test('with no sync attached the store works exactly the same', () async {
      expect(store.syncReady, isFalse);
      await store.addEntry(type: EntryType.income, amountCents: 1234);
      expect(store.snapshot.incomeCents, 1234);
    });

    test('sharing a private group stores the code on the group', () async {
      final net = FakeTransport();
      final sync = SharedLedgerRepository(
        transport: net,
        ids: MemoryIdStore(),
        sink: _NoopSink(),
        deviceId: 'device-A',
        displayName: 'Sri',
      );
      store.attachSync(sync);
      final r = await store.shareActiveGroup();
      expect(r.ok, isTrue);
      expect(store.snapshot.activeGroup!.shareCode, r.code);
    });
  });
}
