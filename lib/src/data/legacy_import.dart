// Import the old Kotlin app's Room database, once.
//
// The old app had three bugs this import exists to undo: it autosaved
// "Not saved" and "Not completed" rows into `global_history` on every keystroke,
// it wrote one signed `amount` instead of a typed entry, and it had no notion of
// an expense vs income. Rows are typed here from the sign, zero rows and junk
// history rows are counted rather than imported, and nothing crashes: a missing
// or corrupt legacy database returns `ran: false`.
import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db.dart';
import 'ledger_repository.dart';
import 'models.dart';

class LegacyImportReport {
  final int groups;
  final int entries;
  final int skippedJunk;
  final bool ran;
  final String? note;
  const LegacyImportReport({
    this.groups = 0,
    this.entries = 0,
    this.skippedJunk = 0,
    this.ran = false,
    this.note,
  });

  @override
  String toString() =>
      'LegacyImportReport(ran: $ran, groups: $groups, entries: $entries, '
      'skippedJunk: $skippedJunk${note == null ? '' : ', note: $note'})';
}

class LegacyImport {
  LegacyImport._();

  static const String flagKey = 'legacy_import_v1';

  /// Android only: the old app's private database, next to ours.
  static const String androidPath =
      '/data/data/com.aistudio.ledgercalc.xmkzpl/databases/calculator-db';

  /// The path this platform would import from, empty when there is none.
  static String get defaultPath => Platform.isAndroid ? androidPath : '';

  /// Idempotent via `setting` key `legacy_import_v1`. Safe to call on start.
  ///
  /// [repo] defaults to the open app database and [pathOverride] exists so a
  /// test can point at a fixture file instead of a device.
  static Future<LegacyImportReport> runIfNeeded({
    LedgerRepository? repo,
    String? pathOverride,
  }) async {
    final r = repo ?? LedgerRepository(Db.instance);
    if (await r.setting(flagKey, '') == 'done') {
      return const LegacyImportReport(ran: false, note: 'already imported');
    }
    final path = pathOverride ?? defaultPath;
    if (path.isEmpty || !File(path).existsSync()) {
      // Nothing to import. Mark it so every launch does not look again.
      await r.setSetting(flagKey, 'done');
      return const LegacyImportReport(ran: false, note: 'no legacy database');
    }
    try {
      // A file that is not SQLite at all must be reported, not half-read: an
      // empty "successful" import would hide the user's real data.
      if (!_looksLikeSqlite(path)) {
        await r.setSetting(flagKey, 'done');
        return const LegacyImportReport(ran: false, note: 'not a SQLite database');
      }
      return await _import(r, path);
    } catch (e) {
      await r.setSetting(flagKey, 'done');
      return LegacyImportReport(ran: false, note: 'unreadable: $e');
    }
  }

  static Future<LegacyImportReport> _import(LedgerRepository repo, String path) async {
    sqfliteFfiInit();
    final legacy = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(readOnly: true),
    );
    try {
      await repo.seedIfEmpty();
      final before = await repo.load();
      final byName = <String, String>{for (final g in before.groups) g.name: g.id};
      final legacyGroupIds = <int, String>{};
      var importedGroups = 0;

      for (final row in await _safeQuery(
        legacy,
        'SELECT id, name, color, timestamp FROM ledger_group ORDER BY timestamp ASC',
      )) {
        final legacyId = _asInt(row['id']);
        final name = (row['name'] as String?)?.trim() ?? '';
        if (legacyId == null || name.isEmpty) continue;
        final existing = byName[name];
        if (existing != null) {
          legacyGroupIds[legacyId] = existing;
          continue;
        }
        final created = await repo.createGroup(name, colorHex: _asColor(row['color']));
        legacyGroupIds[legacyId] = created.id;
        byName[name] = created.id;
        importedGroups++;
      }

      if (legacyGroupIds.isEmpty) {
        // "Personal" exists from the seed; entries without a group land there.
        for (final g in before.groups) {
          if (g.name == 'Personal') {
            legacyGroupIds[-1] = g.id;
            break;
          }
        }
      }
      final fallbackGroup = legacyGroupIds[-1] ??
          (legacyGroupIds.isNotEmpty ? legacyGroupIds.values.first : before.groups.first.id);

      var importedEntries = 0;
      var skipped = 0;

      for (final row in await _safeQuery(
        legacy,
        'SELECT groupId, amount, label, expression, timestamp FROM transaction_entry '
            'ORDER BY timestamp ASC',
      )) {
        final amount = _asDouble(row['amount']);
        if (amount == null || amount == 0) {
          // The old app wrote 0 rows for half-finished input.
          skipped++;
          continue;
        }
        final groupId = legacyGroupIds[_asInt(row['groupId'])] ?? fallbackGroup;
        await repo.addEntry(
          groupId: groupId,
          type: amount > 0 ? EntryType.income : EntryType.expense,
          amountCents: (amount.abs() * 100).round(),
          note: (row['label'] as String?) ?? '',
          expression: (row['expression'] as String?) ?? '',
          occurredAt: _asInt(row['timestamp']) ?? DateTime.now().millisecondsSinceEpoch,
        );
        importedEntries++;
      }

      // Calculator history: junk autosave rows are counted, not imported.
      for (final row in await _safeQuery(
        legacy,
        'SELECT expression, result, note, timestamp FROM global_history ORDER BY timestamp ASC',
      )) {
        final note = (row['note'] as String?) ?? '';
        if (note == 'Not saved' || note == 'Not completed') {
          skipped++;
          continue;
        }
        final result = _asDouble(row['result']);
        final expr = (row['expression'] as String?) ?? '';
        if (result == null || expr.isEmpty) {
          skipped++;
          continue;
        }
        final at = _asInt(row['timestamp']) ?? DateTime.now().millisecondsSinceEpoch;
        await repo.tapePushAt(expr, (result * 100).round(), at);
      }

      await repo.setSetting(flagKey, 'done');
      return LegacyImportReport(
        groups: importedGroups,
        entries: importedEntries,
        skippedJunk: skipped,
        ran: true,
      );
    } finally {
      await legacy.close();
    }
  }

  /// A SQLite database starts with the bytes "SQLite format 3\0". Checking them
  /// costs one read and turns a confusing half-import into one clear sentence.
  static bool _looksLikeSqlite(String path) {
    try {
      final head = File(path).openSync()..setPositionSync(0);
      final bytes = head.readSync(16);
      head.closeSync();
      if (bytes.length < 16) return false;
      const magic = 'SQLite format 3\u0000';
      for (var i = 0; i < 16; i++) {
        if (bytes[i] != magic.codeUnitAt(i)) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// A table the old app never created must not abort the whole import.
  static Future<List<Map<String, Object?>>> _safeQuery(Database db, String sql) async {
    try {
      return await db.rawQuery(sql);
    } catch (_) {
      return const [];
    }
  }

  static int? _asInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '');
  }

  static double? _asDouble(Object? v) {
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '');
  }

  /// Room stored colours as unsigned longs; anything unreadable keeps our default.
  static int _asColor(Object? v) {
    final n = _asInt(v);
    if (n == null || n == 0) return 0xFF7C5CFF;
    return n <= 0xFFFFFF ? (0xFF000000 | n) : n;
  }
}
