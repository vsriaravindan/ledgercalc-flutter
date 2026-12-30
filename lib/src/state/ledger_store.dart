// The one object the UI talks to.
//
// Reads come from a snapshot rebuilt after each write, so the UI never sums
// signed numbers itself. Shared sync is attached, never required: every local
// write completes before any push is attempted, and a dead network changes
// nothing the user did.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;

import '../data/backup.dart';
import '../data/export/backup_io.dart';
import '../data/export/csv_exporter.dart';
import '../data/export/export_storage.dart';
import '../data/export/pdf_exporter.dart';
import '../data/ledger_repository.dart';
import '../data/legacy_import.dart';
import '../data/notice.dart';
import '../data/models.dart';
import '../domain/sms_spending.dart';
import '../domain/category.dart';
import '../domain/expr_engine.dart';
import '../domain/money.dart';
import '../sync/shared_ledger_repository.dart';
import '../sync/sync_models.dart';

// `app_shell.dart` builds a `const EntryFilter()` and imports only the store, so
// the store re-exports the two value types a screen hands it. One import for the
// screens instead of two, and no dependency on the data layer from the UI.
export '../data/models.dart' show EntryFilter, EntryType;

class UndoHandle {
  const UndoHandle(this.entryId, this._restore);
  final String entryId;
  final Future<void> Function() _restore;
  Future<void> undo() => _restore();
}

/// One statement that was written to disk: what the export sheet shows.
class ExportedStatement {
  const ExportedStatement({
    required this.saved,
    required this.ledgerName,
    required this.entryCount,
    required this.fromMs,
    required this.toMs,
  });

  final SavedFile saved;
  final String ledgerName;
  final int entryCount;
  final int fromMs;
  final int toMs;

  String get fileName => saved.fileName;
  String get location => saved.location;
  bool get isPdf => fileName.toLowerCase().endsWith('.pdf');
}

class LedgerStore extends ChangeNotifier with WidgetsBindingObserver {
  LedgerStore(this._repo);

  final LedgerRepository _repo;

  LedgerSnapshot _snapshot = const LedgerSnapshot();
  LedgerSnapshot get snapshot => _snapshot;

  EntryFilter _filter = const EntryFilter();
  EntryFilter get filter => _filter;

  bool _loading = true;
  bool get loading => _loading;

  String? _activeGroupId;
  String? get activeGroupId => _activeGroupId;

  int _monthKey = _thisMonth();
  int get monthKey => _monthKey;

  /// The "All months" view: one combined figure for every entry the ledger
  /// holds, and the full list underneath it.
  bool _allMonths = false;
  bool get allMonths => _allMonths;

  String _expression = '';
  String get expression => _expression;

  EvalResult _eval = const Err('Nothing to evaluate');
  EvalResult get eval => _eval;
  bool get hasError => _eval is Err;

  /// Live value while typing; null when the input is incomplete or invalid.
  Money? get preview => switch (_eval) {
        Ok(:final value) => value,
        Err() => null,
      };

  String _currencySymbol = '₹';
  String get currencySymbol => _currencySymbol;

  final List<String> _undoStack = [];
  final List<String> _redoStack = [];
  static const int _maxHistory = 120;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  StreamSubscription<void>? _sub;
  bool _disposed = false;

  /// Setting key holding the ledger the person was last in.
  ///
  /// `active_group_id`, the name the UI half reads, so the key is one fact in
  /// one place rather than two spellings that drift apart.
  static const String _kOpenGroupKey = 'active_group_id';
  String? _persistedGroupId;

  /// Shared ledgers. Null until [attachSync]; every method below still works.
  SharedLedgerRepository? _sync;
  SharedLedgerRepository? get sync => _sync;
  bool get syncReady => _sync != null;

  static int _thisMonth() {
    final n = DateTime.now();
    return n.year * 100 + n.month;
  }

