// Shared ledgers on top of the frozen Supabase tables.
//
// Rules this file exists to obey:
//  * Sync never blocks a local write. Nothing here is called from a store's
//    write path; the app writes locally first and calls this afterwards, and
//    every method returns an outcome object instead of throwing.
//  * No test touches the network: the transport is an interface, and the id
//    store is an interface, so both can be swapped for fakes.
//  * The server schema cannot change, so `local_entry_id` is derived once from
//    the entry's uuid and persisted, never regenerated.
import '../data/ledger_repository.dart';
import '../data/models.dart';
import '../data/notice.dart';
import 'sync_mapper.dart';
import 'sync_models.dart';
import 'sync_transport.dart';

/// Persistence for the small facts a join/share needs to survive restarts:
/// this device's id and display name, the server folder behind a local group,
/// and the stable integer id for each entry uuid.
abstract class SyncIdStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);

  /// Drops one key. Used when a ledger stops sharing and its folder/code
  /// mapping must go; stores that cannot remove simply keep the key.
  Future<void> remove(String key) async {}

  /// Every key starting with [prefix], for the one lookup that cannot be done by
  /// key alone: turning a server-side `local_entry_id` back into the local uuid
  /// when the reverse entry was never written (an install that pushed its rows
  /// before that entry existed). Stores that cannot list answer empty, and the
  /// pull then treats those rows as new.
  Future<List<String>> keysStartingWith(String prefix) async => const [];

  /// Every local group id that has a server folder behind it.
  ///
  /// This is what makes a refresh possible at all: without it a ledger shared in
  /// an earlier launch could never be pulled again, because the store only knows
  /// the groups it has opened.
  Future<List<String>> groupIds() async {
    const prefix = 'sharefolder:';
    final keys = await keysStartingWith(prefix);
    return [
      for (final k in keys)
        if (k.length > prefix.length) k.substring(prefix.length),
    ];
  }
}

/// [SyncIdStore] on the app's own `setting` table.
class SettingSyncIdStore implements SyncIdStore {
  SettingSyncIdStore(this._repo);
  final LedgerRepository _repo;

  @override
  Future<String?> read(String key) async {
    final v = await _repo.setting(key, '');
    return v.isEmpty ? null : v;
  }

  @override
  Future<void> write(String key, String value) => _repo.setSetting(key, value);

  @override
  Future<void> remove(String key) => _repo.deleteSetting(key);

  @override
  Future<List<String>> keysStartingWith(String prefix) =>
      _repo.settingKeysStartingWith(prefix);

  @override
  Future<List<String>> groupIds() async {
    const prefix = 'sharefolder:';
    final keys = await _repo.settingKeysStartingWith(prefix);
    return [
      for (final k in keys)
        if (k.length > prefix.length) k.substring(prefix.length),
    ];
  }
}

/// Where pulled rows land. Kept narrow so the repository can be tested with a
/// list instead of a database.
abstract class SharedEntrySink {
  /// Insert, or replace the row with the same id.
  Future<void> upsertEntry(LedgerEntry entry);

  /// The row already stored under [id], or null.
  ///
  /// A pull needs this for one reason: a row that came back from the server may
  /// be the copy of an entry this device wrote, in which case the local row is
  /// the truth about the day it happened and the category it belongs to, and
  /// the server copy must not blank those. Sinks that cannot answer return null
  /// and the pull simply treats every row as new.
  Future<LedgerEntry?> entryById(String id) async => null;

  /// Records that another phone changed something, for the person to read.
  ///
  /// Optional like [entryById]: a sink that cannot remember notices still
  /// syncs, it just cannot tell the person what the other phone did.
  Future<void> recordNotice(SyncNotice notice) async {}

  /// Whether this device has pulled this folder before, and whether it has
  /// marked that first pull done. The first pull of a join is not news — it is
  /// the ledger arriving — so it must not produce a wall of notices.
  Future<bool> hasSeenFolder(int folderId) async => true;
  Future<void> markFolderSeen(int folderId) async {}

  /// Removes a row outright. Only used to clean up a duplicate local copy of a
  /// server row left behind by an older build. Sinks that cannot remove simply
  /// keep it.
  Future<void> removeEntry(String id) async {}

  /// Every entry id in [groupId], tombstones included, so stopping sharing can
  /// clear the server-row mappings that belonged to that ledger's folder.
  Future<List<String>> entryIdsForGroup(String groupId) async => const [];
}

/// [SharedEntrySink] over the real local ledger.
class LedgerRepositorySink implements SharedEntrySink {
  LedgerRepositorySink(this._repo);
  final LedgerRepository _repo;

  @override
  Future<void> upsertEntry(LedgerEntry entry) => _repo.upsertEntry(entry);

  @override
  Future<LedgerEntry?> entryById(String id) => _repo.entryById(id);

  @override
  Future<void> recordNotice(SyncNotice notice) => _repo.addNotice(notice);

  @override
  Future<bool> hasSeenFolder(int folderId) async =>
      (await _repo.setting('syncseen:$folderId', '')).isNotEmpty;

  @override
  Future<void> markFolderSeen(int folderId) =>
      _repo.setSettingQuiet('syncseen:$folderId', '1');

  @override
  Future<void> removeEntry(String id) => _repo.removeEntry(id);

  @override
  Future<List<String>> entryIdsForGroup(String groupId) =>
      _repo.entryIdsForGroup(groupId);
}

