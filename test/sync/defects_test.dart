// The four defects reported against sync, each pinned by a test that fails on
// the code that shipped before them.
//
//  1. a name typed after launch is the name that shares, not the launch-time one
//  2. pullAll pulls every shared ledger, including ones joined in an earlier run
//  3. a pulled row can be edited and deleted on the server (identity agrees)
//  4. a pull lands only in its own ledger, never across groups
//  plus: sharing twice can never create a second server folder for one ledger
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/sync_mapper.dart';
import 'package:ledgercalc/src/data/notice.dart';
import 'package:ledgercalc/src/sync/sync_models.dart';
import 'package:ledgercalc/src/sync/sync_transport.dart';

import 'fake_transport.dart';

/// A sink that keeps every row, so "one row or two" is a fact, not a guess.
class MapSink implements SharedEntrySink {
  final Map<String, LedgerEntry> rows = {};

  @override
  Future<void> upsertEntry(LedgerEntry entry) async {
    // Replace by id, exactly as the database does.
    rows[entry.id] = entry;
  }

  @override
  Future<LedgerEntry?> entryById(String id) async => rows[id];

  @override
  Future<void> removeEntry(String id) async {
    rows.remove(id);
  }

  @override
  Future<List<String>> entryIdsForGroup(String groupId) async =>
      rows.values.where((e) => e.groupId == groupId).map((e) => e.id).toList();

  /// What this sink was told about the other phone, in order.
  final List<SyncNotice> notices = [];

  @override
  Future<void> recordNotice(SyncNotice notice) async {
    if (!notices.any((n) => n.id == notice.id)) notices.add(notice);
  }

  final Set<int> _seenFolders = {};

  @override
  Future<bool> hasSeenFolder(int folderId) async => _seenFolders.contains(folderId);

  @override
  Future<void> markFolderSeen(int folderId) async => _seenFolders.add(folderId);

  List<LedgerEntry> inGroup(String groupId) =>
      rows.values.where((e) => e.groupId == groupId).toList();
}

