// The repository against a real SQLite database (in-memory, via ffi). These are
// the aggregation and lifecycle rules the UI depends on.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The ledger's list, totals and chart all describe the shown month, so every
// fixture is placed relative to today; a test pinned to 2026-01 would pass only
// in January.
final DateTime _now = DateTime.now();

/// A month key [offset] months from this one (0 = the one shown by default).
int monthKeyFor(int offset) {
  final d = DateTime(_now.year, _now.month + offset);
  return d.year * 100 + d.month;
}

/// Epoch ms for [day] of the month [monthOffset] months away, at noon.
int at(int day, {int monthOffset = 0, int hour = 12}) =>
    DateTime(_now.year, _now.month + monthOffset, day, hour).millisecondsSinceEpoch;

final int thisMonth = monthKeyFor(0);
final int nextMonth = monthKeyFor(1);

void main() {
  late Database db;
  late LedgerRepository repo;
  late String groupId;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await Db.openAt(inMemoryDatabasePath);
    repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    groupId = (await repo.load()).activeGroup!.id;
  });

  tearDown(() async {
    await db.close();
  });

  Future<LedgerEntry> add(
    EntryType t,
    int cents, {
    int? when,
    String note = 'x',
    Recurrence recurrence = Recurrence.none,
  }) =>
      repo.addEntry(
        groupId: groupId,
        type: t,
        amountCents: cents,
        note: note,
        expression: '$cents',
        occurredAt: when ?? at(15),
        recurrence: recurrence,
      );

  group('balance', () {
    test('is income minus expense, never a sum of signed numbers', () async {
      await add(EntryType.income, 50000);
      await add(EntryType.expense, 20000);
      final s = await repo.load(monthKey: thisMonth);
      expect(s.incomeCents, 50000);
      expect(s.expenseCents, 20000);
      expect(s.balanceCents, 30000);
    });

    test('an expense is stored as a positive magnitude', () async {
      final e = await add(EntryType.expense, 12345);
      expect(e.amountCents, 12345);
      expect(e.amountCents, greaterThan(0));
    });

    test('a signed amount from a caller keeps its declared type', () async {
      final e = await add(EntryType.expense, -500);
      expect(e.type, EntryType.expense);
      expect(e.amountCents, 500);
    });

    test('zero is rejected by the schema instead of stored', () async {
      await expectLater(add(EntryType.expense, 0), throwsA(anything));
    });

    test('only the shown month counts toward the totals', () async {
      await add(EntryType.income, 1000, when: at(5));
      await add(EntryType.income, 9999, when: at(5, monthOffset: 1));
      final s = await repo.load(monthKey: thisMonth);
      expect(s.incomeCents, 1000);
    });
  });

  group('soft delete', () {
    test('a deleted entry leaves the totals and the list', () async {
      final e = await add(EntryType.expense, 5000);
      await repo.softDelete(e.id);
      final s = await repo.load(monthKey: thisMonth);
      expect(s.entries.where((x) => x.id == e.id), isEmpty);
      expect(s.expenseCents, 0);
    });

    test('restore brings it back', () async {
      final e = await add(EntryType.expense, 5000);
      await repo.softDelete(e.id);
      await repo.restore(e.id);
      final s = await repo.load(monthKey: thisMonth);
      expect(s.expenseCents, 5000);
    });

    test('a tombstone is purged only after the cutoff', () async {
      final e = await add(EntryType.expense, 100);
      await repo.softDelete(e.id);
      expect(await repo.hardDeleteOlderThan(DateTime.now().millisecondsSinceEpoch + 1000), 1);
      final s = await repo.load(monthKey: thisMonth);
      expect(s.entries, isEmpty);
    });
  });

  group('budgets', () {
    test('a budget ratio is spend over the limit for its month', () async {
      await add(EntryType.expense, 25000, note: 'food', when: at(3));
      await repo.setBudget(categoryId: null, limitCents: 100000, monthKey: thisMonth);
      final s = await repo.load(monthKey: thisMonth);
      expect(s.budgets, hasLength(1));
      expect(s.budgets.single.limitCents, 100000);
      expect(s.expenseCents / s.budgets.single.limitCents, closeTo(0.25, 1e-9));
    });

    test('setting the same budget twice updates instead of duplicating', () async {
      await repo.setBudget(categoryId: 'food', limitCents: 1000, monthKey: thisMonth);
      await repo.setBudget(categoryId: 'food', limitCents: 2000, monthKey: thisMonth);
      final s = await repo.load(monthKey: thisMonth);
      expect(s.budgets, hasLength(1));
      expect(s.budgets.single.limitCents, 2000);
    });

    test('a whole-month budget and a category budget coexist', () async {
      await repo.setBudget(categoryId: null, limitCents: 1000, monthKey: thisMonth);
      await repo.setBudget(categoryId: 'food', limitCents: 500, monthKey: thisMonth);
      expect((await repo.load(monthKey: thisMonth)).budgets, hasLength(2));
    });

    test('budgets are per month', () async {
      await repo.setBudget(categoryId: null, limitCents: 1000, monthKey: thisMonth);
      await repo.setBudget(categoryId: null, limitCents: 2000, monthKey: nextMonth);
      expect((await repo.load(monthKey: thisMonth)).budgets.single.limitCents, 1000);
      expect((await repo.load(monthKey: nextMonth)).budgets.single.limitCents, 2000);
    });

    test('removing a budget leaves the entries alone', () async {
      await add(EntryType.expense, 100);
      await repo.setBudget(categoryId: null, limitCents: 1000, monthKey: thisMonth);
      final b = (await repo.load(monthKey: thisMonth)).budgets.single;
      await repo.removeBudget(b.id);
      expect((await repo.load(monthKey: thisMonth)).budgets, isEmpty);
      expect((await repo.load(monthKey: thisMonth)).entries, hasLength(1));
    });
  });

  group('tape', () {
    test('is newest first', () async {
      await repo.tapePush('1+1', 200);
      await repo.tapePush('2+2', 400);
      final s = await repo.load();
      expect(s.tape.first.resultCents, 400);
    });

    test('caps at 200, dropping the oldest', () async {
      for (var i = 0; i < 205; i++) {
        await repo.tapePushAt('$i', i, 1000 + i);
      }
      final s = await repo.load();
      expect(s.tape, hasLength(200));
      expect(s.tape.first.resultCents, 204);
      expect(s.tape.map((t) => t.resultCents), isNot(contains(0)));
    });

    test('clearing empties it without touching entries', () async {
      await add(EntryType.income, 100);
      await repo.tapePush('1+1', 200);
      await repo.tapeClear();
      final s = await repo.load(monthKey: thisMonth);
      expect(s.tape, isEmpty);
      expect(s.entries, hasLength(1));
    });
  });

  group('recurring', () {
    test('a monthly entry posts once for the period and never twice', () async {
      final start = at(10);
      await add(EntryType.expense, 999,
          when: start, note: 'rent', recurrence: Recurrence.monthly);

      // Same day twice: one copy.
      final first = await repo.postDueRecurring(now: at(12, monthOffset: 1));
      expect(first, hasLength(1));
      final second = await repo.postDueRecurring(now: at(12, monthOffset: 1));
      expect(second, isEmpty);

      // A later month posts again.
      final third = await repo.postDueRecurring(now: at(12, monthOffset: 2));
      expect(third, hasLength(1));
    });

    test('an entry whose anchor has not arrived posts nothing', () async {
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 100,
        occurredAt: at(1, monthOffset: 4),
        recurrence: Recurrence.monthly,
      );
      final posted = await repo.postDueRecurring(now: at(1, monthOffset: 1));
      expect(posted, isEmpty);
    });

    test('a weekly series posts the latest occurrence only', () async {
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 100,
        occurredAt: at(5),
        recurrence: Recurrence.weekly,
      );
      final posted = await repo.postDueRecurring(now: at(26));
      expect(posted, hasLength(1));
      expect(
        DateTime.fromMillisecondsSinceEpoch(posted.single.occurredAt).day,
        26,
      );
    });

    test('a new weekly entry does not duplicate itself for its own week',
        () async {
      final anchor = DateTime(2026, 12, 29, 12);
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 100,
        categoryId: 'food',
        occurredAt: anchor.millisecondsSinceEpoch,
        recurrence: Recurrence.weekly,
      );

      // Reopening the app tomorrow must not post a second copy of the entry
      // that started the series.
      final sameWeek = await repo.postDueRecurring(
          now: anchor.add(const Duration(days: 1)).millisecondsSinceEpoch);
      expect(sameWeek, isEmpty);

      // The next week does post, once.
      final nextWeek = await repo.postDueRecurring(
          now: anchor.add(const Duration(days: 8)).millisecondsSinceEpoch);
      expect(nextWeek, hasLength(1));
      expect(
        DateTime.fromMillisecondsSinceEpoch(nextWeek.single.occurredAt).day,
        5,
        reason: 'the next occurrence is seven days after the anchor',
      );
      final again = await repo.postDueRecurring(
          now: anchor.add(const Duration(days: 9)).millisecondsSinceEpoch);
      expect(again, isEmpty);
    });

    test('switching an existing entry to Every week keeps its own week once',
        () async {
      final anchor = DateTime(2026, 12, 29, 12);
      final e = await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 100,
        categoryId: 'food',
        occurredAt: anchor.millisecondsSinceEpoch,
      );
      await repo.updateEntry(e.copyWith(recurrence: Recurrence.weekly));

      final sameWeek = await repo.postDueRecurring(
          now: anchor.add(const Duration(days: 1)).millisecondsSinceEpoch);
      expect(sameWeek, isEmpty,
          reason: 'the edited entry itself is the occurrence for this week');

      final nextWeek = await repo.postDueRecurring(
          now: anchor.add(const Duration(days: 7)).millisecondsSinceEpoch);
      expect(nextWeek, hasLength(1));

      // Editing the old template later must not repost that same week.
      await repo.updateEntry(e.copyWith(recurrence: Recurrence.weekly, note: 'edited'));
      final afterEdit = await repo.postDueRecurring(
          now: anchor.add(const Duration(days: 8)).millisecondsSinceEpoch);
      expect(afterEdit, isEmpty);
    });

    test('the posted copy is a normal entry with no recurrence', () async {
      await add(EntryType.expense, 700,
          when: at(1), note: 'net', recurrence: Recurrence.monthly);
      final posted = await repo.postDueRecurring(now: at(2, monthOffset: 1));
      expect(posted.single.recurrence, Recurrence.none);
      expect(posted.single.amountCents, 700);
    });
  });

  group('groups', () {
    test('deleting a group cascades its entries', () async {
      final g = await repo.createGroup('Trip');
      await repo.addEntry(
        groupId: g.id,
        type: EntryType.expense,
        amountCents: 500,
      );
      await repo.deleteGroup(g.id);
      final s = await repo.load(groupId: g.id);
      expect(s.groups.where((x) => x.id == g.id), isEmpty);
      expect(s.entries, isEmpty);
    });

    // A shared ledger's notices record what the other phone did to *this*
    // ledger. If they outlive it they stay in the unseen count, so the badge
    // advertises changes to a ledger that no longer exists and tapping one
    // opens nothing.
    test('deleting a group takes its sync notices with it', () async {
      final g = await repo.createGroup('Shared');
      await repo.addEntry(
        groupId: g.id,
        type: EntryType.expense,
        amountCents: 1200,
        note: 'Petrol',
      );
      await db.insert('sync_notice', <String, Object?>{
        'id': 'n1',
        'group_id': g.id,
        'kind': 'delete',
        'actor_name': 'Sri',
        'entry_local_id': 'e1',
        'amount_cents': 120000,
        'label': 'Petrol',
        'at': DateTime.now().millisecondsSinceEpoch,
      });
      final int before = await repo.unseenNoticeCount();
      expect(before, greaterThan(0), reason: 'the notice must be counted first');

      await repo.deleteGroup(g.id);

      final List<Map<String, Object?>> left = await db.query(
        'sync_notice',
        where: 'group_id = ?',
        whereArgs: <Object?>[g.id],
      );
      expect(left, isEmpty, reason: 'the notices died with the ledger');
      expect(await repo.unseenNoticeCount(), 0,
          reason: 'the badge must not advertise a deleted ledger');
    });

    test('renaming keeps the id and the entries', () async {
      await add(EntryType.income, 100);
      await repo.renameGroup(groupId, 'Home');
      final s = await repo.load();
      expect(s.activeGroup!.name, 'Home');
      expect(s.entries, hasLength(1));
    });

    test('an empty name is refused instead of stored', () async {
      await repo.renameGroup(groupId, '   ');
      expect((await repo.load()).activeGroup!.name, 'Personal');
    });
  });

  group('filter', () {
    setUp(() async {
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 25000,
        categoryId: 'food',
        note: 'lunch with team',
        expression: '250',
        occurredAt: at(5),
      );
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.income,
        amountCents: 500000,
        categoryId: 'salary',
        note: 'monthly salary',
        expression: '5000',
        occurredAt: at(20),
      );
    });

    test('by type', () async {
      final s = await repo.load(monthKey: thisMonth, filter: const EntryFilter(type: EntryType.income));
      expect(s.entries, hasLength(1));
      expect(s.entries.single.type, EntryType.income);
    });

    test('by category', () async {
      final s = await repo.load(monthKey: thisMonth, filter: const EntryFilter(categoryId: 'food'));
      expect(s.entries.single.note, 'lunch with team');
    });

    test('by note text, case-insensitively', () async {
      final s = await repo.load(monthKey: thisMonth, filter: const EntryFilter(query: 'SALARY'));
      expect(s.entries, hasLength(1));
    });

    test('by category name, not just id', () async {
      final s = await repo.load(monthKey: thisMonth, filter: const EntryFilter(query: 'food'));
      expect(s.entries, hasLength(1));
    });

    test('by date range', () async {
      final s = await repo.load(
        monthKey: thisMonth,
        filter: EntryFilter(fromMs: at(1), toMs: at(10)),
      );
      expect(s.entries, hasLength(1));
      expect(s.entries.single.note, 'lunch with team');
    });

    test('an empty filter changes nothing', () async {
      final s = await repo.load(monthKey: thisMonth, filter: const EntryFilter());
      expect(s.entries, hasLength(2));
    });
  });

  group('monthly chart', () {
    test('always six slots, including quiet months', () async {
      await add(EntryType.expense, 100, when: at(3, monthOffset: -1));
      final s = await repo.load(monthKey: thisMonth);
      expect(s.monthly, hasLength(6));
      expect(
        s.monthly.keys.toList()..sort(),
        List.generate(6, (i) => monthKeyFor(i - 5)),
      );
      expect(s.monthly[monthKeyFor(-1)]!.expense, 100);
      expect(s.monthly[thisMonth]!.expense, 0);
      expect(s.monthly[thisMonth]!.income, 0);
    });

    test('income and expense are kept apart', () async {
      await add(EntryType.income, 500, when: at(3));
      await add(EntryType.expense, 200, when: at(4));
      final s = await repo.load(monthKey: thisMonth);
      expect(s.monthly[thisMonth]!.income, 500);
      expect(s.monthly[thisMonth]!.expense, 200);
    });
  });

  group('spend by category', () {
    test('groups expenses for the shown month only', () async {
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 1000,
        categoryId: 'food',
        occurredAt: at(2),
      );
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 500,
        categoryId: 'food',
        occurredAt: at(3),
      );
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 999,
        categoryId: 'transport',
        occurredAt: at(3, monthOffset: 1),
      );
      final s = await repo.load(monthKey: thisMonth);
      expect(s.spendByCategory['food'], 1500);
      expect(s.spendByCategory['transport'], isNull);
    });

    test('an uncategorised expense counts as Other', () async {
      await repo.addEntry(
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 700,
        occurredAt: at(9),
      );
      final s = await repo.load(monthKey: thisMonth);
      expect(s.spendByCategory['other'], 700);
    });
  });

  group('upsert (the door a synced row comes through)', () {
    test('the same id twice leaves one row with the newer values', () async {
      const id = 'sh1-11';
      await repo.upsertEntry(LedgerEntry(
        id: id,
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 100,
        note: 'first',
        occurredAt: at(1),
      ));
      await repo.upsertEntry(LedgerEntry(
        id: id,
        groupId: groupId,
        type: EntryType.expense,
        amountCents: 300,
        note: 'second',
        occurredAt: at(1),
      ));
      final s = await repo.load(monthKey: thisMonth);
      expect(s.entries, hasLength(1));
      expect(s.entries.single.note, 'second');
      expect(s.entries.single.amountCents, 300);
    });

    test('a tombstone upserted from the server hides the row', () async {
      const id = 'sh1-12';
      await repo.upsertEntry(LedgerEntry(
        id: id,
        groupId: groupId,
        type: EntryType.income,
        amountCents: 100,
        occurredAt: at(1),
      ));
      await repo.upsertEntry(LedgerEntry(
        id: id,
        groupId: groupId,
        type: EntryType.income,
        amountCents: 100,
        occurredAt: at(1),
        deletedAt: at(2),
      ));
      expect((await repo.load(monthKey: thisMonth)).entries, isEmpty);
    });
  });

  group('notifications', () {
    test('a write fires changes', () async {
      final seen = <void>[];
      final sub = repo.changes.listen(seen.add);
      await add(EntryType.income, 100);
      await Future<void>.delayed(Duration.zero);
      expect(seen, isNotEmpty);
      await sub.cancel();
    });
  });
}
