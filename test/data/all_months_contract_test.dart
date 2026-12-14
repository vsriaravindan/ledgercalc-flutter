// The three data-layer promises the UI half builds on, tested through the
// repository as well as the store:
//
//  * `LedgerRepository.kAllMonths` — one ledger, every month.
//  * `LedgerStore.allMonths` / `setAllMonths` / `setMonth`.
//  * the open ledger survives a launch (`active_group_id`).
//
// Written against the public surface, not internals, so a refactor that keeps
// the promises keeps these green and a change that breaks one goes red.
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
    final n0 = DateTime.now();
    final d = DateTime(n0.year, n0.month - n);
    return d.year * 100 + d.month;
  }

  DateTime dayIn(int monthsBack, [int day = 10]) {
    final n0 = DateTime.now();
    return DateTime(n0.year, n0.month - monthsBack, day);
  }

  group('kAllMonths through the repository', () {
    test('rows from more than one month come back in one list', () async {
      final g = (await repo.load()).activeGroup!.id;
      await repo.addEntry(
        groupId: g,
        type: EntryType.expense,
        amountCents: 1000,
        note: 'this month',
        occurredAt: DateTime.now().millisecondsSinceEpoch,
      );
      await repo.addEntry(
        groupId: g,
        type: EntryType.expense,
        amountCents: 2500,
        note: 'last month',
        occurredAt: dayIn(1).millisecondsSinceEpoch,
      );
      await repo.addEntry(
        groupId: g,
        type: EntryType.income,
        amountCents: 50000,
        note: 'two months ago',
        occurredAt: dayIn(2).millisecondsSinceEpoch,
      );

      final one = await repo.load(monthKey: monthsAgo(0));
      expect(one.entries, hasLength(1), reason: 'the shown month only');
      expect(one.expenseCents, 1000);

      final all = await repo.load(monthKey: LedgerRepository.kAllMonths);
      expect(all.entries, hasLength(3));
      expect(all.incomeCents, 50000);
      expect(all.expenseCents, 3500);
      expect(all.balanceCents, 46500);
    });

    test('the sentinel is not treated as a month key of -1', () async {
      final g = (await repo.load()).activeGroup!.id;
      await repo.addEntry(
        groupId: g,
        type: EntryType.expense,
        amountCents: 400,
        occurredAt: dayIn(0).millisecondsSinceEpoch,
      );
      final all = await repo.load(monthKey: LedgerRepository.kAllMonths);
      // A sentinel leaking through as a real key would have found no rows.
      expect(all.entries, hasLength(1));
      // The chart still needs six real slots around now.
      expect(all.monthly, hasLength(6));
      expect(all.monthly.containsKey(monthsAgo(0)), isTrue);
    });

    test('a filter narrows the list but never the totals', () async {
      final g = (await repo.load()).activeGroup!.id;
      await repo.addEntry(
        groupId: g,
        type: EntryType.expense,
        amountCents: 900,
        note: 'rent',
        categoryId: 'home',
        occurredAt: dayIn(1).millisecondsSinceEpoch,
      );
      await repo.addEntry(
        groupId: g,
        type: EntryType.income,
        amountCents: 7000,
        note: 'salary',
        occurredAt: dayIn(0).millisecondsSinceEpoch,
      );

      final all = await repo.load(
        monthKey: LedgerRepository.kAllMonths,
        filter: const EntryFilter(type: EntryType.expense),
      );
      expect(all.entries.single.note, 'rent');
      expect(all.incomeCents, 7000, reason: 'the hero figure is the ledger');
      expect(all.expenseCents, 900);
    });

    test('budgets are empty, because there is no month to budget', () async {
      await repo.setBudget(monthKey: monthsAgo(0), limitCents: 10000);
      expect((await repo.load(monthKey: monthsAgo(0))).budgets, hasLength(1));

      final all = await repo.load(monthKey: LedgerRepository.kAllMonths);
      expect(all.budgets, isEmpty);
    });

    test('per-category spend spans the whole ledger', () async {
      final g = (await repo.load()).activeGroup!.id;
      for (final m in [0, 1, 2]) {
        await repo.addEntry(
          groupId: g,
          type: EntryType.expense,
          amountCents: 100 * (m + 1),
          categoryId: 'food',
          occurredAt: dayIn(m).millisecondsSinceEpoch,
        );
      }
      final all = await repo.load(monthKey: LedgerRepository.kAllMonths);
      expect(all.spendByCategory['food'], 600);
    });

    test('deleted rows stay out of the combined total', () async {
      final g = (await repo.load()).activeGroup!.id;
      for (final m in [0, 1]) {
        await repo.addEntry(
          groupId: g,
          type: EntryType.expense,
          amountCents: 500,
          occurredAt: dayIn(m).millisecondsSinceEpoch,
        );
      }
      final all = await repo.load(monthKey: LedgerRepository.kAllMonths);
      await repo.softDelete(all.entries.first.id);
      final after = await repo.load(monthKey: LedgerRepository.kAllMonths);
      expect(after.expenseCents, 500);
      expect(after.entries, hasLength(1));
    });
  });

  group('the store switch', () {
    test('setAllMonths(true) then setMonth(m) turns it back off', () async {
      await store.setAllMonths(true);
      expect(store.allMonths, isTrue);
      await store.setMonth(monthsAgo(1));
      expect(store.allMonths, isFalse);
      expect(store.monthKey, monthsAgo(1));
    });

    test('the store sends the combined view to the repository', () async {
      final g = store.snapshot.activeGroup!.id;
      await repo.addEntry(
        groupId: g,
        type: EntryType.expense,
        amountCents: 300,
        occurredAt: dayIn(3).millisecondsSinceEpoch,
      );
      await store.setAllMonths(true);
      expect(store.snapshot.expenseCents, 300,
          reason: 'a row three months old is still the ledger');
    });

    test('an export built while all months is on covers every row', () async {
      final g = store.snapshot.activeGroup!.id;
      expect(g, isNotEmpty);
      for (final m in [0, 2]) {
        await repo.addEntry(
          groupId: g,
          type: EntryType.expense,
          amountCents: 700,
          note: 'm$m',
          occurredAt: dayIn(m).millisecondsSinceEpoch,
        );
      }
      await store.setAllMonths(true);
      // The exporters read _snapshot.entries, so this is the same list the PDF
      // and CSV would be built from.
      expect(store.snapshot.entries, hasLength(2));
    });
  });

  group('the open ledger across launches', () {
    test('a saved active_group_id is restored', () async {
      final trip = await repo.createGroup('Trip');
      await store.selectGroup(trip.id);
      expect(await repo.setting('active_group_id', ''), trip.id);

      final reopened = LedgerStore(repo);
      await reopened.init();
      expect(reopened.snapshot.activeGroup!.id, trip.id);
      reopened.dispose();
    });

    test('a saved id whose group was deleted is rewritten before the next launch',
        () async {
      final trip = await repo.createGroup('Trip');
      await store.selectGroup(trip.id);
      await store.deleteGroup(trip.id);
      // After the delete the store is already correct: the key names the ledger
      // it actually fell back to, not the one that no longer exists.
      final fallback = store.snapshot.activeGroup!.id;
      expect(store.activeGroupId, fallback,
          reason: 'the store must not keep naming a deleted ledger');
      expect(await repo.setting('active_group_id', ''), fallback,
          reason: 'and the saved key must match, or the next launch is stale');
    });

    test('a hand-written stale key on launch is adopted and rewritten', () async {
      await repo.setSetting('active_group_id', 'a-group-that-does-not-exist');
      final reopened = LedgerStore(repo);
      await reopened.init();
      expect(reopened.snapshot.activeGroup, isNotNull);
      expect(reopened.activeGroupId, reopened.snapshot.activeGroup!.id,
          reason: 'the store and the screen name the same ledger');
      expect(await repo.setting('active_group_id', ''),
          reopened.snapshot.activeGroup!.id);
      reopened.dispose();
    });

    test('a value under the old open_group name is carried across', () async {
      final trip = await repo.createGroup('Trip');
      await repo.setSetting('open_group', trip.id);
      await repo.setSetting('active_group_id', '');

      final reopened = LedgerStore(repo);
      await reopened.init();
      expect(reopened.snapshot.activeGroup!.id, trip.id,
          reason: 'a build that shipped under the old name must not lose it');
      expect(await repo.setting('active_group_id', ''), trip.id);
      reopened.dispose();
    });
  });
}
