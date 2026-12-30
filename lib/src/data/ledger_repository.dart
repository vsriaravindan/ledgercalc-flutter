// The ledger's data access. All money is integer cents; all aggregation is
// done here so the UI never has to sum signed numbers.
import 'dart:async';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../domain/category.dart';
import 'backup.dart';
import 'models.dart';
import 'notice.dart';

class LedgerRepository {
  LedgerRepository(this._db);

  final Database _db;
  final _controller = StreamController<void>.broadcast();

  /// Fires after every write, so a screen can reload without polling.
  Stream<void> get changes => _controller.stream;

  void _changed() {
    if (!_controller.isClosed) _controller.add(null);
  }

  final _rng = Random.secure();

  /// A uuid v4-shaped id. Written by hand so the data layer needs no extra
  /// dependency; the shape matters only for sorting and de-duplication.
  String _newId() {
    final b = List<int>.generate(16, (_) => _rng.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String hex(int from, int to) =>
        b.sublist(from, to).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  static int monthKeyOf(DateTime d) => d.year * 100 + d.month;

  /// Sentinel month key: load every entry in the ledger, not one month.
  ///
  /// The UI never has to pass a magic number — `LedgerStore.allMonths` maps
  /// onto this — but it is public so a caller that only has a repository can
  /// ask for the combined view the same way the screen does.
  static const int kAllMonths = -1;

  static int _monthKeyOfMs(int ms) =>
      monthKeyOf(DateTime.fromMillisecondsSinceEpoch(ms));

  // ---------------------------------------------------------------- seeding

  /// One "Personal" group, no demo entries. Idempotent.
  Future<void> seedIfEmpty() async {
    final n = Sqflite.firstIntValue(
          await _db.rawQuery('SELECT COUNT(*) FROM ledger_group'),
        ) ??
        0;
    if (n == 0) await createGroup('Personal');
  }

  // ------------------------------------------------------------------ load

  /// [allMonths] true is the "All months" view: every entry the ledger holds is
  /// listed and totalled, and no month is singled out. Budgets are left empty
  /// there on purpose — a budget is a limit for one month, so comparing it with
  /// a multi-month total would show a ring at 500% that means nothing.
  Future<LedgerSnapshot> load({
    String? groupId,
    EntryFilter filter = const EntryFilter(),
    int? monthKey,
    bool? allMonths,
  }) async {
    // Two ways in, one meaning: the sentinel key a repository-only caller uses,
    // and the named flag the store uses. Neither is a separate code path.
    final everyMonth = allMonths ?? (monthKey == kAllMonths);
    final groupsRaw = await _db.query(
      'ledger_group',
      orderBy: 'sort_order ASC, created_at ASC',
    );
    // The sentinel is not a real month: the six-month chart and the "no month
    // chosen" default both still need a concrete anchor.
    final key = (monthKey == null || monthKey == kAllMonths)
        ? monthKeyOf(DateTime.now())
        : monthKey;
    final tape = await _tape(200);

    if (groupsRaw.isEmpty) {
      return LedgerSnapshot(groups: const [], tape: tape);
    }
    final groups = groupsRaw.map(_toGroup).toList();
    final active = groups.firstWhere(
      (g) => g.id == groupId,
      orElse: () => groups.first,
    );

    // Everything the ledger needs for the active group in one read, then split
    // by month/monthly chart in memory. Catalogs are small by design.
    final allRows = await _db.query(
      'ledger_entry',
      where: 'group_id = ? AND deleted_at IS NULL',
      whereArgs: [active.id],
      orderBy: 'occurred_at DESC, id DESC',
    );
    final all = allRows.map(_toEntry).toList();

    var income = 0;
    var expense = 0;
    final byCategory = <String, int>{};
    for (final e in all) {
      if (!everyMonth && _monthKeyOfMs(e.occurredAt) != key) continue;
      if (e.type == EntryType.income) {
        income += e.amountCents;
      } else {
        expense += e.amountCents;
        final cid = e.categoryId ?? Categories.fallback.id;
        byCategory[cid] = (byCategory[cid] ?? 0) + e.amountCents;
      }
    }

    // Six slots ending at the shown month, zeros included, oldest first.
    final monthly = <int, ({int income, int expense})>{};
    final y = key ~/ 100;
    final m = key % 100;
    for (var back = 5; back >= 0; back--) {
      final d = DateTime(y, m - back);
      monthly[monthKeyOf(d)] = (income: 0, expense: 0);
    }
    for (final e in all) {
      final k = _monthKeyOfMs(e.occurredAt);
      final slot = monthly[k];
      if (slot == null) continue;
      monthly[k] = e.type == EntryType.income
          ? (income: slot.income + e.amountCents, expense: slot.expense)
          : (income: slot.income, expense: slot.expense + e.amountCents);
    }

    final budgets = everyMonth
        ? const <Budget>[]
        : (await _db.query(
            'budget',
            where: 'month_key = ?',
            whereArgs: [key],
            orderBy: 'created_at ASC',
          ))
            .map(_toBudget)
            .toList();

    final upcoming = all
        .where((e) => e.recurrence != Recurrence.none)
        .toList()
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));

    // The list is the shown month, so the month chips mean something: the
    // totals, the chart and the rows always describe the same period. "All
    // months" is the one view where the period is the whole ledger.
    final entries = all
        .where((e) =>
            (everyMonth || _monthKeyOfMs(e.occurredAt) == key) &&
            _matches(e, filter))
        .toList();

    return LedgerSnapshot(
      groups: groups,
      activeGroup: active,
      entries: entries,
      upcomingRecurring: upcoming.take(12).toList(),
      budgets: budgets,
      incomeCents: income,
      expenseCents: expense,
      spendByCategory: byCategory,
      monthly: monthly,
      tape: tape,
    );
  }