  Future<void> init() async {
    _currencySymbol = await _repo.setting('currency_symbol', '₹');
    // The export folder is a stored choice, so a person who renamed it must not
    // see it revert to the default on the next launch.
    final folder = await _repo.setting('export_folder', kDefaultExportFolder);
    _exportFolder = ExportStorage.validateFolder(folder) == null
        ? folder
        : kDefaultExportFolder;
    // Reopen the ledger the person was last in. A group deleted since then is
    // simply not found, and load() falls back to the first group.
    var lastOpen = await _repo.setting(_kOpenGroupKey, '');
    if (lastOpen.isEmpty) {
      // 7.4.0 shipped under the name `open_group` for a few hours. Carry the
      // value across rather than dropping the person back onto the first
      // ledger because the key was renamed.
      final legacy = await _repo.setting('open_group', '');
      if (legacy.isNotEmpty) {
        lastOpen = legacy;
        await _repo.setSettingQuiet(_kOpenGroupKey, legacy);
      }
    }
    if (lastOpen.isNotEmpty) {
      _activeGroupId = lastOpen;
      _persistedGroupId = lastOpen;
    }
    await _repo.postDueRecurring();
    await refresh();
    await refreshNotices();
    _watchLifecycle();
    _loading = false;
    // A write from anywhere else (an import, another screen) repaints.
    _sub ??= _repo.changes.listen((_) {
      // A listener that outlives the database (a test, a hot restart) must not
      // throw into the zone: the snapshot is simply stale, not broken.
      if (!_disposed) {
        unawaited(refresh().catchError((Object _) {}));
      }
    });
    _notify();
  }

  /// Called once by the app when a transport is available. Optional on purpose.
  void attachSync(SharedLedgerRepository sync) {
    _sync = sync;
    _notify();
    // Sharing was set up after [init] ran, so the first pull starts here. It
    // still only runs while the app is visible.
    if (_appVisible) {
      _startAutoSync();
    } else if (_isResumedNow()) {
      setAppVisible(true);
    }
  }

  /// The app's own lifecycle state, when the platform has one.
  ///
  /// The store wears the observer itself rather than trusting a screen to call
  /// [setAppVisible], because the person's rule — pull while the app is open,
  /// never in the background — must hold on every screen, including one added
  /// later. A plain Dart test has no widget binding and no lifecycle, so this
  /// answers false there and starts nothing.
  bool _isResumedNow() {
    try {
      final state = WidgetsBinding.instance.lifecycleState;
      return state == null || state == AppLifecycleState.resumed;
    } catch (_) {
      return false;
    }
  }

  void _watchLifecycle() {
    try {
      WidgetsBinding.instance.addObserver(this);
      _watchingLifecycle = true;
    } catch (_) {
      // No binding (a unit test, a tool): nothing to observe.
    }
  }

