// Two things the person asked for by name, tested at the layer that owns them:
//
//  1. "show all months" — one combined total for the whole ledger, with the
//     list, the per-category spend and the filters agreeing with that total.
//  2. "remember which ledger folder the user was in" — reopening the app must
//     land on that ledger, not on whichever group sorts first.
//
// Plus the bulk delete the select feature needs: one action, one undo, every
// row back.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    await repo.dispose();
    await db.close();
  });

  int monthsAgo(int n) {
    final d = DateTime(DateTime.now().year, DateTime.now().month - n);
    return d.year * 100 + d.month;
  }

  group('all months', () {
    test('the combined total covers every month, not just the shown one',
        () async {
      final now = DateTime.now();
      final thisMs = now.millisecondsSinceEpoch;
      final lastMs =
          DateTime(now.year, now.month - 1, 10).millisecondsSinceEpoch;

      await store.addEntry(
          type: EntryType.income, amountCents: 100000, note: 'salary', occurredAt: thisMs);
      await store.addEntry(
          type: EntryType.expense, amountCents: 25000, note: 'rent', occurredAt: lastMs);

      // One month at a time: the shown month only.
      expect(store.snapshot.incomeCents, 100000);
      expect(store.snapshot.expenseCents, 0);
      expect(store.snapshot.entries, hasLength(1));

      await store.setAllMonths(true);

      expect(store.allMonths, isTrue);
      expect(store.snapshot.incomeCents, 100000);
      expect(store.snapshot.expenseCents, 25000);
      expect(store.snapshot.balanceCents, 75000);
      expect(store.snapshot.entries, hasLength(2),
          reason: 'the list under an all-months total must show all the rows');
    });

    test('picking a month afterwards leaves the all-months view', () async {
      await store.setAllMonths(true);
      await store.setMonth(monthsAgo(0));
      expect(store.allMonths, isFalse);
      await store.setMonth(monthsAgo(0));
      expect(store.snapshot.entries, isEmpty);
    });

    test('a filter still narrows the all-months list and the total follows it',
        () async {
      final now = DateTime.now();
      final lastMs =
          DateTime(now.year, now.month - 1, 10).millisecondsSinceEpoch;
      await store.addEntry(type: EntryType.income, amountCents: 5000, note: 'gift');
      await store.addEntry(
          type: EntryType.expense, amountCents: 800, note: 'tea', occurredAt: lastMs);

      await store.setAllMonths(true);
      await store.setFilter(const EntryFilter(type: EntryType.expense));

      expect(store.snapshot.entries.single.note, 'tea',
          reason: 'the list is filtered');
      expect(store.snapshot.balanceCents, 4200,
          reason: 'the totals describe the whole ledger, not the filter');
    });

    test('per-category spend is summed across months, so a budget is not shown',
        () async {
      final now = DateTime.now();
      await store.addEntry(
          type: EntryType.expense, amountCents: 300, categoryId: 'food', note: 'lunch');
      await store.addEntry(
        type: EntryType.expense,
        amountCents: 700,
        categoryId: 'food',
        note: 'dinner',
        occurredAt: DateTime(now.year, now.month - 2, 5).millisecondsSinceEpoch,
      );

      await store.setAllMonths(true);
      expect(store.snapshot.spendByCategory['food'], 1000);
      expect(store.snapshot.budgets, isEmpty,
          reason: 'a monthly limit means nothing against a multi-month total');
    });

    test('a ledger with no entries still shows a zero, not an error', () async {
      await store.setAllMonths(true);
      expect(store.snapshot.balanceCents, 0);
      expect(store.snapshot.entries, isEmpty);
    });

    test('an entry added while all months is open appears at once', () async {
      await store.setAllMonths(true);
      await store.addEntry(
          type: EntryType.expense, amountCents: 450, note: 'auto', categoryId: 'transport');
      expect(store.allMonths, isTrue, reason: 'adding must not knock the view back');
      expect(store.snapshot.entries.single.note, 'auto');
      expect(store.snapshot.expenseCents, 450);
    });
  });

  group('the open ledger survives a restart', () {
    test('a new store on the same database opens the ledger that was open',
        () async {
      final trip = await repo.createGroup('Trip');
      await store.selectGroup(trip.id);
      expect(store.snapshot.activeGroup?.id, trip.id);

      // A second store is a second launch: same database, fresh memory.
      final reopened = LedgerStore(repo);
      await reopened.init();
      expect(reopened.snapshot.activeGroup?.name, 'Trip');
      reopened.dispose();
    });

    test('a ledger deleted between launches does not break the next launch',
        () async {
      final trip = await repo.createGroup('Trip');
      await store.selectGroup(trip.id);
      await store.deleteGroup(trip.id);
      await repo.setSetting(
          'active_group_id', 'a-group-that-does-not-exist');

      final reopened = LedgerStore(repo);
      await reopened.init();
      expect(reopened.snapshot.activeGroup, isNotNull,
          reason: 'falls back to a real ledger instead of showing nothing');
      expect(reopened.snapshot.activeGroup!.name, isNot('Trip'));
      expect(await repo.setting('active_group_id', ''),
          reopened.snapshot.activeGroup!.id,
          reason: 'and the stale key is rewritten, so the next launch is right');
      expect(reopened.activeGroupId, reopened.snapshot.activeGroup!.id,
          reason: 'the store and the screen must name the same ledger');
      reopened.dispose();
    });

    test('switching ledgers once is enough — no write loop', () async {
      final trip = await repo.createGroup('Trip');
      var refreshes = 0;
      store.addListener(() => refreshes++);
      await store.selectGroup(trip.id);
      // A settings write that notified would re-enter refresh() through the
      // changes stream forever. Ten changes is already generous.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(refreshes, lessThan(10));
      expect(await repo.setting('active_group_id', ''), trip.id);
    });
  });

  group('deleting several entries at once', () {
    test('one call removes them all and one undo brings them all back',
        () async {
      final a = await store.addEntry(type: EntryType.expense, amountCents: 100);
      final b = await store.addEntry(type: EntryType.expense, amountCents: 200);
      final c = await store.addEntry(type: EntryType.expense, amountCents: 400);
      expect(store.snapshot.expenseCents, 700);

      final handle = await store.deleteEntries([a!.id, c!.id]);
      expect(store.snapshot.expenseCents, 200);
      expect(store.snapshot.entries.map((e) => e.id), [b!.id]);

      await handle.undo();
      expect(store.snapshot.expenseCents, 700);
      expect(store.snapshot.entries, hasLength(3));
    });

    test('an id that is already deleted is skipped, not resurrected', () async {
      final a = await store.addEntry(type: EntryType.expense, amountCents: 100);
      final b = await store.addEntry(type: EntryType.expense, amountCents: 200);
      await store.deleteEntry(a!.id);

      // a is deleted already, so this call only touches b — and the undo puts
      // back only b. Undeleting rows the person did not pick in this action
      // would be a surprise.
      final handle = await store.deleteEntries([a.id, b!.id]);
      expect(store.snapshot.entries, isEmpty);
      await handle.undo();
      expect(store.snapshot.entries, hasLength(1));
      expect(store.snapshot.entries.single.id, b.id);
      expect(store.snapshot.expenseCents, 200);
    });
  });
}