/// Result of sharing a folder. [code] is what the other person types.
class ShareResult {
  final bool ok;
  final String? code;
  final int? serverFolderId;
  final String? error;
  const ShareResult.ok({required this.code, this.serverFolderId})
      : ok = true,
        error = null;
  const ShareResult.failed(this.error)
      : ok = false,
        code = null,
        serverFolderId = null;
}

/// Result of joining with a code: the folder, and how many rows were pulled.
class JoinResult {
  final bool ok;
  final int? serverFolderId;
  final String? folderName;
  final String? ownerName;
  final bool alreadyMember;

  /// True when this device already had the ledger for this code, so no new
  /// ledger was added to the picker.
  final bool existing;
  final int pulledEntries;
  final String? error;
  const JoinResult.ok({
    required this.serverFolderId,
    required this.folderName,
    this.ownerName,
    this.alreadyMember = false,
    this.existing = false,
    this.pulledEntries = 0,
  })  : ok = true,
        error = null;
  const JoinResult.failed(this.error)
      : ok = false,
        serverFolderId = null,
        folderName = null,
        ownerName = null,
        alreadyMember = false,
        existing = false,
        pulledEntries = 0;
}

class SharedLedgerRepository {
  SharedLedgerRepository({
    required SyncTransport transport,
    required SyncIdStore ids,
    required SharedEntrySink sink,
    required this.deviceId,
    String displayName = '',
    Future<String> Function()? displayNameProvider,
  })  :
        // ignore: prefer_initializing_formals
        _transport = transport,
        // ignore: prefer_initializing_formals
        _ids = ids,
        // ignore: prefer_initializing_formals
        _sink = sink,
        _fallbackName = displayName,
        _nameProvider = displayNameProvider;

  final SyncTransport _transport;
  final SyncIdStore _ids;
  final SharedEntrySink _sink;

  /// This device's stable uuid. Fixed for the install's lifetime.
  final String deviceId;

  /// The name as it stood when the repository was built. Only the fallback: the
  /// real answer comes from [displayName], asked at call time, because a name
  /// typed in Settings a second after launch must be the name that shares.
  final String _fallbackName;
  final Future<String> Function()? _nameProvider;

  /// The name other members see, read fresh on every use.
  ///
  /// The previous version captured this once in a final field, so a person who
  /// set their name after launch was told "Set your name in Settings" while the
  /// field plainly showed one. Resolved in this order: the injected provider, the
  /// `display_name` setting, then the constructor's value.
  Future<String> get displayName async {
    final p = _nameProvider;
    if (p != null) {
      final v = (await p()).trim();
      if (v.isNotEmpty) return v;
    }
    final stored = (await _ids.read('display_name'))?.trim() ?? '';
    return stored.isNotEmpty ? stored : _fallbackName;
  }

  static String _folderKey(String groupId) => 'sharefolder:$groupId';
  static String _idKey(String entryId) => 'syncid:$entryId';

  /// Set while a local edit has not reached the server. A pull that sees the
  /// marker must not overwrite the local row: the person's change is newer than
  /// whatever the server still holds, and losing it on a dead network is exactly
  /// how an entry appears to "flip back" in front of them.
  static String _dirtyKey(String entryId) => 'dirty:$entryId';

  Future<bool> _isDirty(String entryId) async =>
      (await _ids.read(_dirtyKey(entryId)))?.isNotEmpty == true;

  // ------------------------------------------------------------- folders

  /// Share [group]. The folder's name, this device and the permission are sent;
  /// the 6-digit code is generated here and stored so it can be shown again.
  ///
  /// At most one server folder per local group, ever. An earlier version looked
  /// the folder up by its stored code and, when that lookup came back empty —
  /// which it does whenever the server is briefly unreachable, or the code query
  /// is refused — fell through and created a SECOND folder for the same ledger.
  /// Two folders meant two codes, and a member who joined with the older one
  /// quietly stopped seeing everything added afterwards. Now the stored folder id
  /// is the truth: present means share is already done, and the code is re-shown
  /// from the store with no network call at all.
  Future<ShareResult> shareGroup(LedgerGroup group, {String currency = '₹'}) async {
    final name = await displayName;
    if (name.trim().isEmpty) {
      return const ShareResult.failed('Set your name in Settings before sharing.');
    }
    try {
      final existing = await _ids.read(_folderKey(group.id));
      final storedCode = await _ids.read('sharecode:${group.id}');
      if (existing != null) {
        final id = int.tryParse(existing);
        if (id != null && storedCode != null) {
          return ShareResult.ok(code: storedCode, serverFolderId: id);
        }
      }
      final code = storedCode ?? generateSecretCode();
      final draft = SharedFolderRow(
        id: 0,
        localFolderId: await localFolderIdFor(group.id),
        folderName: group.name,
        secretCode: code,
        ownerDeviceId: deviceId,
        ownerName: name,
        permission: 'full',
        currency: currency,
      );
      final created = await _transport.createFolder(draft);
      await _ids.write(_folderKey(group.id), created.id.toString());
      await _ids.write('sharecode:${group.id}', created.secretCode);
      // The owner already knows what is in their own folder, so a share is the
      // baseline: everything that changes afterwards is news to them, including
      // a member's deletion made before the owner ever pressed pull.
      await _sink.markFolderSeen(created.id);

      // The owner is a member too, so the member list reads correctly.
      await _transport.addMember(SharedMemberRow(
        id: 0,
        sharedFolderId: created.id,
        deviceId: deviceId,
        displayName: name,
        isOwner: true,
      ));
      return ShareResult.ok(code: created.secretCode, serverFolderId: created.id);
    } on SyncException catch (e) {
      return ShareResult.failed(_friendly(e));
    } catch (_) {
      return const ShareResult.failed('Could not share. Check your connection and try again.');
    }
  }