  bool _matches(LedgerEntry e, EntryFilter f) {
    if (f.type != null && e.type != f.type) return false;
    if (f.categoryId != null && e.categoryId != f.categoryId) return false;
    if (f.fromMs != null && e.occurredAt < f.fromMs!) return false;
    if (f.toMs != null && e.occurredAt > f.toMs!) return false;
    final q = f.query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final cat = Categories.byId(e.categoryId ?? '')?.name ?? '';
    final amount = (e.amountCents ~/ 100).toString();
    final hay = '${e.note} ${e.expression} $cat $amount'.toLowerCase();
    return hay.contains(q);
  }

  Future<List<CalcTapeItem>> _tape(int limit) async {
    final rows = await _db.query('calc_tape', orderBy: 'at DESC, rowid DESC', limit: limit);
    return rows.map(_toTape).toList();
  }

  // ---------------------------------------------------------------- groups

  Future<LedgerGroup> createGroup(String name, {int colorHex = 0xFF7C5CFF}) async {
    final clean = name.trim();
    final id = _newId();
    final g = LedgerGroup(
      id: id,
      name: clean.isEmpty ? 'Untitled' : clean,
      colorHex: colorHex,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      sortOrder: await _nextGroupOrder(),
    );
    await _db.insert('ledger_group', {
      'id': g.id,
      'name': g.name,
      'color_hex': g.colorHex,
      'created_at': g.createdAt,
      'share_code': null,
      'sort_order': g.sortOrder,
    });
    _changed();
    return g;
  }

  Future<int> _nextGroupOrder() async {
    final r = await _db.rawQuery('SELECT MAX(sort_order) AS m FROM ledger_group');
    final m = r.first['m'];
    return (m is int ? m : 0) + 1;
  }

