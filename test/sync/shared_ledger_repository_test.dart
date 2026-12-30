// The repository against a fake transport: sharing, joining, pushing, pulling,
// and the one rule that matters most — no network never blocks a local write.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/sync_mapper.dart';
import 'package:ledgercalc/src/sync/sync_models.dart';
import 'package:ledgercalc/src/data/notice.dart';
import 'package:ledgercalc/src/sync/sync_transport.dart';

import 'fake_transport.dart';

/// Collects what a pull would have written to the local ledger.
class ListSink implements SharedEntrySink {
  final List<LedgerEntry> rows = [];

  @override
  Future<void> upsertEntry(LedgerEntry entry) async {
    rows.removeWhere((e) => e.id == entry.id);
    rows.add(entry);
  }

  @override
  Future<LedgerEntry?> entryById(String id) async {
    for (final e in rows) {
      if (e.id == id) return e;
    }
    return null;
  }

  @override
  Future<void> removeEntry(String id) async {
    rows.removeWhere((e) => e.id == id);
  }

  @override
  Future<List<String>> entryIdsForGroup(String groupId) async =>
      rows.where((e) => e.groupId == groupId).map((e) => e.id).toList();

  final List<SyncNotice> notices = [];
  final Set<int> seenFolders = {};

  @override
  Future<void> recordNotice(SyncNotice notice) async => notices.add(notice);

  @override
  Future<bool> hasSeenFolder(int folderId) async => seenFolders.contains(folderId);

  @override
  Future<void> markFolderSeen(int folderId) async => seenFolders.add(folderId);
}

