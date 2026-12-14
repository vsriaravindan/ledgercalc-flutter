// SQLite for both platforms: sqflite on Android, sqflite_common_ffi elsewhere.
//
// Schema v1 is frozen by the contract; `_create` is the only place tables are
// born, so a fresh install and an upgraded one always agree. Version 2 adds one
// table, `sync_notice`, through `_upgrade` as well, so an existing install does
// not need a reinstall to get it.
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show databaseFactorySqflitePlugin;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class Db {
  Db._();

  static const int schemaVersion = 2;
  static const String fileName = 'ledger_v1.db';

  /// Version 2 added `sync_notice`: the record of what the other phone did to a
  /// shared ledger (deleted, edited, restored), so a change made there is never
  /// silent on this device.
  static Future<void> _upgrade(Database db, int from, int to) async {
    if (from < 2) await createNoticeTable(db);
  }

  /// Shared by [_create] and [_upgrade], so a fresh install and an upgraded one
  /// end up with the same table.
  static Future<void> createNoticeTable(Database db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_notice(
      id TEXT PRIMARY KEY,
      group_id TEXT NOT NULL,
      kind TEXT NOT NULL,
      actor_name TEXT NOT NULL,
      entry_local_id TEXT NOT NULL DEFAULT '',
      amount_cents INTEGER,
      entry_type TEXT,
      label TEXT NOT NULL DEFAULT '',
      expression TEXT NOT NULL DEFAULT '',
      old_amount_cents INTEGER,
      old_label TEXT NOT NULL DEFAULT '',
      old_expression TEXT NOT NULL DEFAULT '',
      at INTEGER NOT NULL,
      seen_at INTEGER)''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notice_group ON sync_notice(group_id, at)',
    );
  }

  static Database? _db;
  static bool _ffi = false;

  static Database get instance {
    final db = _db;
    if (db == null) {
      throw StateError('Db.open() must be awaited before Db.instance');
    }
    return db;
  }

  static bool get isOpen => _db != null;
  static bool get usingFfi => _ffi;

  static Future<void> open() async {
    if (_db != null) return;
    if (Platform.isAndroid || Platform.isIOS) {
      // Relying on the plugin having registered itself first is a load-order
      // gamble; setting it here is deterministic and costs nothing.
      databaseFactory = databaseFactorySqflitePlugin;
    } else {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      _ffi = true;
    }
    final dir = await getApplicationSupportDirectory();
    await Directory(dir.path).create(recursive: true);
    _db = await databaseFactory.openDatabase(
      p.join(dir.path, fileName),
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: _create,
        onUpgrade: _upgrade,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      ),
    );
  }

  /// Open a specific file instead of the app's own. Only tests and tools use
  /// this; the app always goes through [open].
  static Future<Database> openAt(String path) async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      _ffi = true;
    }
    return databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: _create,
        onUpgrade: _upgrade,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      ),
    );
  }

  static Future<void> _create(Database db, int version) async {
    final b = db.batch();
    b.execute('''CREATE TABLE ledger_group(
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      color_hex INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      share_code TEXT,
      sort_order INTEGER NOT NULL DEFAULT 0)''');
    b.execute('''CREATE TABLE ledger_entry(
      id TEXT PRIMARY KEY,
      group_id TEXT NOT NULL,
      type TEXT NOT NULL,
      amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
      category_id TEXT,
      note TEXT NOT NULL DEFAULT '',
      expression TEXT NOT NULL DEFAULT '',
      occurred_at INTEGER NOT NULL,
      recurrence TEXT NOT NULL DEFAULT 'none',
      deleted_at INTEGER,
      sync_key TEXT,
      CHECK (type IN ('income','expense')))''');
    b.execute('''CREATE TABLE budget(
      id TEXT PRIMARY KEY,
      category_id TEXT,
      limit_cents INTEGER NOT NULL,
      month_key INTEGER NOT NULL,
      created_at INTEGER NOT NULL)''');
    b.execute('''CREATE TABLE calc_tape(
      id TEXT PRIMARY KEY,
      expression TEXT NOT NULL,
      result_cents INTEGER NOT NULL,
      at INTEGER NOT NULL)''');
    b.execute('CREATE TABLE setting(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    b.execute('CREATE INDEX idx_entry_group ON ledger_entry(group_id, occurred_at)');
    b.execute('CREATE INDEX idx_entry_deleted ON ledger_entry(deleted_at)');
    b.execute('CREATE INDEX idx_budget_month ON budget(month_key)');
    await b.commit(noResult: true);
    await createNoticeTable(db);
  }

  static Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  /// Wipes the app's own database for a test. Not used by the app.
  static Future<void> deleteAllForTest() async {
    final db = _db;
    if (db == null) return;
    await db.delete('ledger_entry');
    await db.delete('ledger_group');
    await db.delete('budget');
    await db.delete('calc_tape');
    await db.delete('setting');
  }
}
