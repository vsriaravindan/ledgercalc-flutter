// A fake Supabase for tests. Holds rows in memory, mimics the server's id
// assignment and its `=eq.` filters, and records every call so a test can prove
// what was sent.
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/sync_models.dart';
import 'package:ledgercalc/src/sync/sync_transport.dart';

class FakeTransport implements SyncTransport {
  FakeTransport();

  final List<SharedFolderRow> folders = [];
  final List<SharedMemberRow> members_ = [];
  final List<SharedEntryRow> entryRows = [];
  final List<SyncEventRow> events = [];
  final List<String> calls = [];

  int _next = 1;
  int get _id => _next++;

  /// When set, every call throws this instead — used to prove a dead network
  /// cannot block a local write.
  SyncException? failWith;

  /// When true, an insert that carries `created_at` is rejected with 422, which
  /// is how a stricter deployment behaves.
  bool rejectExplicitCreatedAt = false;

  void _maybeFail() {
    final f = failWith;
    if (f != null) throw f;
  }

  @override
  Future<List<SharedFolderRow>> findFoldersByCode(String secretCode) async {
    calls.add('find:$secretCode');
    _maybeFail();
    return folders.where((f) => f.secretCode == secretCode).take(1).toList();
  }

  @override
  Future<SharedFolderRow?> folderById(int folderId) async {
    calls.add('folder:$folderId');
    _maybeFail();
    for (final f in folders) {
      if (f.id == folderId) return f;
    }
    return null;
  }

  @override
  Future<SharedFolderRow> createFolder(SharedFolderRow draft) async {
    calls.add('createFolder:${draft.folderName}');
    _maybeFail();
    final row = SharedFolderRow(
      id: _id,
      localFolderId: draft.localFolderId,
      folderName: draft.folderName,
      secretCode: draft.secretCode,
      ownerDeviceId: draft.ownerDeviceId,
      ownerName: draft.ownerName,
      permission: draft.permission,
      createdAt: '2026-07-14T08:33:06.833797+00:00',
      usedCount: 0,
      currency: draft.currency,
    );
    folders.add(row);
    return row;
  }

  @override
  Future<bool> setFolderUsedCount(int folderId, int usedCount) async {
    calls.add('used:$folderId=$usedCount');
    _maybeFail();
    final i = folders.indexWhere((f) => f.id == folderId);
    if (i >= 0) {
      final f = folders[i];
      folders[i] = SharedFolderRow(
        id: f.id,
        localFolderId: f.localFolderId,
        folderName: f.folderName,
        secretCode: f.secretCode,
        ownerDeviceId: f.ownerDeviceId,
        ownerName: f.ownerName,
        permission: f.permission,
        createdAt: f.createdAt,
        usedCount: usedCount,
        currency: f.currency,
      );
    }
    return true;
  }

  @override
  Future<bool> setFolderCode(int folderId, String secretCode) async {
    calls.add('folderCode:$folderId=$secretCode');
    _maybeFail();
    final i = folders.indexWhere((f) => f.id == folderId);
    if (i >= 0) {
      final f = folders[i];
      folders[i] = SharedFolderRow(
        id: f.id,
        localFolderId: f.localFolderId,
        folderName: f.folderName,
        secretCode: secretCode,
        ownerDeviceId: f.ownerDeviceId,
        ownerName: f.ownerName,
        permission: f.permission,
        createdAt: f.createdAt,
        usedCount: f.usedCount,
        currency: f.currency,
      );
    }
    return true;
  }

  @override
  Future<List<SharedMemberRow>> members(int folderId, {bool activeOnly = true}) async {
    calls.add('members:$folderId');
    _maybeFail();
    return members_
        .where((m) => m.sharedFolderId == folderId && (!activeOnly || m.isActive))
        .toList();
  }

  @override
  Future<SharedMemberRow> addMember(SharedMemberRow draft) async {
    calls.add('addMember:${draft.displayName}');
    _maybeFail();
    final row = SharedMemberRow(
      id: _id,
      sharedFolderId: draft.sharedFolderId,
      deviceId: draft.deviceId,
      displayName: draft.displayName,
      isOwner: draft.isOwner,
      joinedAt: '2026-07-14T08:33:06.833797+00:00',
    );
    members_.add(row);
    return row;
  }