  Future<void> renameGroup(String id, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    await _db.update('ledger_group', {'name': clean}, where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  Future<void> setGroupShareCode(String id, String? code) async {
    await _db.update('ledger_group', {'share_code': code}, where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  /// Deletes the group and every entry in it. Budgets are month-wide records,
  /// not group records, so they are left alone.
  Future<void> deleteGroup(String id) async {
    await _db.transaction((txn) async {
      await txn.delete('ledger_entry', where: 'group_id = ?', whereArgs: [id]);
      // The notices belong to the deleted ledger, so they go with it.
      //
      // A shared ledger's notices name what the other phone did to *that*
      // ledger's entries. Leaving them behind kept them in the unseen count, so
      // the badge advertised changes to a ledger the owner had just deleted and
      // tapping one opened nothing. Nothing else references a notice, and ids
      // are UUIDs, so no later ledger can inherit one.
      await txn.delete('sync_notice', where: 'group_id = ?', whereArgs: [id]);
      await txn.delete('ledger_group', where: 'id = ?', whereArgs: [id]);
    });
    _changed();
  }

  // --------------------------------------------------------------- entries

  Future<LedgerEntry> addEntry({
    required String groupId,
    required EntryType type,
    required int amountCents,
    String? categoryId,
    String note = '',
    String expression = '',
    int? occurredAt,
    Recurrence recurrence = Recurrence.none,
  }) async {
    // The store's contract is a positive magnitude plus a type. A caller that
    // passes a signed number keeps the type it declared and loses only the
    // sign: silently flipping an expense into an income would hide the bug.
    final cents = amountCents.abs();
    final e = LedgerEntry(
      id: _newId(),
      groupId: groupId,
      type: type,
      amountCents: cents,
      categoryId: categoryId,
      note: note,
      expression: expression,
      occurredAt: occurredAt ?? DateTime.now().millisecondsSinceEpoch,
      recurrence: recurrence,
    );
    await _db.insert('ledger_entry', _entryRow(e));
    _changed();
    return e;
  }

  Future<void> updateEntry(LedgerEntry e) async {
    await _db.update(
      'ledger_entry',
      {
        'group_id': e.groupId,
        'type': e.type.name,
        'amount_cents': e.amountCents.abs(),
        'category_id': e.categoryId,
        'note': e.note,
        'expression': e.expression,
        'occurred_at': e.occurredAt,
        'recurrence': e.recurrence.name,
        'deleted_at': e.deletedAt,
        'sync_key': e.syncKey,
      },
      where: 'id = ?',
      whereArgs: [e.id],
    );
    _changed();
  }

  /// Insert-or-replace by id. This is the door a synced row comes in through:
  /// pulling the same server row twice must edit one local row, not add another.
  Future<void> upsertEntry(LedgerEntry e) async {
    await _db.insert(
      'ledger_entry',
      _entryRow(e),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _changed();
  }

  Map<String, Object?> _entryRow(LedgerEntry e) => {
        'id': e.id,
        'group_id': e.groupId,
        'type': e.type.name,
        'amount_cents': e.amountCents.abs(),
        'category_id': e.categoryId,
        'note': e.note,
        'expression': e.expression,
        'occurred_at': e.occurredAt,
        'recurrence': e.recurrence.name,
        'deleted_at': e.deletedAt,
        'sync_key': e.syncKey,
      };

  Future<LedgerEntry?> entryById(String id) async {
    final rows = await _db.query('ledger_entry', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : _toEntry(rows.first);
  }

  /// Removes one row outright. Used only to clean up a duplicate local copy
  /// left behind by an older build; normal deletes are soft tombstones so undo
  /// and sync still work.
  Future<void> removeEntry(String id) async {
    await _db.delete('ledger_entry', where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  Future<void> softDelete(String id) async {
    await _db.update(
      'ledger_entry',
      {'deleted_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
    );
    _changed();
  }

  Future<void> restore(String id) async {
    await _db.update('ledger_entry', {'deleted_at': null}, where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  /// Purges tombstones older than [ms]. Returns how many rows went.
  Future<int> hardDeleteOlderThan(int ms) async {
    final n = await _db.delete(
      'ledger_entry',
      where: 'deleted_at IS NOT NULL AND deleted_at < ?',
      whereArgs: [ms],
    );
    if (n > 0) _changed();
    return n;
  }

  // --------------------------------------------------------------- budgets

  /// One budget per (month, category); `null` category is the whole month.
  Future<void> setBudget({
    String? categoryId,
    required int limitCents,
    required int monthKey,
  }) async {
    final existing = await _db.query(
      'budget',
      where: 'month_key = ? AND ${categoryId == null ? 'category_id IS NULL' : 'category_id = ?'}',
      whereArgs: categoryId == null ? [monthKey] : [monthKey, categoryId],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      await _db.update(
        'budget',
        {'limit_cents': limitCents.abs()},
        where: 'id = ?',
        whereArgs: [existing.first['id']],
      );
    } else {
      await _db.insert('budget', {
        'id': _newId(),
        'category_id': categoryId,
        'limit_cents': limitCents.abs(),
        'month_key': monthKey,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
    }
    _changed();
  }

  Future<void> removeBudget(String id) async {
    await _db.delete('budget', where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  // ------------------------------------------------------------------ tape

  /// Newest 200 kept. One row per '=' press, and no ledger entry is implied.
  Future<CalcTapeItem> tapePush(String expression, int resultCents) =>
      tapePushAt(expression, resultCents, DateTime.now().millisecondsSinceEpoch);

  /// [tapePush] with the time the row was actually typed, which an imported
  /// history row needs so the tape reads in the order it was written.
  Future<CalcTapeItem> tapePushAt(String expression, int resultCents, int at) async {
    final item = CalcTapeItem(
      id: _newId(),
      expression: expression,
      resultCents: resultCents,
      at: at,
    );
    await _db.transaction((txn) async {
      await txn.insert('calc_tape', {
        'id': item.id,
        'expression': item.expression,
        'result_cents': item.resultCents,
        'at': item.at,
      });
      await txn.rawDelete(
        'DELETE FROM calc_tape WHERE id NOT IN '
        '(SELECT id FROM calc_tape ORDER BY at DESC, rowid DESC LIMIT 200)',
      );
    });
    _changed();
    return item;
  }

  Future<void> tapeClear() async {
    await _db.delete('calc_tape');
    _changed();
  }

  // ------------------------------------------------------------- recurring

  /// Posts one copy of each due recurring entry. Idempotent per period: the
  /// last period posted for an entry is stored in `setting` as
  /// `recur:<id>` = yyyymmdd, so calling twice in a day writes nothing new.
  Future<List<LedgerEntry>> postDueRecurring({int? now}) async {
    final ts = now ?? DateTime.now().millisecondsSinceEpoch;
    final today = DateTime.fromMillisecondsSinceEpoch(ts);
    final rows = await _db.query(
      'ledger_entry',
      where: "recurrence != 'none' AND deleted_at IS NULL",
    );
    final posted = <LedgerEntry>[];
    for (final row in rows) {
      final e = _toEntry(row);
      final anchor = DateTime.fromMillisecondsSinceEpoch(e.occurredAt);
      final period = _periodOf(anchor, e.recurrence, today);
      if (period == null) continue;
      final key = 'recur:${e.id}';
      final last = await setting(key, '');
      final stamp = _stamp(period);
      if (last.compareTo(stamp) >= 0) continue;

      // The template's own row is the occurrence for its anchor period: the
      // week/month/year it sits in already has the entry. Record that period
      // as covered and skip posting a copy of the entry that started the
      // series; only later periods post.
      if (stamp == _stamp(anchor)) {
        await setSetting(key, stamp);
        continue;
      }

      // The copy lands on the period's date, keeping the original time of day.
      final due = DateTime(period.year, period.month, period.day,
          anchor.hour, anchor.minute, anchor.second);
      // Never post a period that has not arrived yet.
      if (due.isAfter(today)) continue;

      final copy = await addEntry(
        groupId: e.groupId,
        type: e.type,
        amountCents: e.amountCents,
        categoryId: e.categoryId,
        note: e.note,
        expression: e.expression,
        occurredAt: due.millisecondsSinceEpoch,
        recurrence: Recurrence.none,
      );
      await setSetting(key, stamp);
      posted.add(copy);
    }
    return posted;
  }

  /// The most recent occurrence of [r] at or before [today], or null when the
  /// series has not started and nothing is due.
  DateTime? _periodOf(DateTime anchor, Recurrence r, DateTime today) {
    if (anchor.isAfter(today)) return null;
    switch (r) {
      case Recurrence.none:
        return null;
      case Recurrence.weekly:
        final days = today.difference(anchor).inDays;
        return today.subtract(Duration(days: days % 7));
      case Recurrence.monthly:
        // Step whole months from the anchor; keep the day when the month has it.
        var y = today.year;
        var m = today.month;
        while (true) {
          final d = DateTime(y, m, min(anchor.day, _daysIn(y, m)), anchor.hour,
              anchor.minute, anchor.second);
          if (!d.isAfter(today)) return d;
          m--;
          if (m == 0) {
            m = 12;
            y--;
          }
          if (y < anchor.year - 1) return null;
        }
      case Recurrence.yearly:
        final d = DateTime(today.year, anchor.month,
            min(anchor.day, _daysIn(today.year, anchor.month)), anchor.hour,
            anchor.minute, anchor.second);
        return d.isAfter(today)
            ? DateTime(today.year - 1, anchor.month,
                min(anchor.day, _daysIn(today.year - 1, anchor.month)))
            : d;
    }
  }

  static int _daysIn(int y, int m) => DateTime(y, m + 1, 0).day;

  static String _stamp(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  // -------------------------------------------------------------- settings

  Future<String> setting(String key, String fallback) async {
    final r = await _db.query('setting', where: 'key = ?', whereArgs: [key], limit: 1);
    return r.isEmpty ? fallback : (r.first['value'] as String? ?? fallback);
  }

  Future<void> setSetting(String key, String value) async {
    await setSettingQuiet(key, value);
    _changed();
  }

  /// Same write as [setSetting] but without announcing it.
  ///
  /// The store persists which ledger is open from inside [LedgerRepository.changes]
  /// listener, so a notifying write there would re-enter refresh() forever.
  Future<void> setSettingQuiet(String key, String value) async {
    await _db.insert(
      'setting',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // --------------------------------------------------------------- notices

  /// Records what the other phone did, so it is never silent here.
  ///
  /// Throws nothing and returns whether it was new: a notice is a side effect of
  /// a pull, and losing one must never fail the pull that carried the row.
  Future<bool> addNotice(SyncNotice n) async {
    try {
      await _db.insert(
        'sync_notice',
        n.toRow(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    } catch (_) {
      return false;
    }
    _changed();
    return true;
  }

  /// Newest first. [unseenOnly] is what the bell and the opening banner use.
  Future<List<SyncNotice>> notices({
    String? groupId,
    bool unseenOnly = false,
    int limit = 100,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (groupId != null) {
      where.add('group_id = ?');
      args.add(groupId);
    }
    if (unseenOnly) where.add('seen_at IS NULL');
    final rows = await _db.query(
      'sync_notice',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'at DESC, id DESC',
      limit: limit,
    );
    return rows.map(SyncNotice.fromRow).toList();
  }

  Future<int> unseenNoticeCount({String? groupId}) async {
    final n = Sqflite.firstIntValue(await _db.rawQuery(
      groupId == null
          ? 'SELECT COUNT(*) FROM sync_notice WHERE seen_at IS NULL'
          : 'SELECT COUNT(*) FROM sync_notice WHERE seen_at IS NULL AND group_id = ?',
      groupId == null ? null : [groupId],
    ));
    return n ?? 0;
  }

  /// Every alert still kept, read or not. The header badge is driven by this
  /// count so reading an alert does not make its symbol vanish; only deleting
  /// it does.
  Future<int> noticeCount({String? groupId}) async {
    final n = Sqflite.firstIntValue(await _db.rawQuery(
      groupId == null
          ? 'SELECT COUNT(*) FROM sync_notice'
          : 'SELECT COUNT(*) FROM sync_notice WHERE group_id = ?',
      groupId == null ? null : [groupId],
    ));
    return n ?? 0;
  }

  /// Deletes one alert the person chose to dismiss.
  Future<void> deleteNotice(String id) async {
    await _db.delete('sync_notice', where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  /// Deletes every alert, or just the alerts of one ledger.
  Future<void> clearNotices({String? groupId}) async {
    await _db.delete(
      'sync_notice',
      where: groupId == null ? null : 'group_id = ?',
      whereArgs: groupId == null ? null : [groupId],
    );
    _changed();
  }

  Future<void> markNoticesSeen(List<String> ids) async {
    if (ids.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.update(
      'sync_notice',
      {'seen_at': now},
      where: 'id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids,
    );
    _changed();
  }

  Future<void> markAllNoticesSeen({String? groupId}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.update(
      'sync_notice',
      {'seen_at': now},
      where: groupId == null ? 'seen_at IS NULL' : 'seen_at IS NULL AND group_id = ?',
      whereArgs: groupId == null ? null : [groupId],
    );
    _changed();
  }

  /// Dismisses the notices for one entry, used when the person opens the row.
  Future<void> markEntryNoticesSeen(String entryLocalId) async {
    if (entryLocalId.isEmpty) return;
    await _db.update(
      'sync_notice',
      {'seen_at': DateTime.now().millisecondsSinceEpoch},
      where: 'entry_local_id = ? AND seen_at IS NULL',
      whereArgs: [entryLocalId],
    );
    _changed();
  }

  /// Purges notices older than [ms]. Returns how many went.
  Future<int> deleteNoticesOlderThan(int ms) async {
    final n = await _db.delete(
      'sync_notice',
      where: 'at < ?',
      whereArgs: [ms],
    );
    if (n > 0) _changed();
    return n;
  }

  /// Drops one setting row. Used when a ledger stops sharing and its local
  /// folder/code mapping must disappear so it reads as Private and no longer
  /// syncs.
  Future<void> deleteSetting(String key) async {
    await _db.delete('setting', where: 'key = ?', whereArgs: [key]);
  }

  /// Every entry id in a ledger, tombstones included, so stopping sharing can
  /// clear the per-entry server mappings that belonged to that folder.
  Future<List<String>> entryIdsForGroup(String groupId) async {
    final rows = await _db.query(
      'ledger_entry',
      columns: ['id'],
      where: 'group_id = ?',
      whereArgs: [groupId],
    );
    return rows.map((r) => r['id'] as String).toList();
  }

  /// Setting keys beginning with [prefix], so the sync layer can map a derived
  /// integer id back to the local entry that owns it without keeping an index.
  Future<List<String>> settingKeysStartingWith(String prefix) async {
    final rows = await _db.query(
      'setting',
      columns: ['key'],
      where: "key LIKE ? ESCAPE '\\'",
      whereArgs: ['${prefix.replaceAll('%', r'\%').replaceAll('_', r'\_')}%'],
    );
    return rows.map((r) => (r['key'] as String?) ?? '').where((k) => k.isNotEmpty).toList();
  }

  // --------------------------------------------------------------- backup

  /// Everything in the database, as a document that serialises to JSON.
  ///
  /// Deliberately read-only and all-or-nothing: a backup that quietly skipped a
  /// table would be worse than no backup, because the person would believe it.
  Future<BackupDocument> createBackup({int? now}) async {
    final groupRows = await _db.query('ledger_group', orderBy: 'sort_order ASC, created_at ASC');
    final entryRows = await _db.query('ledger_entry', orderBy: 'occurred_at ASC');
    final tapeRows = await _db.query('calc_tape', orderBy: 'at DESC, rowid DESC');
    final budgetRows = await _db.query('budget', orderBy: 'month_key ASC');

    final settings = <String, String>{};
    for (final key in BackupDocument.carryableSettings) {
      final v = await setting(key, '');
      if (v.isNotEmpty) settings[key] = v;
    }

    return BackupDocument(
      schema: kBackupSchema,
      exportedAt: now ?? DateTime.now().millisecondsSinceEpoch,
      groups: [
        for (final g in groupRows.map(_toGroup))
          BackupGroup(
            id: g.id,
            name: g.name,
            colorHex: g.colorHex,
            createdAt: g.createdAt,
            shareCode: g.shareCode,
            sortOrder: g.sortOrder,
          ),
      ],
      entries: [
        for (final e in entryRows.map(_toEntry))
          BackupEntry(
            id: e.id,
            groupId: e.groupId,
            type: e.type.name,
            amountCents: e.amountCents,
            categoryId: e.categoryId,
            note: e.note,
            expression: e.expression,
            occurredAt: e.occurredAt,
            recurrence: e.recurrence.name,
            deletedAt: e.deletedAt,
            syncKey: e.syncKey,
          ),
      ],
      tape: [
        for (final t in tapeRows.map(_toTape))
          BackupTapeRow(expression: t.expression, resultCents: t.resultCents, at: t.at),
      ],
      budgets: [
        for (final b in budgetRows.map(_toBudget))
          BackupBudget(
            id: b.id,
            categoryId: b.categoryId,
            limitCents: b.limitCents,
            monthKey: b.monthKey,
          ),
      ],
      settings: settings,
      shares: await _sharesForBackup(groupRows.map(_toGroup).toList()),
    );
  }

  /// The server folder behind each shared ledger, so a restore onto a new phone
  /// keeps the ledger shared instead of private.
  ///
  /// Read from the same settings table the sync layer writes: `sharefolder:` is
  /// the folder id and `sharecode:` the code it answers to. The key-name prefix
  /// lives here rather than being imported from the sync layer because the data
  /// half must not depend on the network half — a mismatch shows up as a ledger
  /// that restores private, and `backup_share_test.dart` fails on it.
  Future<List<BackupShare>> _sharesForBackup(List<LedgerGroup> groups) async {
    const folderPrefix = 'sharefolder:';
    const codePrefix = 'sharecode:';
    final out = <BackupShare>[];
    for (final g in groups) {
      final rawFolder = await setting('$folderPrefix${g.id}', '');
      final folderId = int.tryParse(rawFolder);
      if (folderId == null || folderId <= 0) continue;
      final code = await setting('$codePrefix${g.id}', '');
      if (!RegExp(r'^\d{6}$').hasMatch(code)) continue;
      out.add(BackupShare(groupId: g.id, folderId: folderId, code: code));
    }
    return out;
  }

  /// Writes a parsed backup into the database in one transaction.
  ///
  /// [replace] true means the ledger is emptied first — a restore onto a fresh
  /// install. False merges: rows with an id already present are overwritten, so
  /// restoring the same file twice cannot double the ledger. Anything that would
  /// break a constraint (a zero amount, an entry pointing at a ledger that is not
  /// in the file) is repaired or skipped rather than aborting the whole restore.
  Future<RestoreOutcome> restoreBackup(
    BackupDocument doc, {
    bool replace = false,
  }) async {
    var groupsWritten = 0;
    var entriesWritten = 0;
    var budgetsWritten = 0;
    var tapeWritten = 0;

    // Entries that name a ledger missing from the file land in the first restored
    // ledger, so a hand-edited backup never produces invisible rows.
    final ids = <String>{for (final g in doc.groups) g.id};

    await _db.transaction((txn) async {
      if (replace) {
        await txn.delete('ledger_entry');
        await txn.delete('ledger_group');
        await txn.delete('budget');
        await txn.delete('calc_tape');
      }

      for (final g in doc.groups) {
        await txn.insert(
          'ledger_group',
          {
            'id': g.id,
            'name': g.name,
            'color_hex': g.colorHex,
            'created_at': g.createdAt == 0
                ? DateTime.now().millisecondsSinceEpoch
                : g.createdAt,
            'share_code': g.shareCode,
            'sort_order': g.sortOrder,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        groupsWritten++;
      }

      var fallbackGroup = doc.groups.isEmpty ? null : doc.groups.first.id;
      if (doc.entries.isNotEmpty && fallbackGroup == null) {
        // A file with entries but no ledgers: give them one rather than lose them.
        fallbackGroup = _newId();
        await txn.insert(
          'ledger_group',
          {
            'id': fallbackGroup,
            'name': 'Restored',
            'color_hex': 0xFF7C5CFF,
            'created_at': DateTime.now().millisecondsSinceEpoch,
            'share_code': null,
            'sort_order': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        groupsWritten++;
      }

      for (final e in doc.entries) {
        // The table refuses a zero or negative amount, and a zero entry is not
        // something the person can act on, so it is skipped, not clamped.
        if (e.amountCents <= 0) continue;
        final groupId = ids.contains(e.groupId) ? e.groupId : fallbackGroup;
        if (groupId == null) continue;
        await txn.insert(
          'ledger_entry',
          {
            'id': e.id,
            'group_id': groupId,
            'type': e.type == 'income' ? 'income' : 'expense',
            'amount_cents': e.amountCents,
            'category_id': e.categoryId,
            'note': e.note,
            'expression': e.expression,
            'occurred_at': e.occurredAt == 0
                ? DateTime.now().millisecondsSinceEpoch
                : e.occurredAt,
            'recurrence': e.recurrence,
            'deleted_at': e.deletedAt,
            'sync_key': e.syncKey,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        entriesWritten++;
      }

      for (final b in doc.budgets) {
        final id = b.id ?? _newId();
        await txn.insert(
          'budget',
          {
            'id': id,
            'category_id': b.categoryId,
            'limit_cents': b.limitCents,
            'month_key': b.monthKey,
            'created_at': DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        budgetsWritten++;
      }

      for (final t in doc.tape) {
        if (t.expression.trim().isEmpty) continue;
        await txn.insert(
          'calc_tape',
          {
            'id': _newId(),
            'expression': t.expression,
            'result_cents': t.resultCents,
            'at': t.at == 0 ? DateTime.now().millisecondsSinceEpoch : t.at,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        tapeWritten++;
      }

      // Same cap the tape keeps in normal use.
      await txn.rawDelete(
        'DELETE FROM calc_tape WHERE id NOT IN '
        '(SELECT id FROM calc_tape ORDER BY at DESC, rowid DESC LIMIT 200)',
      );

      for (final entry in doc.settings.entries) {
        await txn.insert(
          'setting',
          {'key': entry.key, 'value': entry.value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      // The link to each shared ledger's server folder, so a restored ledger is
      // still shared: it can pull, and pressing Share reuses its folder instead
      // of opening a second one with a new code.
      if (replace) {
        // A wipe drops ledgers the file does not carry. Left behind, their
        // folder links would make a pull write entries into a group that no
        // longer exists.
        await txn.delete('setting', where: "key LIKE 'sharefolder:%'");
        await txn.delete('setting', where: "key LIKE 'sharecode:%'");
      }
      for (final share in doc.shares) {
        await txn.insert(
          'setting',
          {'key': 'sharefolder:${share.groupId}', 'value': '${share.folderId}'},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await txn.insert(
          'setting',
          {'key': 'sharecode:${share.groupId}', 'value': share.code},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        // The group row carries the code for the screen, which reads it there;
        // a share made through the sync layer alone never wrote that column, so
        // the restored ledger would show the code as missing.
        await txn.update(
          'ledger_group',
          {'share_code': share.code},
          where: 'id = ?',
          whereArgs: [share.groupId],
        );
      }
    });

    _changed();
    return RestoreOutcome(
      groups: groupsWritten,
      entries: entriesWritten,
      budgets: budgetsWritten,
      tape: tapeWritten,
      replaced: replace,
    );
  }

  // ---------------------------------------------------------------- mapping

  LedgerGroup _toGroup(Map<String, Object?> g) => LedgerGroup(
        id: g['id'] as String,
        name: (g['name'] as String?) ?? '',
        colorHex: (g['color_hex'] as int?) ?? 0xFF7C5CFF,
        createdAt: (g['created_at'] as int?) ?? 0,
        shareCode: g['share_code'] as String?,
        sortOrder: (g['sort_order'] as int?) ?? 0,
      );

  LedgerEntry _toEntry(Map<String, Object?> r) => LedgerEntry(
        id: r['id'] as String,
        groupId: (r['group_id'] as String?) ?? '',
        type: r['type'] == 'income' ? EntryType.income : EntryType.expense,
        amountCents: (r['amount_cents'] as int?) ?? 0,
        categoryId: r['category_id'] as String?,
        note: (r['note'] as String?) ?? '',
        expression: (r['expression'] as String?) ?? '',
        occurredAt: (r['occurred_at'] as int?) ?? 0,
        recurrence: Recurrence.values.firstWhere(
          (x) => x.name == (r['recurrence'] as String? ?? 'none'),
          orElse: () => Recurrence.none,
        ),
        deletedAt: r['deleted_at'] as int?,
        syncKey: r['sync_key'] as String?,
      );

  Budget _toBudget(Map<String, Object?> r) => Budget(
        id: r['id'] as String,
        categoryId: r['category_id'] as String?,
        limitCents: (r['limit_cents'] as int?) ?? 0,
        monthKey: (r['month_key'] as int?) ?? 0,
        createdAt: (r['created_at'] as int?) ?? 0,
      );

  CalcTapeItem _toTape(Map<String, Object?> r) => CalcTapeItem(
        id: r['id'] as String,
        expression: (r['expression'] as String?) ?? '',
        resultCents: (r['result_cents'] as int?) ?? 0,
        at: (r['at'] as int?) ?? 0,
      );

  Future<void> dispose() async {
    await _controller.close();
  }
}