void main() {
  late FakeTransport net;
  late MemoryIdStore ids;
  late MapSink sink;

  SharedLedgerRepository repoFor({
    String name = '',
    String deviceId = 'device-A',
    Future<String> Function()? provider,
  }) =>
      SharedLedgerRepository(
        transport: net,
        ids: ids,
        sink: sink,
        deviceId: deviceId,
        displayName: name,
        displayNameProvider: provider,
      );

  setUp(() {
    net = FakeTransport();
    ids = MemoryIdStore();
    sink = MapSink();
  });

  const petrol = LedgerGroup(id: 'g1', name: 'Petrol', createdAt: 1);
  const home = LedgerGroup(id: 'g2', name: 'Home', createdAt: 2);

  LedgerEntry entry({
    String id = 'e1',
    String groupId = 'g1',
    EntryType type = EntryType.expense,
    int cents = 16000,
    String note = 'petrol',
  }) =>
      LedgerEntry(
        id: id,
        groupId: groupId,
        type: type,
        amountCents: cents,
        categoryId: 'transport',
        note: note,
        expression: '160',
        occurredAt: 1752486747000,
      );

  // ---------------------------------------------------------------- defect 1

  group('the display name is read when it is needed, not at launch', () {
    test('a name saved after the repository was built is the name used', () async {
      // Built at launch, with the name still empty — exactly what the app did
      // when the repository was made before Settings was ever opened.
      final repo = repoFor();

      // The person types their name a moment later.
      await ids.write('display_name', 'Sri Aravindan');

      final share = await repo.shareGroup(petrol);
      expect(share.ok, isTrue, reason: share.error ?? '');
      expect(net.folders.single.ownerName, 'Sri Aravindan',
          reason: 'the folder must carry the name as it is now');
      expect(net.members_.single.displayName, 'Sri Aravindan');
    });

    test('a name typed later is used for joining too', () async {
      // Someone else's folder exists.
      final owner = repoFor(name: 'Owner');
      await owner.shareGroup(home);
      final code = net.folders.single.secretCode;

      final joiner = repoFor(deviceId: 'device-B');
      await ids.write('display_name', 'Visga');
      final join = await joiner.joinByCode(code, groupId: 'g2');
      expect(join.ok, isTrue, reason: join.error ?? '');
      expect(
        net.members_.any((m) => m.displayName == 'Visga'),
        isTrue,
        reason: 'the member row must carry the current name',
      );
    });

    test('an injected provider wins, so the UI can supply it without a setting', () async {
      var current = 'First';
      final repo = repoFor(provider: () async => current);

      await repo.shareGroup(petrol);
      expect(net.folders.single.ownerName, 'First');

      // The person renames themselves; the same repository object is kept.
      current = 'Second';
      // A second share on the same group re-shows the stored code rather than
      // creating a folder; the audit trail of the next entry carries the new name.
      await repo.pushAdd('g1', entry());
      expect(net.events.single.actorName, 'Second');
    });

    test('with no name anywhere, sharing still refuses in plain words', () async {
      final repo = repoFor();
      final share = await repo.shareGroup(petrol);
      expect(share.ok, isFalse);
      expect(share.error, contains('Set your name'));
      expect(net.folders, isEmpty, reason: 'nothing reaches the server');
    });

    test('the constructor still accepts a name, for callers that have one', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      expect(net.folders.single.ownerName, 'Sri');
    });
  });

  // ---------------------------------------------------------------- defect 2

  group('a refresh pulls every shared ledger', () {
    test('two shared folders are both pulled in one call', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      await repo.shareGroup(home);
      expect(net.folders, hasLength(2));

      // Each folder gets one row from the other side.
      final petrolFolder = net.folders[0].id;
      final homeFolder = net.folders[1].id;
      net.entryRows.add(SharedEntryRow(
        id: 101,
        sharedFolderId: petrolFolder,
        localEntryId: 900001,
        amount: -160.0,
        label: 'petrol money',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      net.entryRows.add(SharedEntryRow(
        id: 102,
        sharedFolderId: homeFolder,
        localEntryId: 900002,
        amount: -250.0,
        label: 'home money',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));

      final r = await repo.pullAll();
      expect(r.pulled, 2, reason: 'one row from each folder');
      expect(sink.rows.values.any((e) => e.note == 'petrol money'), isTrue);
      expect(sink.rows.values.any((e) => e.note == 'home money'), isTrue);
    });

    test('a ledger joined in an earlier run is still pulled now', () async {
      // A join writes the mapping into the id store; the in-memory list of open
      // ledgers knows nothing about it, which is exactly the old bug.
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      final code = net.folders.single.secretCode;

      final joiner = repoFor(name: 'Visga', deviceId: 'device-B');
      final join = await joiner.joinByCode(code, groupId: 'joined-group');
      expect(join.ok, isTrue, reason: join.error ?? '');

      // The owner adds something after the join.
      net.entryRows.add(SharedEntryRow(
        id: 202,
        sharedFolderId: net.folders.single.id,
        localEntryId: 900003,
        amount: -99.0,
        label: 'later row',
        createdAt: '2026-07-15T09:52:27.525861+00:00',
      ));

      final r = await joiner.pullAll();
      expect(r.pulled, greaterThan(0));
      expect(sink.rows.values.any((e) => e.note == 'later row'), isTrue,
          reason: 'a ledger from an earlier run must refresh too');
    });

    test('pullAll reports the first failure without stopping the others', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      await repo.shareGroup(home);
      net.failWith = const SyncException('No internet connection.');
      final r = await repo.pullAll();
      expect(r.pulled, 0);
      expect(r.error, isNotNull);
    });

    test('groupIds finds every folder backed by a local ledger', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      await repo.shareGroup(home);
      final found = await ids.groupIds();
      expect(found, containsAll(['g1', 'g2']));
      expect(found, isNot(contains('sharefolder:')));
    });
  });

  // ---------------------------------------------------------------- defect 3

  group('a pulled row has an identity its pushes can use', () {
    test('a second pull of the same server row leaves exactly one local row', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      net.entryRows.add(const SharedEntryRow(
        id: 7,
        sharedFolderId: 1,
        localEntryId: 900010,
        amount: -160.0,
        label: 'petrol',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));

      await repo.pullEntries('g1');
      expect(sink.rows, hasLength(1));
      await repo.pullEntries('g1');
      expect(sink.rows, hasLength(1), reason: 'two pulls, one row');
    });

    test('editing a pulled row patches the server row it came from', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      net.entryRows.add(const SharedEntryRow(
        id: 7,
        sharedFolderId: 1,
        localEntryId: 900010,
        amount: -160.0,
        label: 'petrol',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      await repo.pullEntries('g1');

      final pulled = sink.rows.values.single;
      final edited = pulled.copyWith(amountCents: 25000, note: 'diesel');
      final r = await repo.pushEdit('g1', edited, before: pulled);

      expect(r.ok, isTrue);
      final patch = net.calls.where((c) => c.startsWith('patchEntry')).toList();
      expect(patch, isNotEmpty,
          reason: 'an edit to a pulled row must reach the server, not be dropped');
      expect(patch.single, startsWith('patchEntry:7:'),
          reason: 'it must patch the row this entry was pulled from');
      expect(net.entryRows.single.label, 'diesel');
      expect(net.entryRows.single.amount, -250.0);
    });

    test('deleting a pulled row tombstones the server row it came from', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      net.entryRows.add(const SharedEntryRow(
        id: 8,
        sharedFolderId: 1,
        localEntryId: 900011,
        amount: -50.0,
        label: 'tea',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      await repo.pullEntries('g1');

      final pulled = sink.rows.values.single;
      final tombstone = pulled.copyWith(deletedAt: 1752486747525);
      final r = await repo.pushDelete('g1', tombstone);

      expect(r.ok, isTrue);
      expect(net.entryRows.single.deletedAt, isNotNull,
          reason: 'the other phone must learn about the delete');
      expect(net.events.last.eventType, 'deleted');
    });

    test('a pull writes the mapping both ways, so the next edit is a lookup', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      net.entryRows.add(const SharedEntryRow(
        id: 9,
        sharedFolderId: 1,
        localEntryId: 900012,
        amount: -10.0,
        label: 'bus',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      await repo.pullEntries('g1');

      final localId = sink.rows.keys.single;
      expect(ids.values['shareentry:$localId'], '9');
      expect(ids.values['shareentryrev:1:9'], localId);
    });

    test('a row that predates the mapping is still found through local_entry_id', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      // A row stored on the server by an older build: no shareentry key locally.
      final localId = await repo.localEntryIdFor('old-entry');
      net.entryRows.add(SharedEntryRow(
        id: 44,
        sharedFolderId: 1,
        localEntryId: localId,
        amount: -75.0,
        label: 'old',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));

      final r = await repo.pushEdit(
        'g1',
        entry(id: 'old-entry', cents: 8000, note: 'older'),
      );
      expect(r.ok, isTrue);
      expect(net.entryRows.single.label, 'older');
      expect(net.entryRows.single.amount, -80.0);
    });
  });

  // ---------------------------------------------------------------- defect 4

  group('a pull lands only in its own ledger', () {
    test('two folders with the same server row id never share a local row', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      await repo.shareGroup(home);

      // The same numeric row id in both folders, which is what a restored or
      // per-folder-numbered database looks like.
      net.entryRows.add(SharedEntryRow(
        id: 5,
        sharedFolderId: net.folders[0].id,
        localEntryId: 900020,
        amount: -160.0,
        label: 'from petrol',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      net.entryRows.add(SharedEntryRow(
        id: 5,
        sharedFolderId: net.folders[1].id,
        localEntryId: 900021,
        amount: -250.0,
        label: 'from home',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));

      await repo.pullEntries('g1');
      await repo.pullEntries('g2');

      expect(sink.rows, hasLength(2), reason: 'one row per folder, not one total');
      final petrolRows = sink.inGroup('g1');
      final homeRows = sink.inGroup('g2');
      expect(petrolRows, hasLength(1));
      expect(homeRows, hasLength(1));
      expect(petrolRows.single.note, 'from petrol');
      expect(homeRows.single.note, 'from home');
      expect(petrolRows.single.amountCents, 16000, reason: 'no cross-contamination');
      expect(homeRows.single.amountCents, 25000);
    });

    test('pulling one ledger never rewrites a row in another', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      await repo.shareGroup(home);

      // Put a row in g1 by hand, then pull a folder whose derived id would hash
      // onto it if identity were not scoped by ledger.
      final homeFolder = net.folders[1].id;
      final ownId = sharedLocalId(homeFolder, 777);
      await sink.upsertEntry(entry(id: ownId, groupId: 'g1', note: 'mine in petrol'));

      net.entryRows.add(SharedEntryRow(
        id: 777,
        sharedFolderId: homeFolder,
        localEntryId: 900022,
        amount: -320.0,
        label: 'theirs in home',
        createdAt: '2026-07-14T09:52:27.525861+00:00',
      ));
      await repo.pullEntries('g2');

      final mine = await sink.entryById(ownId);
      expect(mine!.groupId, 'g1', reason: 'the other ledger keeps its own row');
      expect(mine.note, 'mine in petrol');
      expect(sink.inGroup('g2'), hasLength(1));
    });

    test('joining puts the mapping in place before the first pull', () async {
      final owner = repoFor(name: 'Owner');
      await owner.shareGroup(home);
      await owner.pushAdd('g2', entry(groupId: 'g2', note: 'already there'));
      final code = net.folders.single.secretCode;

      final joiner = repoFor(name: 'Visga', deviceId: 'device-B');
      final join = await joiner.joinByCode(code, groupId: 'fresh-group');
      expect(join.ok, isTrue, reason: join.error ?? '');
      expect(join.pulledEntries, 1,
          reason: 'a first join must deliver the rows that already exist');
      expect(sink.inGroup('fresh-group'), hasLength(1));
    });
  });

  // ------------------------------------------------------- one folder per group

  group('sharing creates at most one folder per ledger', () {
    test('a second share reuses the stored folder without asking the server', () async {
      final repo = repoFor(name: 'Sri');
      final first = await repo.shareGroup(petrol);
      final callsAfterFirst = net.calls.length;

      final second = await repo.shareGroup(petrol);
      expect(second.ok, isTrue);
      expect(second.code, first.code);
      expect(second.serverFolderId, first.serverFolderId);
      expect(net.folders, hasLength(1));
      expect(net.calls.length, callsAfterFirst,
          reason: 'an already-shared ledger needs no network call at all');
    });

    test('a failing code lookup cannot produce a second folder', () async {
      final repo = repoFor(name: 'Sri');
      final first = await repo.shareGroup(petrol);
      expect(net.folders, hasLength(1));

      // The old path re-queried by code and, on an empty answer, created a new
      // folder. Simulate a server that answers that query with nothing.
      net.folders.clear();
      final second = await repo.shareGroup(petrol);

      expect(second.ok, isTrue);
      expect(second.code, first.code);
      expect(net.folders, isEmpty, reason: 'nothing was created a second time');
      expect(net.calls.where((c) => c.startsWith('createFolder')), hasLength(1));
    });

    test('two different ledgers still get one folder each', () async {
      final repo = repoFor(name: 'Sri');
      await repo.shareGroup(petrol);
      await repo.shareGroup(home);
      expect(net.folders, hasLength(2));
      expect(
        net.folders.map((f) => f.secretCode).toSet(),
        hasLength(2),
        reason: 'each ledger has its own code',
      );
    });
  });
}