void main() {
  late FakeTransport net;
  late MemoryIdStore ids;
  late ListSink sink;
  late SharedLedgerRepository repo;
  late LedgerGroup petrol;

  setUp(() {
    net = FakeTransport();
    ids = MemoryIdStore();
    sink = ListSink();
    repo = SharedLedgerRepository(
      transport: net,
      ids: ids,
      sink: sink,
      deviceId: 'device-A',
      displayName: 'Sri',
    );
    petrol = const LedgerGroup(id: 'g1', name: 'Petrol', createdAt: 1);
  });

  LedgerEntry e({
    String id = 'e1',
    EntryType type = EntryType.expense,
    int cents = 16000,
    String note = 'petrol',
  }) =>
      LedgerEntry(
        id: id,
        groupId: 'g1',
        type: type,
        amountCents: cents,
        categoryId: 'transport',
        note: note,
        expression: '160',
        occurredAt: 1752486747000,
      );

  group('share', () {
    test('creates a folder with a 6-digit code and the owner as member', () async {
      final r = await repo.shareGroup(petrol, currency: '₹');
      expect(r.ok, isTrue);
      expect(r.code, matches(RegExp(r'^\d{6}$')));
      expect(net.folders, hasLength(1));
      expect(net.folders.first.permission, 'full');
      expect(net.folders.first.ownerDeviceId, 'device-A');
      expect(net.members_, hasLength(1));
      expect(net.members_.first.isOwner, isTrue);
      expect(net.folders.first.currency, '₹');
    });

    test('sharing twice reuses the folder instead of making a second', () async {
      final first = await repo.shareGroup(petrol);
      final second = await repo.shareGroup(petrol);
      expect(second.code, first.code);
      expect(net.folders, hasLength(1));
    });

    test('without a name it refuses before touching the network', () async {
      final anon = SharedLedgerRepository(
        transport: net,
        ids: ids,
        sink: sink,
        deviceId: 'device-A',
        displayName: '  ',
      );
      final r = await anon.shareGroup(petrol);
      expect(r.ok, isFalse);
      expect(r.error, contains('name'));
      expect(net.calls, isEmpty);
    });

    test('a dead network is reported, not thrown', () async {
      net.failWith = const SyncException('offline');
      final r = await repo.shareGroup(petrol);
      expect(r.ok, isFalse);
      expect(r.error, isNotNull);
    });
  });

  group('join', () {
    setUp(() {
      net.folders.add(const SharedFolderRow(
        id: 1,
        localFolderId: 9,
        folderName: 'petrol',
        secretCode: '979616',
        ownerDeviceId: 'device-owner',
        ownerName: 'Owner',
        currency: '₹',
      ));
    });

    test('a bad shape is refused locally', () async {
      final r = await repo.joinByCode('12ab', groupId: 'g2');
      expect(r.ok, isFalse);
      expect(net.calls, isEmpty);
    });

    test('an unknown code says so', () async {
      final r = await repo.joinByCode('111111', groupId: 'g2');
      expect(r.ok, isFalse);
      expect(r.error, contains('code'));
    });

    test('joining your own folder is refused', () async {
      final mine = SharedLedgerRepository(
        transport: net,
        ids: ids,
        sink: sink,
        deviceId: 'device-owner',
        displayName: 'Owner',
      );
      final r = await mine.joinByCode('979616', groupId: 'g2');
      expect(r.ok, isFalse);
    });

    test('joining adds a member, bumps used_count and pulls rows', () async {
      net.entryRows.add(const SharedEntryRow(
        id: 11,
        sharedFolderId: 1,
        localEntryId: 5,
        amount: -160.0,
        label: 'petrol',
        expression: '160',
        createdBy: 'Owner',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));

      final r = await repo.joinByCode('979616', groupId: 'g2');
      expect(r.ok, isTrue);
      expect(r.folderName, 'petrol');
      expect(r.pulledEntries, 1);
      expect(net.members_.any((m) => m.deviceId == 'device-A'), isTrue);
      expect(net.folders.first.usedCount, 1);
      expect(sink.rows.single.groupId, 'g2');
      expect(sink.rows.single.amountCents, 16000);
      expect(sink.rows.single.type, EntryType.expense);
      expect(sink.rows.single.categoryId, isNull);
    });

    test('joining twice does not add a second member', () async {
      await repo.joinByCode('979616', groupId: 'g2');
      final again = await repo.joinByCode('979616', groupId: 'g3');
      expect(again.alreadyMember, isTrue);
      expect(net.members_.where((m) => m.deviceId == 'device-A'), hasLength(1));
    });
  });

  group('push', () {
    setUp(() async {
      await repo.shareGroup(petrol);
    });

    test('an add sends a signed amount and an audit event', () async {
      final r = await repo.pushAdd('g1', e());
      expect(r.ok, isTrue);
      expect(net.entryRows.single.amount, -160.0);
      expect(net.entryRows.single.label, 'petrol');
      expect(net.events.single.eventType, 'added');
    });

    test('pushing the same entry twice, even at once, writes one server row',
        () async {
      await Future.wait([repo.pushAdd('g1', e()), repo.pushAdd('g1', e())]);
      await repo.pushAdd('g1', e());
      expect(net.entryRows, hasLength(1),
          reason: 'a double tap on Share must not create a second copy');
      expect(net.events.where((ev) => ev.eventType == 'added'), hasLength(1));
    });

    test('a lost entry mapping adopts the existing server row by local_entry_id',
        () async {
      await repo.pushAdd('g1', e());
      expect(net.entryRows, hasLength(1));
      // A backup keeps the ledger and its share link, but none of the sync
      // mapping keys. Re-sharing after a restore must find the existing row,
      // not insert another one with the same local_entry_id.
      ids.values.removeWhere((k, _) =>
          k.startsWith('shareentry') || k.startsWith('syncid:'));
      await repo.pushAdd('g1', e());
      expect(net.entryRows, hasLength(1));
      expect(net.entryRows.single.label, 'petrol');
    });

    test('income is pushed with a positive amount', () async {
      await repo.pushAdd('g1', e(id: 'e2', type: EntryType.income, cents: 500000));
      final row = net.entryRows.firstWhere((r) => r.amount > 0);
      expect(row.amount, 5000.0);
    });

    test('a rejected explicit created_at retries without it', () async {
      net.rejectExplicitCreatedAt = true;
      final r = await repo.pushAdd('g1', e());
      expect(r.ok, isTrue);
      expect(net.entryRows, hasLength(1));
      expect(net.entryRows.single.createdAt, isNotNull); // server defaulted it
    });

    test('a dead network reports failure and throws nothing', () async {
      net.failWith = const SyncException('offline');
      final r = await repo.pushAdd('g1', e());
      expect(r.ok, isFalse);
    });

    test('an edit patches the row created for it', () async {
      await repo.pushAdd('g1', e());
      final edited = e(cents: 25000, note: 'diesel');
      final r = await repo.pushEdit('g1', edited, before: e());
      expect(r.ok, isTrue);
      expect(net.entryRows.single.amount, -250.0);
      expect(net.entryRows.single.label, 'diesel');
      expect(net.events.last.eventType, 'edited');
      expect(net.events.last.oldAmount, -160.0);
    });

    test('a delete tombstones the server row and keeps it', () async {
      await repo.pushAdd('g1', e());
      final tombstone = e().copyWith(deletedAt: 1752486747525);
      final r = await repo.pushDelete('g1', tombstone);
      expect(r.ok, isTrue);
      expect(net.entryRows, hasLength(1));
      expect(net.entryRows.single.deletedAt, isNotNull);
      expect(net.events.last.eventType, 'deleted');
    });

    test('an unshared group pushes nothing and is not an error', () async {
      final other = const LedgerGroup(id: 'private', name: 'Private');
      final r = await repo.pushAdd(other.id, e());
      expect(r.ok, isTrue);
      expect(net.calls.where((c) => c.startsWith('addEntry')), isEmpty);
    });
  });

  group('pull', () {
    setUp(() async {
      await repo.shareGroup(petrol);
    });

    test('replacing the same server row twice leaves one local row', () async {
      net.entryRows.add(const SharedEntryRow(
        id: 11,
        sharedFolderId: 1,
        localEntryId: 5,
        amount: -160.0,
        label: 'petrol',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      await repo.pullEntries('g1');
      await repo.pullEntries('g1');
      expect(sink.rows, hasLength(1));
    });

    test('a tombstone pulled from the server arrives as a deleted row', () async {
      net.entryRows.add(const SharedEntryRow(
        id: 12,
        sharedFolderId: 1,
        localEntryId: 6,
        amount: -10.0,
        label: 'tea',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
        deletedAt: '2026-07-15T10:00:00.000000+00:00',
      ));
      await repo.pullEntries('g1');
      expect(sink.rows.single.deletedAt, isNotNull);
    });

    test('a failed pull reports an error and writes nothing', () async {
      net.failWith = const SyncException('offline');
      final r = await repo.pullEntries('g1');
      expect(r.error, isNotNull);
      expect(sink.rows, isEmpty);
    });

    test('a row this device pushed comes back onto its own id, not a new one', () async {
      // Push, which is what writes the reverse index.
      await repo.pushAdd('g1', e(id: 'mine'));
      expect(net.entryRows, hasLength(1));

      await repo.pullEntries('g1');

      // One row: the pulled copy landed on 'mine', the uuid that pushed it.
      expect(sink.rows, hasLength(1));
      expect(sink.rows.single.id, 'mine');
      expect(sink.rows.single.amountCents, 16000);
    });

    test('a row from another device is inserted under its own derived id', () async {
      // No reverse index entry, no `syncid:` key: nothing on this device claims it.
      net.entryRows.add(const SharedEntryRow(
        id: 31,
        sharedFolderId: 1,
        localEntryId: 99001,
        amount: -250.0,
        label: 'their petrol',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      await repo.pullEntries('g1');
      expect(sink.rows.single.id, sharedLocalId(1, 31));
      expect(sink.rows.single.note, 'their petrol');
      expect(sink.rows.single.type, EntryType.expense);
    });

    test('two server copies of one entry pull as one row and clean the old duplicate',
        () async {
      // An older build re-shared the ledger and uploaded the same entry twice:
      // same local_entry_id, same creator, two server row ids.
      net.entryRows.addAll(const [
        SharedEntryRow(
          id: 41,
          sharedFolderId: 1,
          localEntryId: 777,
          amount: -320.0,
          label: 'dinner',
          expression: '320',
          createdBy: 'Ravi',
          createdAt: '2026-07-14T10:00:00.000000+00:00',
        ),
        SharedEntryRow(
          id: 42,
          sharedFolderId: 1,
          localEntryId: 777,
          amount: -320.0,
          label: 'dinner',
          expression: '320',
          createdBy: 'Ravi',
          createdAt: '2026-07-14T10:00:00.000000+00:00',
        ),
      ]);
      // This phone already pulled both copies under the old build.
      await sink.upsertEntry(e(id: sharedLocalId(1, 41), note: 'dinner'));
      await sink.upsertEntry(e(id: sharedLocalId(1, 42), note: 'dinner'));

      await repo.pullEntries('g1');
      await repo.pullEntries('g1');

      expect(sink.rows, hasLength(1),
          reason: 'one real entry must show once, not twice');
      expect(sink.rows.single.id, sharedLocalId(1, 41));
    });

    test('a delete on one copy of a duplicated entry wins and is reported', () async {
      net.entryRows.addAll(const [
        SharedEntryRow(
          id: 41,
          sharedFolderId: 1,
          localEntryId: 777,
          amount: -320.0,
          label: 'dinner',
          expression: '320',
          createdBy: 'Ravi',
          createdAt: '2026-07-14T10:00:00.000000+00:00',
        ),
        SharedEntryRow(
          id: 42,
          sharedFolderId: 1,
          localEntryId: 777,
          amount: -320.0,
          label: 'dinner',
          expression: '320',
          createdBy: 'Ravi',
          createdAt: '2026-07-14T10:00:00.000000+00:00',
          updatedAt: '2026-07-14T11:00:00.000000+00:00',
          deletedAt: '2026-07-14T11:00:00.000000+00:00',
          deletedBy: 'Ravi',
        ),
      ]);
      // This phone already held the live copy under the stable identity id.
      await sink.upsertEntry(e(id: sharedLocalId(1, 41), note: 'dinner'));

      await repo.pullEntries('g1');

      expect(sink.rows, hasLength(1));
      expect(sink.rows.single.deletedAt, isNotNull,
          reason: 'the tombstone on the newer copy must win');
      final deleted = sink.notices
          .where((n) => n.kind == SyncNoticeKind.deleted)
          .toList();
      expect(deleted, hasLength(1));
      expect(deleted.single.entryLocalId, sharedLocalId(1, 41));
    });

    test('a second device\'s row does not overwrite the local one it happens to hash to', () async {
      await repo.pushAdd('g1', e(id: 'mine'));
      final mineLocalId = await repo.localEntryIdFor('mine');
      // Another member's row that derived the same local_entry_id. The reverse
      // index is keyed by server row id, so this cannot masquerade as ours.
      net.entryRows.add(SharedEntryRow(
        id: 77,
        sharedFolderId: 1,
        localEntryId: mineLocalId,
        amount: -1.0,
        label: 'collision',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      await repo.pullEntries('g1');

      final ids = sink.rows.map((r) => r.id).toSet();
      expect(ids, contains('mine'), reason: 'the local row is still the local row');
      expect(ids, contains(sharedLocalId(1, 77)), reason: 'the other row is added');
      expect(sink.rows.firstWhere((r) => r.id == 'mine').amountCents, 16000,
          reason: 'the local amount must not be replaced by theirs');
    });
  });

  group('ids', () {
    test('local_entry_id is derived once and then read back', () async {
      final a = await repo.localEntryIdFor('e1');
      final b = await repo.localEntryIdFor('e1');
      expect(a, b);
      expect(ids.values['syncid:e1'], a.toString());
    });

    test('a persisted id survives a new repository on the same store', () async {
      final a = await repo.localEntryIdFor('e1');
      final second = SharedLedgerRepository(
        transport: net,
        ids: ids,
        sink: sink,
        deviceId: 'device-A',
        displayName: 'Sri',
      );
      expect(await second.localEntryIdFor('e1'), a);
    });

    test('two entries never share an id', () async {
      final a = await repo.localEntryIdFor('e1');
      final b = await repo.localEntryIdFor('e2');
      expect(a, isNot(b));
    });
  });

  group('the server schema is never asked to change', () {
    test('the payload carries only columns that exist today', () async {
      await repo.shareGroup(petrol);
      await repo.pushAdd('g1', e());
      final row = net.entryRows.single;
      final keys = row.toInsertJson().keys.toSet();
      expect(
        keys.difference({
          'shared_folder_id',
          'local_entry_id',
          'amount',
          'label',
          'expression',
          'created_by',
          'created_at',
          'deleted_at',
          'deleted_by',
        }),
        isEmpty,
        reason: 'no invented columns',
      );
      expect(keys.contains('category_id'), isFalse);
    });
  });
}
