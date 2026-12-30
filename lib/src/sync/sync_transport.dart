// The only place the app talks to the network for shared ledgers.
//
// Everything above this interface is pure and testable: no test may open a
// socket, so the repository is always built with a fake transport (see
// test/sync/fake_transport.dart) and the real HTTP one is only used by the app.
import 'sync_models.dart';

class SyncException implements Exception {
  final String message;
  final int? statusCode;
  const SyncException(this.message, {this.statusCode});
  @override
  String toString() => 'SyncException($statusCode): $message';
}

/// One method per server operation, no business rules. Implementations throw
/// [SyncException] on any transport or HTTP failure; callers translate that
/// into a user-facing sentence and never let it block a local write.
abstract class SyncTransport {
  Future<List<SharedFolderRow>> findFoldersByCode(String secretCode);
  Future<SharedFolderRow?> folderById(int folderId);
  Future<SharedFolderRow> createFolder(SharedFolderRow draft);
  Future<bool> setFolderUsedCount(int folderId, int usedCount);

  /// Replaces the join code on a folder. Used when the owner stops sharing so
  /// the old six-digit code no longer finds the folder.
  Future<bool> setFolderCode(int folderId, String secretCode);

  Future<List<SharedMemberRow>> members(int folderId, {bool activeOnly = true});
  Future<SharedMemberRow> addMember(SharedMemberRow draft);
  Future<bool> setMemberActive(int memberId, bool active);
  Future<bool> deactivateDevice(int folderId, String deviceId);

  /// Active rows only unless [includeDeleted].
  Future<List<SharedEntryRow>> entries(int folderId, {bool includeDeleted = false});
  Future<SharedEntryRow> addEntry(SharedEntryRow draft);
  Future<bool> patchEntry(int entryId, Map<String, dynamic> patch);

  Future<void> addEvent(SyncEventRow event);
}