  @override
  Future<bool> setMemberActive(int memberId, bool active) async {
    calls.add('memberActive:$memberId=$active');
    _maybeFail();
    for (var i = 0; i < members_.length; i++) {
      final m = members_[i];
      if (m.id == memberId) {
        members_[i] = SharedMemberRow(
          id: m.id,
          sharedFolderId: m.sharedFolderId,
          deviceId: m.deviceId,
          displayName: m.displayName,
          isOwner: m.isOwner,
          isActive: active,
          joinedAt: m.joinedAt,
        );
      }
    }
    return true;
  }

  @override
  Future<bool> deactivateDevice(int folderId, String deviceId) async {
    calls.add('deactivate:$folderId/$deviceId');
    _maybeFail();
    for (var i = 0; i < members_.length; i++) {
      final m = members_[i];
      if (m.sharedFolderId == folderId && m.deviceId == deviceId) {
        members_[i] = SharedMemberRow(
          id: m.id,
          sharedFolderId: m.sharedFolderId,
          deviceId: m.deviceId,
          displayName: m.displayName,
          isOwner: m.isOwner,
          isActive: false,
          joinedAt: m.joinedAt,
        );
      }
    }
    return true;
  }

  @override
  Future<List<SharedEntryRow>> entries(int folderId, {bool includeDeleted = false}) async {
    calls.add('entries:$folderId${includeDeleted ? '+deleted' : ''}');
    _maybeFail();
    final rows = entryRows
        .where((e) => e.sharedFolderId == folderId && (includeDeleted || !e.isDeleted))
        .toList()
      ..sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
    return rows;
  }

  @override
  Future<SharedEntryRow> addEntry(SharedEntryRow draft) async {
    calls.add('addEntry:${draft.amount}/${draft.label}');
    _maybeFail();
    if (rejectExplicitCreatedAt && draft.createdAt != null) {
      throw const SyncException('created_at is read-only', statusCode: 422);
    }
    final row = SharedEntryRow(
      id: _id,
      sharedFolderId: draft.sharedFolderId,
      localEntryId: draft.localEntryId,
      amount: draft.amount,
      label: draft.label,
      expression: draft.expression,
      createdBy: draft.createdBy,
      createdAt: draft.createdAt ?? '2026-07-14T09:52:27.525861+00:00',
      deletedAt: draft.deletedAt,
      deletedBy: draft.deletedBy,
    );
    entryRows.add(row);
    return row;
  }

  @override
  Future<bool> patchEntry(int entryId, Map<String, dynamic> patch) async {
    calls.add('patchEntry:$entryId:$patch');
    _maybeFail();
    final i = entryRows.indexWhere((e) => e.id == entryId);
    if (i < 0) throw const SyncException('no such row', statusCode: 404);
    final e = entryRows[i];
    // A key that is present with a null value CLEARS the column, which is how
    // an undo of a delete travels: `{'deleted_at': null}`. Reading it with `??`
    // would silently keep the old tombstone and make undo look broken on one
    // phone only — exactly the bug this fake exists to catch.
    T? pick<T>(String key, T? current) =>
        patch.containsKey(key) ? patch[key] as T? : current;
    entryRows[i] = SharedEntryRow(
      id: e.id,
      sharedFolderId: e.sharedFolderId,
      localEntryId: e.localEntryId,
      amount: (patch['amount'] as num?)?.toDouble() ?? e.amount,
      label: pick<String>('label', e.label) ?? e.label,
      expression: pick<String>('expression', e.expression) ?? e.expression,
      createdBy: e.createdBy,
      createdAt: e.createdAt,
      updatedAt: pick<String>('updated_at', e.updatedAt),
      updatedBy: pick<String>('updated_by', e.updatedBy),
      deletedAt: pick<String>('deleted_at', e.deletedAt),
      deletedBy: pick<String>('deleted_by', e.deletedBy),
    );
    return true;
  }

  @override
  Future<void> addEvent(SyncEventRow event) async {
    calls.add('event:${event.eventType}');
    _maybeFail();
    events.add(event);
  }
}

/// In-memory id store, so a test can assert what was persisted.
class MemoryIdStore implements SyncIdStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<List<String>> keysStartingWith(String prefix) async =>
      values.keys.where((k) => k.startsWith(prefix)).toList();

  @override
  Future<List<String>> groupIds() async {
    const prefix = 'sharefolder:';
    return [
      for (final k in values.keys)
        if (k.startsWith(prefix) && k.length > prefix.length)
          k.substring(prefix.length),
    ];
  }
}