  /// Join someone else's folder by its code, then pull what is already there.
  Future<JoinResult> joinByCode(String code, {required String groupId}) async {
    final clean = code.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(clean)) {
      return const JoinResult.failed('The code is six digits.');
    }
    final name = await displayName;
    if (name.trim().isEmpty) {
      return const JoinResult.failed('Set your name in Settings before joining.');
    }
    try {
      final found = await _transport.findFoldersByCode(clean);
      if (found.isEmpty) return const JoinResult.failed('No folder has that code.');
      final folder = found.first;
      if (folder.ownerDeviceId == deviceId) {
        return const JoinResult.failed('That is your own folder — open it from your groups.');
      }

      final members = await _transport.members(folder.id);
      final already = members.any((m) => m.deviceId == deviceId && m.isActive);
      if (!already) {
        await _transport.addMember(SharedMemberRow(
          id: 0,
          sharedFolderId: folder.id,
          deviceId: deviceId,
          displayName: name,
        ));
        await _transport.setFolderUsedCount(folder.id, folder.usedCount + 1);
      }

      // Written BEFORE the pull: pullEntries looks the folder up by this same
      // group id, so writing it after would make the first pull a no-op that
      // happened to work only because the mapping existed from an earlier join.
      await _ids.write(_folderKey(groupId), folder.id.toString());
      await _ids.write('sharecode:$groupId', folder.secretCode);

      final pulled = await pullEntries(groupId);
      return JoinResult.ok(
        serverFolderId: folder.id,
        folderName: folder.folderName,
        ownerName: folder.ownerName,
        alreadyMember: already,
        pulledEntries: pulled.pulled,
      );
    } on SyncException catch (e) {
      return JoinResult.failed(_friendly(e));
    } catch (_) {
      return const JoinResult.failed('Could not join. Check your connection and try again.');
    }
  }

  /// Every group that has a server folder, pulled in turn.
  ///
  /// This is what a member's "Pull new entries now" needs: a ledger joined in an
  /// earlier launch is not in the store's in-memory list of open groups, so a
  /// pull that walked only those would never refresh it. The group ids come from
  /// the id store, which survives restarts.
  ///
  /// One ledger failing does not stop the others; the first error is reported so
  /// the UI can say something true, and the count is what did arrive.
  Future<PullResult> pullAll() async {
    final groups = await _ids.groupIds();
    var pulled = 0;
    String? firstError;
    for (final groupId in groups) {
      final r = await pullEntries(groupId);
      pulled += r.pulled;
      firstError ??= r.error;
    }
    return PullResult(pulled: pulled, error: firstError);
  }

  /// The server folder behind a local group, when it has one.
  Future<int?> folderIdFor(String groupId) async {
    final v = await _ids.read(_folderKey(groupId));
    return v == null ? null : int.tryParse(v);
  }

  /// The code to re-show for a group that is already shared.
  Future<String?> shareCodeFor(String groupId) => _ids.read('sharecode:$groupId');

  /// The local group already attached to a share code, when this device joined
  /// or shared it before. Lets Join reopen the existing ledger instead of
  /// adding a second copy under the picker.
  Future<String?> groupIdForCode(String code) async {
    final clean = code.trim();
    if (clean.isEmpty) return null;
    for (final groupId in await _ids.groupIds()) {
      if (await _ids.read('sharecode:$groupId') == clean) return groupId;
    }
    return null;
  }

  Future<List<SharedMemberRow>> membersFor(String groupId) async {
    final id = await folderIdFor(groupId);
    if (id == null) return const [];
    try {
      return await _transport.members(id);
    } on SyncException {
      return const [];
    }
  }

  /// Owner removing someone, or this device leaving.
  Future<SyncOutcome> leave(String groupId) async {
    final id = await folderIdFor(groupId);
    if (id == null) return const SyncOutcome.succeeded();
    try {
      await _transport.deactivateDevice(id, deviceId);
      return const SyncOutcome.succeeded();
    } on SyncException catch (e) {
      return SyncOutcome.failed(_friendly(e));
    }
  }

  /// Whether this device created the folder behind [groupId]. Reads the live
  /// folder row; offline it answers false, which only changes the wording of
  /// the stop-sharing confirmation.
  Future<bool> isOwnerOf(String groupId) async {
    final folderId = await folderIdFor(groupId);
    if (folderId == null) return false;
    try {
      final folder = await _transport.folderById(folderId);
      if (folder != null) return folder.ownerDeviceId == deviceId;
      final active = await _transport.members(folderId);
      return active.any((m) => m.deviceId == deviceId && m.isOwner);
    } on SyncException {
      return false;
    }
  }

  /// Stops sharing [groupId] on this phone and tells every linked phone to do
  /// the same, using only operations the deployed server grants the anon key.
  ///
  ///  * The owner: rotates the folder's six-digit code (UPDATE on
  ///    `shared_folders` is allowed). The old code no longer finds the folder,
  ///    and every member's app compares the folder's current code with the one
  ///    it joined with — on the next sync it sees the mismatch, detaches and
  ///    keeps its local copy as a Private ledger.
  ///  * A member: nothing server-side is permitted or needed (the server grants
  ///    no UPDATE on `shared_members`); this phone detaches locally and stops
  ///    sending or receiving changes, while the owner and other members keep
  ///    their copy.
  ///
  /// Detaching removes this ledger's folder, code, folder-seen marker and
  /// per-entry server-row mappings, so every later push/pull is a no-op, the
  /// ledger reads as Private, and sharing it again creates a fresh folder and
  /// code instead of reusing the retired one. Local entries are never touched.
  /// If the owner's code rotation fails (offline / refused) nothing is detached
  /// and an error is returned, so the person can retry.
  Future<SyncOutcome> stopSharing(String groupId) async {
    final folderId = await folderIdFor(groupId);
    if (folderId == null) {
      // Already detached on this phone; clear any stale code so it reads
      // Private and return.
      await _ids.remove('sharecode:$groupId');
      return const SyncOutcome.succeeded();
    }
    try {
      // Read the folder without swallowing errors: if the network is down we
      // cannot know whether this device owns the code, and guessing would let
      // an owner detach locally while the old code still works for everyone
      // else. The person retries when back online.
      final folder = await _transport.folderById(folderId);
      final owner = folder != null
          ? folder.ownerDeviceId == deviceId
          : (await _transport.members(folderId))
              .any((m) => m.deviceId == deviceId && m.isOwner);
      if (owner) {
        await _transport.setFolderCode(folderId, generateSecretCode());
      }
      await _detachLocal(groupId, folderId);
      return const SyncOutcome.succeeded();
    } on SyncException catch (e) {
      return SyncOutcome.failed(_friendly(e));
    } catch (_) {
      return const SyncOutcome.failed(
          'Could not stop sharing. Check your connection and try again.');
    }
  }

  /// True when this device is a member (not the owner) of the folder and the
  /// owner has rotated the join code since this phone joined. Detaches locally
  /// so the ledger becomes Private and no later call reaches the retired folder.
  Future<bool> _ownerStoppedSharing(String groupId, int folderId) async {
    try {
      final folder = await _transport.folderById(folderId);
      if (folder == null) return false;
      final stored = await _ids.read('sharecode:$groupId');
      if (folder.ownerDeviceId == deviceId) {
        // The owner's own folder: if its code was rotated on the server (for
        // example a previous stop-sharing attempt that stopped halfway), keep
        // the local code in step so the sheet never shows a retired code.
        if (stored != null && stored.isNotEmpty && stored != folder.secretCode) {
          await _ids.write('sharecode:$groupId', folder.secretCode);
        }
        return false;
      }
      if (stored == null || stored.isEmpty) return false;
      if (folder.secretCode == stored) return false;
      await _detachLocal(groupId, folderId);
      return true;
    } on SyncException {
      // Let the real call report the network failure.
      return false;
    }
  }

  /// Removes every local trace of the folder link, leaving the entries alone.
  Future<void> _detachLocal(String groupId, int folderId) async {
    final entryIds = await _sink.entryIdsForGroup(groupId);
    for (final id in entryIds) {
      await _ids.remove('shareentry:$id');
      await _ids.remove('dirty:$id');
    }
    for (final k in await _ids.keysStartingWith('shareentryrev:$folderId:')) {
      await _ids.remove(k);
    }
    await _ids.remove('sharefolder:$groupId');
    await _ids.remove('sharecode:$groupId');
    await _ids.remove('syncfolderid:$groupId');
    await _ids.remove('syncseen:$folderId');
  }

  // ------------------------------------------------------------- entries

  /// One push per entry at a time. An entry added and shared in the same breath
  /// used to start two pushes that both saw "no server row yet" and both
  /// inserted, leaving the other phone with a double entry.
  final Map<String, Future<SyncOutcome>> _pushAddsInFlight = {};

  /// Push one local entry. Best-effort: a failure is reported, never thrown, so
  /// the local write that already happened stays the truth on this device.
  ///
  /// Idempotent: a row already mapped to this entry, or already on the server
  /// with this entry's stable `local_entry_id` (after a backup restore dropped
  /// the mapping), is adopted instead of inserted again.
  Future<SyncOutcome> pushAdd(String groupId, LedgerEntry entry) {
    final key = '$groupId\u0000${entry.id}';
    final running = _pushAddsInFlight[key];
    if (running != null) return running;
    final f = _pushAddOnce(groupId, entry);
    _pushAddsInFlight[key] = f;
    f.then<void>(
      (_) {
        if (identical(_pushAddsInFlight[key], f)) _pushAddsInFlight.remove(key);
      },
      onError: (Object _) {
        if (identical(_pushAddsInFlight[key], f)) _pushAddsInFlight.remove(key);
      },
    );
    return f;
  }

  Future<SyncOutcome> _pushAddOnce(String groupId, LedgerEntry entry) async {
    final folderId = await folderIdFor(groupId);
    if (folderId == null) return const SyncOutcome.succeeded();
    if (await _ownerStoppedSharing(groupId, folderId)) {
      return const SyncOutcome.failed(
          'Sharing was stopped for this ledger. Your entry is saved as Private.');
    }
    try {
      // Already uploaded (or already pulled from the server): the stored
      // mapping is the truth. Pressing Share again, or refreshing the code,
      // must never upload the same entry a second time.
      final mapped = await _serverEntryIdFor(entry.id);
      if (mapped != null) {
        final rev = await _ids.read(_revKey(folderId, mapped));
        if (rev == null || rev.isEmpty) {
          await _ids.write(_revKey(folderId, mapped), entry.id);
        }
        return const SyncOutcome.succeeded();
      }

      final name = await displayName;
      final localId = await localEntryIdFor(entry.id);

      // A backup carries the ledger and its share link but not the per-entry
      // server row ids, so after a restore the mapping is missing even though
      // the row is already on the server. Find it by the stable local_entry_id
      // and adopt it rather than creating a duplicate.
      final adopted = await _findServerRowByLocalId(entry.id, folderId, localId);
      if (adopted != null) {
        await _ids.write('shareentry:${entry.id}', adopted.id.toString());
        await _ids.write(_revKey(folderId, adopted.id), entry.id);
        return const SyncOutcome.succeeded();
      }

      final row = toSharedRow(
        entry: entry,
        sharedFolderId: folderId,
        localEntryId: localId,
        actorName: name,
      );
      SharedEntryRow created;
      try {
        created = await _transport.addEntry(row);
      } on SyncException catch (e) {
        // Some deployments reject an explicit created_at. Retry once and let
        // the server stamp the time rather than losing the entry.
        if (e.statusCode == 400 || e.statusCode == 422) {
          created = await _transport.addEntry(asInsertWithoutCreatedAt(row));
        } else {
          rethrow;
        }
      }
      await _ids.write('shareentry:${entry.id}', created.id.toString());
      // The reverse index: which local entry created this server row. A pull uses
      // it to recognise its own rows; server row ids are unique, so unlike the
      // derived `local_entry_id` it cannot collide with another member's row.
      await _ids.write(_revKey(folderId, created.id), entry.id);
      await _safeEvent(addedEvent(
        folderId: folderId,
        entryId: created.id,
        actorName: name,
        entry: entry,
      ));
      return const SyncOutcome.succeeded();
    } on SyncException catch (e) {
      return SyncOutcome.failed(_friendly(e));
    } catch (_) {
      return const SyncOutcome.failed('Saved on this device. Sharing will retry later.');
    }
  }

  /// An existing live or tombstoned server row belonging to this local entry,
  /// found by its stable `local_entry_id`. Rows claimed by a different local
  /// entry through the reverse index are ignored, so a hash collision cannot
  /// steal someone else's row.
  Future<SharedEntryRow?> _findServerRowByLocalId(
    String entryId,
    int folderId,
    int localId,
  ) async {
    final rows = await _transport.entries(folderId, includeDeleted: true);
    SharedEntryRow? best;
    for (final r in rows) {
      if (r.localEntryId != localId) continue;
      final ours = await _ids.read(_revKey(folderId, r.id));
      if (ours != null && ours.isNotEmpty && ours != entryId) continue;
      if (best == null ||
          _rowActivityMs(r) > _rowActivityMs(best) ||
          (_rowActivityMs(r) == _rowActivityMs(best) && r.id < best.id)) {
        best = r;
      }
    }
    return best;
  }

  /// Push an edit to a row this device created.
  Future<SyncOutcome> pushEdit(
    String groupId,
    LedgerEntry entry, {
    LedgerEntry? before,
  }) async {
    final folderId = await folderIdFor(groupId);
    if (folderId == null) return const SyncOutcome.succeeded();
    if (await _ownerStoppedSharing(groupId, folderId)) {
      return const SyncOutcome.failed('Sharing was stopped for this ledger.');
    }
    final serverRow = await _serverRowFor(entry.id, folderId);
    if (serverRow == null) return const SyncOutcome.succeeded();
    // Marked before the call, cleared after it: if this phone goes offline the
    // marker stays, and the next pull knows its local copy is newer than the
    // server's and must not be overwritten by it.
    await _ids.write(_dirtyKey(entry.id), '1');
    try {
      final name = await displayName;
      await _transport.patchEntry(
        serverRow,
        toPatchJson(entry: entry, actorName: name),
      );
      await _ids.write(_dirtyKey(entry.id), '');
      if (before != null) {
        await _safeEvent(editedEvent(
          folderId: folderId,
          entryId: serverRow,
          actorName: name,
          before: before,
          after: entry,
        ));
      }
      return const SyncOutcome.succeeded();
    } on SyncException catch (e) {
      return SyncOutcome.failed(_friendly(e));
    }
  }

  /// Tombstone a shared row. Never deletes the row: the other device needs to
  /// see the delete before the row can go.
  Future<SyncOutcome> pushDelete(String groupId, LedgerEntry entry) async {
    final folderId = await folderIdFor(groupId);
    if (folderId == null) return const SyncOutcome.succeeded();
    if (await _ownerStoppedSharing(groupId, folderId)) {
      return const SyncOutcome.failed('Sharing was stopped for this ledger.');
    }
    final serverRow = await _serverRowFor(entry.id, folderId);
    if (serverRow == null) return const SyncOutcome.succeeded();
    try {
      final name = await displayName;
      await _transport.patchEntry(
        serverRow,
        toDeletePatchJson(
          actorName: name,
          atMs: entry.deletedAt ?? DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _safeEvent(deletedEvent(
        folderId: folderId,
        entryId: serverRow,
        actorName: name,
        entry: entry,
      ));
      return const SyncOutcome.succeeded();
    } on SyncException catch (e) {
      return SyncOutcome.failed(_friendly(e));
    }
  }

  /// Undo a delete: clear the tombstone here and on the server.
  ///
  /// The local half is what the screen shows. The push is what stops the next
  /// pull from deleting the row again and stops the other phone being told it was
  /// deleted a second time by someone who visibly restored it.
  Future<SyncOutcome> pushUndelete(String groupId, LedgerEntry entry) async {
    final folderId = await folderIdFor(groupId);
    if (folderId == null) return const SyncOutcome.succeeded();
    if (await _ownerStoppedSharing(groupId, folderId)) {
      return const SyncOutcome.failed('Sharing was stopped for this ledger.');
    }
    final serverRow = await _serverRowFor(entry.id, folderId);
    if (serverRow == null) return const SyncOutcome.succeeded();
    try {
      final name = await displayName;
      await _transport.patchEntry(serverRow, toRestorePatchJson(actorName: name));
      return const SyncOutcome.succeeded();
    } on SyncException catch (e) {
      return SyncOutcome.failed(_friendly(e));
    }
  }

  /// Pull every row of the group's folder, newest first, including tombstones
  /// so a delete made elsewhere reaches this device. Rows already present are
  /// replaced by id; nothing is ever duplicated.
  ///
  /// A row this device pushed comes back as a copy of an entry that is already
  /// here. The server's `local_entry_id` is resolved back to the local uuid that
  /// pushed it (see [pushAdd]), so the pull updates that entry instead of
  /// inserting a second one — the "owner pulls and sees everything twice" bug.
  /// Two things are kept from the local copy, because the server has no column
  /// for them: the category (a pull never resets it to "Other"), and a delete
  /// made here whose push has not reached the server yet (a dead network must
  /// not resurrect an entry the person deleted).
  Future<PullResult> pullEntries(String groupId) async {
    final folderId = await folderIdFor(groupId);
    if (folderId == null) return const PullResult(pulled: 0);
    try {
      // The owner rotates the join code when they stop sharing. A member's
      // stored code no longer matches the folder's current code: detach and
      // stop syncing, keeping the local copy as a Private ledger.
      if (await _ownerStoppedSharing(groupId, folderId)) {
        return const PullResult(
          pulled: 0,
          error: 'Sharing was stopped for this ledger. It is Private on this phone now.',
        );
      }
      // A member whose membership row was deactivated by an older client is
      // stopped the same way. A device with no member row at all is a backup
      // restored onto a new phone — it keeps pulling from the old folder.
      final members = await _transport.members(folderId, activeOnly: false);
      final mine = members.where((m) => m.deviceId == deviceId).toList();
      if (mine.isNotEmpty && !mine.any((m) => m.isActive)) {
        await _detachLocal(groupId, folderId);
        return const PullResult(
          pulled: 0,
          error: 'Sharing was stopped for this ledger. It is Private on this phone now.',
        );
      }
      final rows = await _transport.entries(folderId, includeDeleted: true);
      // An older build could upload the same entry twice (re-share, or a lost
      // mapping after backup restore). Those rows share local_entry_id and the
      // same creator. Treat them as ONE logical entry:
      //  * the identity row (one already mapped on this device, else the lowest
      //    server id) decides the local id, so it never flips between pulls;
      //  * the most recently acted-on row supplies the content and the server id
      //    used for later edits/deletes, so an edit or tombstone on either copy
      //    wins;
      //  * the other copies are not applied and their old local copies are
      //    removed below.
      // Rows from a different creator (including a hash collision) are never
      // grouped.
      final groupedRows = <String, List<SharedEntryRow>>{};
      for (final row in rows) {
        final key = _duplicateKeyFor(row);
        if (key == null) continue;
        groupedRows.putIfAbsent(key, () => []).add(row);
      }
      final logicalRows =
          <({SharedEntryRow row, SharedEntryRow identity, List<SharedEntryRow> extras})>[];
      final seenGroups = <String>{};
      for (final row in rows) {
        final key = _duplicateKeyFor(row);
        if (key == null) {
          logicalRows.add((row: row, identity: row, extras: const []));
          continue;
        }
        if (!seenGroups.add(key)) continue;
        final group = groupedRows[key]!;
        if (group.length == 1) {
          logicalRows.add((row: row, identity: row, extras: const []));
          continue;
        }
        var latest = group.first;
        for (final r in group.skip(1)) {
          if (_rowActivityMs(r) > _rowActivityMs(latest) ||
              (_rowActivityMs(r) == _rowActivityMs(latest) && r.id < latest.id)) {
            latest = r;
          }
        }
        SharedEntryRow? mapped;
        for (final r in group) {
          final rev = await _ids.read(_revKey(folderId, r.id));
          if (rev != null && rev.isNotEmpty) {
            if (mapped == null || r.id < mapped.id) mapped = r;
          }
        }
        var identity = mapped ?? group.first;
        for (final r in group) {
          if (r.id < identity.id && mapped == null) identity = r;
        }
        final extras = <SharedEntryRow>[
          for (final r in group)
            if (r.id != identity.id) r,
        ];
        logicalRows.add((row: latest, identity: identity, extras: extras));
      }
      // The first pull of a folder is the ledger arriving, not a change: a join
      // must not open onto fifty "Ravi added…" notices. Only pulls after that
      // first one can carry news.
      final firstEver = !await _sink.hasSeenFolder(folderId);
      final me = (await displayName).trim();
      var written = 0;
      for (final item in logicalRows) {
        final row = item.row;
        final resolved = await _localIdForServerRow(item.identity);
        // A resolved id is only usable when the local row it names belongs to
        // THIS ledger. Pulling folder B into group Y must never rewrite a row
        // that group X holds, even if an id somehow crossed over.
        String? localId;
        LedgerEntry? existing;
        if (resolved != null) {
          final claimed = await _sink.entryById(resolved);
          if (claimed == null || claimed.groupId == groupId) {
            localId = resolved;
            existing = claimed;
          }
        }

        // The derived id (folder + identity row) can already be taken by a row
        // in another ledger — left there by an older build, or because two
        // ledgers were restored from one backup. Adopting it would silently move
        // that row into this ledger, so the row is given an id scoped to its own
        // ledger instead. Repeated pulls derive the same scoped id, so this
        // still cannot duplicate. A copy already in this group is the same
        // entry and is updated in place.
        if (localId == null) {
          final derived = sharedLocalId(row.sharedFolderId, item.identity.id);
          final occupant = await _sink.entryById(derived);
          if (occupant != null && occupant.groupId != groupId) {
            localId = '$derived@$groupId';
            existing = await _sink.entryById(localId);
          } else {
            localId = derived;
            existing = occupant;
          }
        }
        final incoming = fromSharedRow(row, groupId: groupId, localId: localId);

        // Persist the identity both ways, so an edit or a delete of this row
        // later finds the server row it belongs to. Without this, a pulled entry
        // is editable on screen and does nothing on the server: `shareentry:<id>`
        // was only ever written by pushAdd.
        await _ids.write('shareentry:${incoming.id}', row.id.toString());
        await _ids.write(_revKey(row.sharedFolderId, row.id), incoming.id);
        if (item.identity.id != row.id) {
          await _ids.write(
            _revKey(row.sharedFolderId, item.identity.id),
            incoming.id,
          );
        }

        // An edit that has not reached the server yet wins over the server's
        // older copy, or the pull would undo the person's own change in front of
        // them. The push that is still queued (or the next one) brings the
        // server up to date instead.
        final dirty = existing != null && await _isDirty(incoming.id);

        // What the other phone did, turned into a notice the person can read.
        // This is the "cheating" guard: a row that vanished, shrank or changed
        // on the server is reported with the actor's own name and the exact
        // figures, and nothing about it depends on the other phone telling the
        // truth after the fact — it is the delete/edit the server itself recorded.
        // A row held back by an offline edit is not news: the server is simply
        // older than this device, and saying otherwise blames the other phone
        // for what the person did here.
        if (!firstEver && !dirty) {
          final notice = noticeForRow(
            row: row,
            groupId: groupId,
            localEntryId: incoming.id,
            me: me,
            before: existing,
          );
          if (notice != null) await _sink.recordNotice(notice);
        }
        if (existing == null) {
          await _sink.upsertEntry(incoming);
        } else {
          final merged = incoming.copyWith(
            categoryId: existing.categoryId,
            occurredAt: existing.occurredAt,
            deletedAt: existing.deletedAt,
          );
          await _sink.upsertEntry(
            mergeLocalWhenDirty(merged, existing, dirty: dirty),
          );
        }
        if (!dirty) await _ids.write(_dirtyKey(incoming.id), '');
        written++;
      }
      // Remove local copies of duplicate server rows this device pulled
      // before the fix, so an already-doubled ledger heals on the next pull.
      // Only the extra server-row-derived ids are touched; the identity copy
      // and any local uuid are never removed.
      for (final item in logicalRows) {
        for (final dup in item.extras) {
          final derived = sharedLocalId(dup.sharedFolderId, dup.id);
          final copy = await _sink.entryById(derived);
          if (copy != null && copy.groupId == groupId) {
            await _sink.removeEntry(derived);
          }
          final scoped = '$derived@$groupId';
          final scopedCopy = await _sink.entryById(scoped);
          if (scopedCopy != null && scopedCopy.groupId == groupId) {
            await _sink.removeEntry(scoped);
          }
        }
      }
      // Only now is the folder known to this device, so the NEXT pull is the
      // first one that can carry news.
      if (firstEver) await _sink.markFolderSeen(folderId);
      return PullResult(pulled: written);
    } on SyncException catch (e) {
      return PullResult(pulled: 0, error: _friendly(e));
    } catch (_) {
      return const PullResult(pulled: 0, error: 'Could not refresh the shared ledger.');
    }
  }

  // ------------------------------------------------------------- helpers

  /// Two server rows are copies of the same entry when they carry the same
  /// stable `local_entry_id` and were created by the same member. Rows without
  /// an id, or from different creators (including a hash collision), are never
  /// grouped.
  static String? _duplicateKeyFor(SharedEntryRow row) {
    final lid = row.localEntryId;
    if (lid == null) return null;
    return '$lid\u0000${row.createdBy.trim().toLowerCase()}';
  }

  /// When this row was last acted on, for picking the surviving copy of a
  /// duplicate. A tombstone or edit is newer than the original insert.
  static int _rowActivityMs(SharedEntryRow row) {
    var latest = 0;
    for (final ms in [
      msFromIso(row.createdAt),
      msFromIso(row.updatedAt),
      msFromIso(row.deletedAt),
    ]) {
      if (ms != null && ms > latest) latest = ms;
    }
    return latest;
  }

  /// The stable integer the server stores in `local_entry_id`, derived once
  /// from the entry's uuid and then persisted. Two calls always agree, and a
  /// reinstall that keeps the database keeps the id.
  Future<int> localEntryIdFor(String entryId) async {
    final stored = await _ids.read(_idKey(entryId));
    if (stored != null) {
      final n = int.tryParse(stored);
      if (n != null) return n;
    }
    final n = deriveLocalEntryId(entryId);
    await _ids.write(_idKey(entryId), n.toString());
    return n;
  }

  /// The local folder id stored on the server. The old app sent the row id of
  /// its integer folder; here the group uuid has no integer, so a stable one is
  /// derived once and kept, the same way entry ids are.
  Future<int> localFolderIdFor(String groupId) async {
    final stored = await _ids.read('syncfolderid:$groupId');
    if (stored != null) {
      final n = int.tryParse(stored);
      if (n != null) return n;
    }
    final n = deriveLocalEntryId('folder:$groupId');
    await _ids.write('syncfolderid:$groupId', n.toString());
    return n;
  }

  Future<int?> _serverEntryIdFor(String entryId) async {
    final v = await _ids.read('shareentry:$entryId');
    return v == null ? null : int.tryParse(v);
  }

  /// The server row for a local entry, in [folderId], by any route available.
  ///
  /// A row this device pushed has `shareentry:` written at push time; a row this
  /// device pulled has it written at pull time; a row that predates both is found
  /// through the derived `syncid:` mapping. All three are needed because the
  /// person can edit any row they can see, and silently patching nothing is the
  /// worst possible answer.
  Future<int?> _serverRowFor(String entryId, int folderId) async {
    final direct = await _serverEntryIdFor(entryId);
    if (direct != null) return direct;
    final localId = await _ids.read(_idKey(entryId));
    if (localId == null) return null;
    try {
      final rows = await _transport.entries(folderId, includeDeleted: true);
      for (final r in rows) {
        if (r.localEntryId?.toString() != localId) continue;
        final ours = await _ids.read(_revKey(folderId, r.id));
        if (ours == null || ours == entryId) {
          // Remember it, so the next edit is a single lookup.
          await _ids.write('shareentry:$entryId', r.id.toString());
          await _ids.write(_revKey(folderId, r.id), entryId);
          return r.id;
        }
      }
    } on SyncException {
      return null;
    }
    return null;
  }

  /// The local uuid a server row belongs to, or null when it is someone else's.
  ///
  /// Cheapest first: the reverse index written by [pushAdd] (keyed by the
  /// server's own unique row id), then the derived `local_entry_id` mapped back
  /// through `syncid:`, which covers rows this install pushed once and rows
  /// another member pushed from a device that shares the id space.
  ///
  /// The derived id is a 50-bit hash, so a collision between two members is
  /// possible in principle but overwhelmingly unlikely; when it happens, the
  /// pull updates a local row with the other member's amount instead of adding
  /// a second row. That is the deliberate trade: showing one wrong row is worse
  /// than showing two, but the two-row case is what the person reported, and the
  /// reverse index makes it impossible for rows this device pushed.
  Future<String?> _localIdForServerRow(SharedEntryRow row) async {
    final key = _revKey(row.sharedFolderId, row.id);
    final direct = await _ids.read(key);
    if (direct != null && direct.isNotEmpty) return direct;
    final localId = row.localEntryId;
    if (localId == null) return null;
    for (final sk in await _ids.keysStartingWith('syncid:')) {
      if (await _ids.read(sk) != localId.toString()) continue;
      final uuid = sk.substring('syncid:'.length);
      // The derived id is a hash, so another member can land on the same one.
      // This device already knows which server row its own entry became; if that
      // is a different row, this one is theirs and must not overwrite it.
      final claimedBy = await _ids.read('shareentry:$uuid');
      if (claimedBy != null && claimedBy.isNotEmpty && claimedBy != row.id.toString()) {
        return null;
      }
      return uuid;
    }
    return null;
  }

  /// The reverse index key, scoped by folder as well as server row.
  ///
  /// Server row ids are unique in the real table, so the folder is not needed
  /// there — but scoping it costs nothing and makes the mapping correct even when
  /// two folders are served by something that numbers rows per folder, which is
  /// exactly what a fake transport and a restored database can do.
  static String _revKey(int folderId, int serverRowId) =>
      'shareentryrev:$folderId:$serverRowId';

  Future<void> _safeEvent(SyncEventRow e) async {
    try {
      await _transport.addEvent(e);
    } on SyncException {
      // The audit trail is a nicety; losing one event must not fail an entry.
    }
  }

  String _friendly(SyncException e) => switch (e.statusCode) {
        401 || 403 => 'Not allowed — the share key was refused.',
        404 => 'That folder no longer exists.',
        final int n when n >= 500 =>
          'The sync server is busy. Your entry is saved here; try again later.',
        _ when e.message.isNotEmpty => e.message,
        _ => 'Could not reach the sync server.',
      };
}

class PullResult {
  final int pulled;
  final String? error;
  const PullResult({required this.pulled, this.error});
}

/// 6 digits, client-side, as the old app generated them.
String generateSecretCode([int? seed]) {
  final n = seed ?? DateTime.now().microsecondsSinceEpoch;
  final mixed = (n * 2654435761) & 0x7fffffff;
  return (100000 + mixed % 900000).toString();
}

/// A stable positive int under 2^50 for a uuid-shaped string. FNV-1a over the
/// code units: deterministic, no dart:math randomness, no collisions in a
/// realistic ledger (and persisted, so even a collision would not drift).
int deriveLocalEntryId(String source) {
  var hash = 0xcbf29ce484222325;
  for (final unit in source.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFF;
  }
  final v = hash % 1125899906842624; // 2^50
  return v == 0 ? 1 : v;
}