  bool _watchingLifecycle = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        setAppVisible(true);
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        // Inactive is a notification shade or a dialog over the app; treating it
        // as closed would stop the poller every time a sheet opens. Only a real
        // pause or hide stops it.
        if (state != AppLifecycleState.inactive) setAppVisible(false);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_watchingLifecycle) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
      _watchingLifecycle = false;
    }
    _autoTick?.cancel();
    _autoTick = null;
    _sub?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------- loading

  Future<void> refresh() async {
    _snapshot = await _repo.load(
      groupId: _activeGroupId,
      filter: _filter,
      monthKey: _monthKey,
      allMonths: _allMonths,
    );
    // Which ledger was open is a durable choice, not session state: reopening
    // the app must land on the same ledger the person left, not on whichever
    // group happens to sort first.
    //
    // Adopt whatever load() actually resolved, not just a first-time default. A
    // saved id whose group was deleted falls back to the first ledger, and if
    // the store kept the stale id here the screen and the store would name
    // different ledgers — and the next launch would be stale again.
    final loaded = _snapshot.activeGroup?.id;
    if (loaded != null && loaded != _activeGroupId) {
      _activeGroupId = loaded;
    }
    _activeGroupId ??= loaded;
    final open = _activeGroupId;
    if (open != null && open != _persistedGroupId) {
      _persistedGroupId = open;
      unawaited(_repo.setSettingQuiet(_kOpenGroupKey, open).catchError((Object _) {}));
    }
    _notify();
  }

  Future<void> selectGroup(String? id) async {
    _activeGroupId = id;
    _filter = const EntryFilter();
    await refresh();
  }

  Future<void> setFilter(EntryFilter f) async {
    _filter = f;
    await refresh();
  }

  Future<void> setMonth(int monthKey) async {
    _monthKey = monthKey;
    _allMonths = false;
    await refresh();
  }

  /// "All months": one combined figure over every entry in the ledger, listed
  /// oldest-newest boundary free. Picking a month afterwards switches back.
  Future<void> setAllMonths(bool all) async {
    if (_allMonths == all) return;
    _allMonths = all;
    await refresh();
  }

  Future<void> createGroup(String name) async {
    final g = await _repo.createGroup(name);
    _activeGroupId = g.id;
    await refresh();
  }

  Future<void> renameGroup(String id, String name) async {
    await _repo.renameGroup(id, name);
    await refresh();
  }

  /// Deletes a ledger and everything in it, unless it is the last one.
  ///
  /// Returns false when it refused. An app with zero ledgers has no screen to
  /// show, so the last one is not deletable — refused here rather than only in
  /// the picker, because a second caller would otherwise be able to empty the
  /// list. Deleting the open ledger leaves [activeGroupId] null and lets
  /// [refresh] resolve the fallback, which is how load() lands on the first
  /// remaining group and persists it.
  Future<bool> deleteGroup(String id) async {
    final remaining = _snapshot.groups.where((g) => g.id != id).length;
    if (_snapshot.groups.any((g) => g.id == id) && remaining == 0) return false;
    await _repo.deleteGroup(id);
    if (_activeGroupId == id) _activeGroupId = null;
    await refresh();
    return true;
  }

  /// How many entries a ledger holds, for a confirmation that names its size.
  ///
  /// Reads the ledger's own month-agnostic list rather than the current
  /// snapshot, because the picker can open on a month the group has no rows in
  /// and "delete 0 entries" would understate what is about to go.
  Future<int> entryCountForGroup(String id) async {
    final snap = await _repo.load(groupId: id, allMonths: true);
    return snap.entries.length;
  }

  /// SMS message ids already turned into entries.
  ///
  /// Kept as settings keys rather than a columns lookup so a re-open of the
  /// sheet never offers the same message twice even before the entry carries
  /// `source_message_id`. One key per message, so the check is exact instead of
  /// a tuple match that a same-day, same-amount purchase would fool.
  static const String _kSmsUsedPrefix = 'sms_used_';

  Future<Set<String>> smsMessageIdsUsed() async {
    final keys = await _repo.settingKeysStartingWith(_kSmsUsedPrefix);
    return <String>{
      for (final k in keys)
        if (k.length > _kSmsUsedPrefix.length) k.substring(_kSmsUsedPrefix.length),
    };
  }

  /// Turns chosen SMS rows into entries in the open ledger.
  ///
  /// Returns how many landed. Income rows land as income, everything else as an
  /// expense; the merchant or UPI handle becomes the note, and the message's own
  /// timestamp becomes [LedgerEntry.occurredAt] so the row sits on the day the
  /// money actually moved rather than the day it was imported.
  Future<int> addFromMessages(List<SpendingCandidate> picks) async {
    final gid = _activeGroupId ?? _snapshot.activeGroup?.id;
    if (gid == null || picks.isEmpty) return 0;
    final used = await smsMessageIdsUsed();
    final added = <LedgerEntry>[];
    for (final c in picks) {
      if (used.contains(c.messageId)) continue;
      added.add(await _repo.addEntry(
        groupId: gid,
        type: c.isIncome ? EntryType.income : EntryType.expense,
        amountCents: c.amountCents,
        note: c.label,
        expression: '',
        occurredAt: c.occurredAt,
      ));
      used.add(c.messageId);
      await _repo.setSettingQuiet('$_kSmsUsedPrefix${c.messageId}', '1');
    }
    if (added.isEmpty) return 0;
    await refresh();
    for (final e in added) {
      _pushShared(() => _sync!.pushAdd(gid, e));
    }
    return added.length;
  }

  // -------------------------------------------------------------- calculator

  void key(String k) {
    switch (k) {
      case 'AC':
        clearAll();
      case 'DEL':
        backspace();
      case '=':
        unawaited(pressEquals());
      case '×':
        _type('*');
      case '÷':
        _type('/');
      default:
        _type(k);
    }
  }

  void _type(String raw) {
    if (_expression.length >= kMaxExpressionLength) return;
    _pushUndo();
    _expression += raw;
    _recalc();
  }

  void backspace() {
    if (_expression.isEmpty) return;
    _pushUndo();
    _expression = _expression.substring(0, _expression.length - 1);
    _recalc();
  }

  void clearAll() {
    if (_expression.isEmpty) return;
    _pushUndo();
    _expression = '';
    _recalc();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_expression);
    _expression = _undoStack.removeLast();
    _recalc();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_expression);
    _expression = _redoStack.removeLast();
    _recalc();
  }

  void _pushUndo() {
    _undoStack.add(_expression);
    if (_undoStack.length > _maxHistory) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _recalc() {
    _eval = const ExprEngine().evaluate(_expression);
    _notify();
  }

  /// The '=' key: evaluate, push one tape row, and continue typing from the
  /// result. Writes no ledger entry and never clears the tape. Null when the
  /// expression is an error, in which case nothing is written at all.
  Future<CalcTapeItem?> pressEquals() async {
    final r = _eval;
    if (r is! Ok) {
      _notify();
      return null;
    }
    final shown = _expression;
    final item = await _repo.tapePush(shown, r.value.cents);
    _pushUndo();
    _expression = r.value.toString();
    _recalc();
    // The tape row was written to the database, but the snapshot the tape is
    // drawn from was loaded before it existed. Without this the caller had to
    // remember to refresh by hand, and any caller that forgot — a test, a new
    // screen — saw a `=` that appeared to do nothing.
    await refresh();
    return item;
  }

  /// One ledger entry and one tape row, together. Null (and nothing written)
  /// when the expression is an error or the result is zero.
  Future<CalcTapeItem?> commitEquals({
    required EntryType type,
    String? categoryId,
    String note = '',
  }) async {
    final r = _eval;
    if (r is! Ok) return null;
    final cents = r.value.cents.abs();
    if (cents == 0) return null;
    final gid = _activeGroupId ?? _snapshot.activeGroup?.id;
    if (gid == null) return null;

    final shown = _expression;
    final entry = await _repo.addEntry(
      groupId: gid,
      type: type,
      amountCents: cents,
      categoryId: categoryId,
      note: note.isEmpty ? shown : note,
      expression: shown,
    );
    final item = await _repo.tapePush(shown, r.value.cents);
    await refresh();
    _pushShared(() => _sync!.pushAdd(gid, entry));
    return item;
  }

  Future<void> clearTape() async {
    await _repo.tapeClear();
    await refresh();
  }

  /// The tape as it now stands. `clearTape` refreshes, so this is the same list
  /// the screen draws; exposed so a caller does not have to reach into the
  /// snapshot to check the effect.
  List<CalcTapeItem> get tape => _snapshot.tape;

  // ---------------------------------------------------------------- entries

  Future<LedgerEntry?> addEntry({
    required EntryType type,
    required int amountCents,
    String? categoryId,
    String note = '',
    String expression = '',
    int? occurredAt,
    Recurrence recurrence = Recurrence.none,
  }) async {
    final gid = _activeGroupId ?? _snapshot.activeGroup?.id;
    if (gid == null) return null;
    final entry = await _repo.addEntry(
      groupId: gid,
      type: type,
      amountCents: amountCents,
      categoryId: categoryId,
      note: note,
      expression: expression,
      occurredAt: occurredAt,
      recurrence: recurrence,
    );
    await refresh();
    _pushShared(() => _sync!.pushAdd(gid, entry));
    return entry;
  }

  Future<void> updateEntry(LedgerEntry e) async {
    final before = await _repo.entryById(e.id);
    await _repo.updateEntry(e);
    await refresh();
    final gid = e.groupId.isEmpty ? _activeGroupId : e.groupId;
    if (gid != null) {
      _pushShared(() => _sync!.pushEdit(gid, e, before: before));
    }
  }

  /// Soft-delete; the returned handle restores the row.
  Future<UndoHandle> deleteEntry(String id) async {
    final before = await _repo.entryById(id);
    await _repo.softDelete(id);
    await refresh();
    if (before != null) {
      final tombstone = await _repo.entryById(id) ?? before;
      _pushShared(() => _sync!.pushDelete(before.groupId, tombstone));
    }
    return UndoHandle(id, () async {
      await _undoDelete(before ?? await _repo.entryById(id));
    });
  }

  /// Reads the row, restores it, then tells the other phone.
  ///
  /// Undo used to touch only this device: the server row stayed tombstoned, the
  /// next pull deleted it here again, and the other phone got a second "deleted"
  /// notice naming a person who had visibly put it back.
  Future<void> _undoDelete(LedgerEntry? row) async {
    if (row == null) return;
    await _repo.restore(row.id);
    await refresh();
    final restored = await _repo.entryById(row.id);
    if (restored != null) {
      _pushShared(() => _sync!.pushUndelete(row.groupId, restored));
    }
  }

  Future<void> restore(String id) async {
    await _undoDelete(await _repo.entryById(id));
  }

  /// Soft-deletes several entries as one action with one undo.
  ///
  /// Each row still gets its own tombstone push, because the server has one row
  /// per entry and no delete, so a bulk delete is N pushes that happen to share
  /// a snackbar. The returned handle puts every row back at once.
  Future<UndoHandle> deleteEntries(List<String> ids) async {
    final before = <LedgerEntry>[];
    for (final id in ids) {
      final e = await _repo.entryById(id);
      if (e == null || e.deletedAt != null) continue;
      before.add(e);
    }
    for (final e in before) {
      await _repo.softDelete(e.id);
    }
    await refresh();
    for (final e in before) {
      final tombstone = await _repo.entryById(e.id) ?? e;
      _pushShared(() => _sync!.pushDelete(e.groupId, tombstone));
    }
    return UndoHandle(before.map((e) => e.id).join(','), () async {
      for (final e in before) {
        await _undoDelete(e);
      }
    });
  }

  // ---------------------------------------------------------------- budgets

  Future<void> setBudget({String? categoryId, required int limitCents}) async {
    await _repo.setBudget(
      categoryId: categoryId,
      limitCents: limitCents,
      monthKey: _monthKey,
    );
    await refresh();
  }

  Future<void> removeBudget(String id) async {
    await _repo.removeBudget(id);
    await refresh();
  }

  // --------------------------------------------------------------- settings

  Future<void> setCurrency(String symbol) async {
    _currencySymbol = symbol;
    await _repo.setSetting('currency_symbol', symbol);
    _notify();
  }

  Future<String> get displayName async => _repo.setting('display_name', '');

  Future<void> setDisplayName(String name) async {
    await _repo.setSetting('display_name', name.trim());
    _notify();
  }

  Future<void> setThemeMode(String mode) async {
    await _repo.setSetting('theme_mode', mode);
  }

  Future<String> get themeMode async => _repo.setting('theme_mode', 'dark');

  Future<LegacyImportReport> importLegacy() async {
    final report = await LegacyImport.runIfNeeded(repo: _repo);
    await refresh();
    return report;
  }

  // -------------------------------------------------------------- exporting

  /// Folder inside Download where statements land. The person can change it in
  /// Settings; nothing else reads it.
  String _exportFolder = kDefaultExportFolder;
  String get exportFolder => _exportFolder;

  Future<void> setExportFolder(String name) async {
    _exportFolder = ExportStorage.validateFolder(name) == null
        ? name.trim()
        : kDefaultExportFolder;
    await _repo.setSetting('export_folder', _exportFolder);
    _notify();
  }

  /// Where the next statement will be written, said the way the phone shows it:
  /// "Download/ledgercalc".
  String get exportLocationLabel => 'Download/$_exportFolder';

  /// Builds and saves the active ledger's statement as a PDF.
  ///
  /// Returns the saved file so the UI can say where it went and offer to share
  /// it. Throws [ExportException] with a sentence when it cannot be written.
  Future<ExportedStatement> exportPdfStatement() async {
    final snap = _snapshot;
    final entries = snap.entries;
    final now = DateTime.now();
    final fromMs = entries.isEmpty
        ? DateTime(now.year, now.month, 1).millisecondsSinceEpoch
        : entries.map((e) => e.occurredAt).reduce((a, b) => a < b ? a : b);
    final toMs = entries.isEmpty
        ? now.millisecondsSinceEpoch
        : entries.map((e) => e.occurredAt).reduce((a, b) => a > b ? a : b);
    final name = snap.activeGroup?.name ?? 'All ledgers';
    final bytes = await PdfExporter.bytes(
      groupName: name,
      entries: entries,
      categoryNames: _categoryNames(),
      currencySymbol: _currencySymbol,
      incomeCents: snap.incomeCents,
      expenseCents: snap.expenseCents,
      fromMs: fromMs,
      toMs: toMs,
    );
    final fileName = PdfExporter.fileNameFor(name);
    final saved = await ExportStorage.save(
      bytes: bytes,
      fileName: fileName,
      folder: _exportFolder,
      mime: 'application/pdf',
    );
    return ExportedStatement(
      saved: saved,
      ledgerName: name,
      entryCount: entries.length,
      fromMs: fromMs,
      toMs: toMs,
    );
  }

  /// Same statement as a spreadsheet.
  Future<ExportedStatement> exportCsvStatement() async {
    final snap = _snapshot;
    final entries = snap.entries;
    final now = DateTime.now();
    final fromMs = entries.isEmpty
        ? DateTime(now.year, now.month, 1).millisecondsSinceEpoch
        : entries.map((e) => e.occurredAt).reduce((a, b) => a < b ? a : b);
    final toMs = entries.isEmpty
        ? now.millisecondsSinceEpoch
        : entries.map((e) => e.occurredAt).reduce((a, b) => a > b ? a : b);
    final name = snap.activeGroup?.name ?? 'All ledgers';
    final bytes = CsvExporter.bytes(
      entries,
      currencySymbol: _currencySymbol,
      categoryNames: _categoryNames(),
    );
    final saved = await ExportStorage.save(
      bytes: bytes,
      fileName: CsvExporter.fileNameFor(name),
      folder: _exportFolder,
      mime: 'text/csv',
    );
    return ExportedStatement(
      saved: saved,
      ledgerName: name,
      entryCount: entries.length,
      fromMs: fromMs,
      toMs: toMs,
    );
  }

  Map<String, String> _categoryNames() =>
      {for (final c in Categories.all) c.id: c.name};

  // ---------------------------------------------------------------- backup

  /// Writes every ledger to a JSON file in the export folder and reports where.
  ///
  /// The file is a full backup, not a statement: ledgers, entries (including
  /// deleted rows, so a restore brings back undo history), budgets, the
  /// calculator tape and the person's display choices.
  Future<SavedBackup> createBackup() async {
    final doc = await _repo.createBackup();
    return BackupIo.save(doc, folder: _exportFolder);
  }

  /// Restores a backup the person picked.
  ///
  /// [replace] false merges: entries already present are overwritten, nothing is
  /// lost. [replace] true clears the ledger first — the "start again from this
  /// file" path, which the UI must confirm because it is destructive.
  /// Refreshes the snapshot, so every screen shows the restored rows at once.
  Future<RestoreOutcome> restoreBackup(String text, {bool replace = false}) async {
    final doc = BackupDocument.parse(text);
    final outcome = await _repo.restoreBackup(doc, replace: replace);
    _currencySymbol = await _repo.setting('currency_symbol', _currencySymbol);
    final folder = await _repo.setting('export_folder', kDefaultExportFolder);
    _exportFolder = ExportStorage.validateFolder(folder) == null ? folder : kDefaultExportFolder;
    // A restored group may be the only one, and the active one may be gone.
    _activeGroupId = null;
    await refresh();
    return outcome;
  }

  /// Reads a backup for the confirm sheet without touching the ledger.
  BackupDocument inspectBackup(String text) => BackupDocument.parse(text);

  // ------------------------------------------------------------ shared sync

  /// Fire-and-forget: a failed push must never become a failed local write.
  ///
  /// The future is tracked so a pull can wait for its own pending pushes first.
  /// Without that, "add an entry, then pull" could pull before the add reached
  /// the server and the entry looked lost until the next sync.
  final List<Future<void>> _pendingPushes = [];

  void _pushShared(Future<SyncOutcome> Function() push) {
    if (_sync == null) return;
    final f = push().then<void>((_) {}, onError: (Object _) {});
    _pendingPushes.add(f);
    f.whenComplete(() {
      _pendingPushes.remove(f);
    });
  }

  /// Waits for every queued push. Used by [syncNow] so a pull sees the rows this
  /// device just wrote.
  Future<void> flushPendingPushes() async {
    while (_pendingPushes.isNotEmpty) {
      await Future.wait(_pendingPushes.toList());
    }
  }

  Future<ShareResult> shareActiveGroup() async {
    final g = _snapshot.activeGroup;
    if (g == null) return const ShareResult.failed('Open a group first.');
    return shareGroupById(g.id);
  }

  /// Shares any ledger on this phone, whether or not it is the one on screen.
  ///
  /// The picker and the ledger header both let a person share the ledger they
  /// are looking at, so the share action must not depend on whichever ledger
  /// happened to be active. The code is written to the group row so every
  /// Private / Shared chip updates from the same source of truth.
  Future<ShareResult> shareGroupById(String groupId) async {
    final s = _sync;
    if (s == null) return const ShareResult.failed('Sharing is not set up on this device.');
    LedgerGroup? g;
    for (final x in _snapshot.groups) {
      if (x.id == groupId) {
        g = x;
        break;
      }
    }
    if (g == null) return const ShareResult.failed('That ledger is no longer here.');
    // An entry added a moment ago may still be pushing; let it finish so the
    // share pass below sees its mapping and cannot upload the same entry a
    // second time.
    await flushPendingPushes();
    final result = await s.shareGroup(g, currency: _currencySymbol);
    if (result.ok && result.code != null) {
      await _repo.setGroupShareCode(g.id, result.code!);
      // Every live entry in the WHOLE ledger, not only the month or filter on
      // screen. pushAdd is idempotent, so pressing Share again (or restoring a
      // backup whose sync mapping is gone) reuses the server row instead of
      // creating a second copy.
      final all = await _repo.load(groupId: g.id, allMonths: true);
      for (final e in all.entries) {
        if (e.deletedAt != null) continue;
        await s.pushAdd(g.id, e);
      }
      await refresh();
    }
    return result;
  }

  /// A joined folder becomes its own local group, so a pull never mixes with
  /// private entries.
  Future<JoinResult> joinByCode(String code) async {
    final s = _sync;
    if (s == null) return const JoinResult.failed('Sharing is not set up on this device.');
    final name = (await _repo.setting('display_name', '')).trim();
    if (name.isEmpty) {
      return const JoinResult.failed('Set your name in Settings before joining.');
    }
    // Joining the same code again must open the ledger already here, not add a
    // second copy of it under the picker.
    final existingGroup = await s.groupIdForCode(code.trim());
    if (existingGroup != null) {
      final pulled = await s.pullEntries(existingGroup);
      // Keep the group row in step with the sync layer: joined ledgers must
      // read as Shared everywhere (chip, picker, Settings, backup), including
      // ones joined before the column was filled in.
      await _repo.setGroupShareCode(existingGroup, code.trim());
      _activeGroupId = existingGroup;
      await refresh();
      String? existingName;
      for (final g in _snapshot.groups) {
        if (g.id == existingGroup) existingName = g.name;
      }
      return JoinResult.ok(
        serverFolderId: await s.folderIdFor(existingGroup),
        folderName: existingName,
        alreadyMember: true,
        pulledEntries: pulled.pulled,
        existing: true,
      );
    }
    final g = await _repo.createGroup('Shared');
    final result = await s.joinByCode(code, groupId: g.id);
    if (!result.ok) {
      await _repo.deleteGroup(g.id);
      return result;
    }
    await _repo.renameGroup(g.id, result.folderName ?? 'Shared');
    // The folder's secret code is the code the person typed; storing it on the
    // group is what makes the joined ledger show as Shared from now on.
    await _repo.setGroupShareCode(g.id, code.trim());
    _activeGroupId = g.id;
    await refresh();
    return result;
  }

  Future<PullResult> pullShared() async {
    final s = _sync;
    final gid = _activeGroupId;
    if (s == null || gid == null) return const PullResult(pulled: 0);
    final r = await s.pullEntries(gid);
    if (r.pulled > 0) await refresh();
    return r;
  }

  /// Members of the active group's shared folder, empty when it is private.
  Future<List<SharedMemberRow>> members() async {
    final s = _sync;
    final gid = _activeGroupId;
    if (s == null || gid == null) return const [];
    return s.membersFor(gid);
  }

  /// The code this ledger was shared with, if it ever was. Read from the same
  /// store the share wrote to, so it survives a restart and a screen rebuild.
  Future<String?> shareCodeFor(String groupId) async {
    final s = _sync;
    if (s == null) return null;
    return s.shareCodeFor(groupId);
  }

  /// Whether this phone created the shared folder behind [groupId] — decides
  /// the wording of the stop-sharing confirmation.
  Future<bool> isShareOwner(String groupId) async {
    final s = _sync;
    if (s == null) return false;
    return s.isOwnerOf(groupId);
  }

  /// Stops sharing one ledger. The server side is revoked first (code retired
  /// and members deactivated for the owner, this device deactivated for a
  /// member); only on success is the local link removed, the group's share code
  /// cleared and the ledger left as a Private copy with all its entries.
  Future<SyncOutcome> stopSharingGroup(String groupId) async {
    final s = _sync;
    if (s == null) {
      return const SyncOutcome.failed('Sharing is not set up on this device.');
    }
    await flushPendingPushes();
    final outcome = await s.stopSharing(groupId);
    if (!outcome.ok) return outcome;
    await _repo.setGroupShareCode(groupId, null);
    await refresh();
    return outcome;
  }

  /// Pulls from every shared ledger this device has ever joined or shared.
  /// Returns how many rows arrived, so the caller can say "3 new entries from
  /// petrol".
  ///
  /// It asks the sync layer, not the in-memory list of ledgers: a ledger shared
  /// in an earlier launch is not open right now, and walking only the open ones
  /// is why a member never saw the other phone's later entries. Ledgers that are
  /// private simply have no server folder and cost nothing.
  Future<int> syncNow() async {
    final s = _sync;
    if (s == null) return 0;
    // A push from a second ago may still be in flight; pulling now would miss
    // this device's own rows and make them look lost.
    if (_syncing) return 0;
    _syncing = true;
    _notify();
    try {
      await flushPendingPushes();
      final r = await s.pullAll();
      _lastSyncError = r.error;
      // A pull can detach a ledger when its owner stopped sharing (the sync
      // layer drops the folder/code mapping). Mirror that on the group row so
      // the Private chip and the picker update without a restart.
      var shareChanged = false;
      for (final g in _snapshot.groups) {
        final code = g.shareCode;
        if (code == null || code.isEmpty) continue;
        final stored = await s.shareCodeFor(g.id);
        if (stored == null) {
          await _repo.setGroupShareCode(g.id, null);
          shareChanged = true;
        } else if (stored != code) {
          // The owner's code was rotated on the server and picked up by the
          // sync layer; show the live code instead of a retired one.
          await _repo.setGroupShareCode(g.id, stored);
          shareChanged = true;
        }
      }
      if (r.pulled > 0 || shareChanged) {
        await refresh();
      }
      await refreshNotices();
      return r.pulled;
    } finally {
      _syncing = false;
      _notify();
    }
  }

  // ------------------------------------------------------------ auto refresh

  /// How often an open, signed-in ledger asks the server for changes.
  ///
  /// Twenty seconds is a compromise the person can feel: fast enough that a
  /// shared ledger looks live while both phones are open, slow enough that a
  /// phone left on the table for an hour does not hammer the free database. It
  /// only ever runs while the app is in the foreground — see [setAppVisible] —
  /// because the person asked for that explicitly: no background syncing.
  static const Duration autoSyncEvery = Duration(seconds: 20);

  Timer? _autoTick;
  bool _appVisible = false;
  bool _syncing = false;

  /// True while a pull is in flight, so the UI can show a thin progress line
  /// without starting a second one.
  bool get syncing => _syncing;

  /// Called by the app shell when the app goes to the background or comes back.
  ///
  /// Nothing polls while it is backgrounded. Coming back pulls once immediately,
  /// so a person who opens the app after a while sees the other phone's changes
  /// without waiting for the first tick.
  void setAppVisible(bool visible) {
    if (_appVisible == visible) return;
    _appVisible = visible;
    if (!visible) {
      _autoTick?.cancel();
      _autoTick = null;
      return;
    }
    _startAutoSync();
    unawaited(syncNow().catchError((Object _) => 0));
  }

  void _startAutoSync() {
    if (_autoTick != null || !_appVisible) return;
    if (_sync == null) return;
    _autoTick = Timer.periodic(autoSyncEvery, (_) {
      if (!_appVisible || _disposed || _syncing) return;
      unawaited(syncNow().catchError((Object _) => 0));
    });
  }

  // ---------------------------------------------------------------- notices

  List<SyncNotice> _notices = const [];
  int _unseenNotices = 0;
  int _noticeCount = 0;

  /// What the other phone did, newest first. Empty on a device with no shared
  /// ledger, which is the normal case.
  List<SyncNotice> get notices => _notices;

  /// Alerts still kept. This is what the header symbol shows: reading them
  /// keeps them, and only deleting them lowers the count to zero.
  int get noticeCount => _noticeCount;

  /// Notices the person has not opened yet — used to mark new rows in the list.
  int get unseenNoticeCount => _unseenNotices;

  Future<void> refreshNotices() async {
    _notices = await _repo.notices(limit: 100);
    _unseenNotices = await _repo.unseenNoticeCount();
    _noticeCount = await _repo.noticeCount();
    _notify();
  }

  Future<void> markNoticesSeen([List<String>? ids]) async {
    if (ids == null) {
      await _repo.markAllNoticesSeen();
    } else {
      await _repo.markNoticesSeen(ids);
    }
    await refreshNotices();
  }

  /// Deletes one alert, because the person chose to.
  Future<void> deleteNotice(String id) async {
    await _repo.deleteNotice(id);
    await refreshNotices();
  }

  /// Deletes every alert.
  Future<void> clearNotices() async {
    await _repo.clearNotices();
    await refreshNotices();
  }

  /// The last error a refresh hit, so the screen can say something true instead
  /// of "already up to date" when the server was unreachable.
  String? get lastSyncError => _lastSyncError;
  String? _lastSyncError;
}
