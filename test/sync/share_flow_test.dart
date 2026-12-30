// End-to-end sharing through the app's own layers: the store, the shared
// repository and the local database, with only the network faked.
//
// This is the "sharing is not working" report turned into a test. It walks the
// exact path the person takes: set a name, share a ledger, join from a second
// device, and check the entries actually arrive — then the other way round.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/sync_transport.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_transport.dart';

/// One phone: its own database, its own device id, and a sync repository over a
/// transport that may be shared with another phone (a phone each side of the
/// same fake server).
class Phone {
  Phone(this.name, this.transport);

  final String name;
  final FakeTransport transport;
  late final Database db;
  late final LedgerRepository repo;
  late final LedgerStore store;

  Future<void> boot() async {
    final dir = Directory.systemTemp.createTempSync('lc_share_${name}_');
    db = await Db.openAt('${dir.path}/ledger.db');
    repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    await repo.setSetting('device_id', 'dev-$name');
    await repo.setSetting('display_name', name);
    store = LedgerStore(repo);
    await store.init();
    await _attach();
  }

  /// Builds the sync layer the way the app does: the name comes from the
  /// database at the moment the repository is made, not from a field captured
  /// at construction.
  Future<void> _attach() async {
    store.attachSync(SharedLedgerRepository(
      transport: transport,
      ids: SettingSyncIdStore(repo),
      sink: LedgerRepositorySink(repo),
      deviceId: 'dev-$name',
      displayName: await repo.setting('display_name', ''),
    ));
  }

  /// Simulates a restart after a rename: the repository is rebuilt from the
  /// database, which is what the app does at launch and whenever the name
  /// changes (see main.dart's name watcher).
  Future<void> rename(String to) async {
    await store.setDisplayName(to);
    await _attach();
  }

  Future<void> close() async => db.close();
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('a shared ledger reaches a second phone, and edits come back', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    final mate = Phone('visga', server);
    await owner.boot();
    await mate.boot();

    // The owner adds an entry, then shares.
    await owner.store.addEntry(
      type: EntryType.expense,
      amountCents: 16000,
      categoryId: 'transport',
      note: 'petrol',
    );
    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue, reason: share.error ?? '');
    expect(share.code, isNotNull);
    expect(share.code!.length, 6);
    // One folder for one ledger, not two.
    expect(server.folders.length, 1);

    // The code is readable again without re-sharing.
    final ownerGroupId = owner.store.snapshot.activeGroup!.id;
    expect(await owner.store.shareCodeFor(ownerGroupId), share.code);

    // The mate joins with that code.
    final join = await mate.store.joinByCode(share.code!);
    expect(join.ok, isTrue, reason: join.error ?? '');
    expect(join.pulledEntries, 1, reason: 'the entry already there must arrive');

    final mateRows = mate.store.snapshot.entries.where((e) => e.deletedAt == null).toList();
    expect(mateRows.length, 1);
    expect(mateRows.first.amountCents, 16000);
    expect(mateRows.first.type, EntryType.expense);
    expect(mateRows.first.note, 'petrol');

    // The mate adds one; the owner pulls and sees it.
    await mate.store.addEntry(
      type: EntryType.income,
      amountCents: 50000,
      categoryId: 'refund',
      note: 'half the petrol',
    );
    // Pushes are fire-and-forget so a dead network cannot block a local write,
    // which means the test has to let them land before pulling.
    await mate.store.flushPendingPushes();
    final pulled = await owner.store.syncNow();
    expect(pulled, greaterThan(0), reason: 'the owner must see a later entry');
    final ownerRows = owner.store.snapshot.entries.where((e) => e.deletedAt == null).toList();
    expect(ownerRows.any((e) => e.note == 'half the petrol'), isTrue,
        reason: "the other phone's entry must arrive");

    await owner.close();
    await mate.close();
  });

  test('sharing a non-active ledger marks only it shared, and joins carry the code',
      () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    final mate = Phone('visga', server);
    await owner.boot();
    await mate.boot();

    final personalId = owner.store.activeGroupId!;
    await owner.store.renameGroup(personalId, 'visa');
    await owner.store.createGroup('a2 calc');
    final a2 = owner.store.snapshot.groups.firstWhere((g) => g.name == 'a2 calc');
    await owner.store.addEntry(
      type: EntryType.expense,
      amountCents: 40500,
      categoryId: 'food',
      note: 'Poori',
    );
    // Back to visa: share 'a2 calc' while another ledger is on screen.
    await owner.store.selectGroup(personalId);
    final share = await owner.store.shareGroupById(a2.id);
    expect(share.ok, isTrue, reason: share.error ?? '');
    expect(share.code, isNotNull);
    await owner.store.flushPendingPushes();

    final ownerGroups = owner.store.snapshot.groups;
    expect(ownerGroups.firstWhere((g) => g.id == a2.id).shareCode, share.code);
    expect(ownerGroups.firstWhere((g) => g.id == personalId).shareCode, isNull);
    expect(owner.store.snapshot.activeGroup?.id, personalId,
        reason: 'sharing from the picker must not switch ledgers');

    // The friend joins: their ledger carries the code, so it reads as Shared.
    final join = await mate.store.joinByCode(share.code!);
    expect(join.ok, isTrue, reason: join.error ?? '');
    final joined = mate.store.snapshot.activeGroup!;
    expect(joined.name, 'a2 calc');
    expect(joined.shareCode, share.code);
    expect(mate.store.snapshot.entries.any((e) => e.note == 'Poori'), isTrue);

    await owner.close();
    await mate.close();
  });

  test('owner stops sharing: code retired, everyone stops syncing, entries stay',
      () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    final mate = Phone('visga', server);
    await owner.boot();
    await mate.boot();

    await owner.store.addEntry(
      type: EntryType.expense,
      amountCents: 16000,
      categoryId: 'transport',
      note: 'petrol',
    );
    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue, reason: share.error ?? '');
    final ownerId = owner.store.activeGroupId!;
    await owner.store.flushPendingPushes();
    final join = await mate.store.joinByCode(share.code!);
    expect(join.ok, isTrue, reason: join.error ?? '');
    final mateId = mate.store.activeGroupId!;
    expect(mate.store.snapshot.activeGroup!.shareCode, share.code);

    // A second member joins before the owner stops sharing.
    final third = Phone('third', server);
    await third.boot();
    final thirdJoin = await third.store.joinByCode(share.code!);
    expect(thirdJoin.ok, isTrue, reason: thirdJoin.error ?? '');
    final thirdId = third.store.activeGroupId!;

    final stop = await owner.store.stopSharingGroup(ownerId);
    expect(stop.ok, isTrue, reason: stop.error ?? '');
    expect(owner.store.snapshot.groups.firstWhere((g) => g.id == ownerId).shareCode,
        isNull);
    expect(await owner.store.shareCodeFor(ownerId), isNull);
    // The old code no longer finds the folder: it was rotated and retired.
    expect(await server.findFoldersByCode(share.code!), isEmpty);
    expect(owner.store.snapshot.entries.any((e) => e.note == 'petrol'), isTrue,
        reason: 'stopping sharing must never delete local entries');

    // The third phone notices on its next sync: the folder's code no longer
    // matches the one it joined with, so it detaches and keeps its local copy
    // as a Private ledger.
    await third.store.syncNow();
    expect(third.store.lastSyncError, contains('stopped'));
    expect(third.store.snapshot.groups.firstWhere((g) => g.id == thirdId).shareCode,
        isNull);
    expect(await third.store.shareCodeFor(thirdId), isNull);
    expect(third.store.snapshot.entries.any((e) => e.note == 'petrol'), isTrue);

    // A write from the mate after the stop must never reach the retired
    // folder: the push itself sees the rotated code, detaches and keeps the
    // entry local.
    final addsBefore = server.calls.where((c) => c.startsWith('addEntry')).length;
    await mate.store.addEntry(
      type: EntryType.expense,
      amountCents: 500,
      categoryId: 'food',
      note: 'after stop',
    );
    await mate.store.flushPendingPushes();
    expect(server.calls.where((c) => c.startsWith('addEntry')).length, addsBefore);
    expect(await mate.store.shareCodeFor(mateId), isNull);
    await mate.store.syncNow();
    expect(mate.store.snapshot.groups.firstWhere((g) => g.id == mateId).shareCode,
        isNull);
    expect(mate.store.snapshot.entries.any((e) => e.note == 'after stop'), isTrue);

    // Sharing the owner's ledger again starts fresh and uploads the rows.
    final again = await owner.store.shareActiveGroup();
    expect(again.ok, isTrue, reason: again.error ?? '');
    expect(again.code, isNot(share.code));
    expect(server.folders, hasLength(2));
    await owner.store.flushPendingPushes();
    final newFolder = server.folders.last;
    expect(
      server.entryRows.any((r) => r.sharedFolderId == newFolder.id && r.label == 'petrol'),
      isTrue,
      reason: 'old per-entry mappings must not make the new folder look uploaded',
    );

    await owner.close();
    await mate.close();
    await third.close();
  });

  test('a member stops sharing: leaves the folder, keeps a private copy',
      () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    final mate = Phone('visga', server);
    await owner.boot();
    await mate.boot();

    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue, reason: share.error ?? '');
    final ownerId = owner.store.activeGroupId!;
    final join = await mate.store.joinByCode(share.code!);
    expect(join.ok, isTrue, reason: join.error ?? '');
    final mateId = mate.store.activeGroupId!;
    await mate.store.addEntry(
      type: EntryType.expense,
      amountCents: 2500,
      categoryId: 'food',
      note: 'mate tea',
    );
    await mate.store.flushPendingPushes();
    await owner.store.syncNow();
    expect(owner.store.snapshot.entries.any((e) => e.note == 'mate tea'), isTrue);

    final stop = await mate.store.stopSharingGroup(mateId);
    expect(stop.ok, isTrue, reason: stop.error ?? '');
    expect(mate.store.snapshot.activeGroup!.shareCode, isNull);
    expect(await mate.store.shareCodeFor(mateId), isNull);
    expect(mate.store.snapshot.entries.any((e) => e.note == 'mate tea'), isTrue,
        reason: 'leaving keeps the local copy');
    // The owner is still shared and the code still works for someone else.
    expect(owner.store.snapshot.groups.firstWhere((g) => g.id == ownerId).shareCode,
        share.code);
    final third = Phone('third', server);
    await third.boot();
    final thirdJoin = await third.store.joinByCode(share.code!);
    expect(thirdJoin.ok, isTrue, reason: thirdJoin.error ?? '');

    // The member's entries after stopping never reach the folder.
    final addsBefore = server.calls.where((c) => c.startsWith('addEntry')).length;
    await mate.store.addEntry(
      type: EntryType.expense,
      amountCents: 900,
      categoryId: 'food',
      note: 'after leaving',
    );
    await mate.store.flushPendingPushes();
    expect(server.calls.where((c) => c.startsWith('addEntry')).length, addsBefore);
    await owner.store.syncNow();
    expect(owner.store.snapshot.entries.any((e) => e.note == 'after leaving'), isFalse);

    await owner.close();
    await mate.close();
    await third.close();
  });

  test('an owner phone picks up a code rotated on the server', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();
    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue, reason: share.error ?? '');
    final id = owner.store.activeGroupId!;
    final newCode = share.code == '123456' ? '654321' : '123456';

    await server.setFolderCode(server.folders.first.id, newCode);
    await owner.store.syncNow();

    expect(await owner.store.shareCodeFor(id), newCode);
    expect(owner.store.snapshot.groups.firstWhere((g) => g.id == id).shareCode,
        newCode,
        reason: 'the sheet must show the live code, not the retired one');
    await owner.close();
  });

  test('stopping sharing while offline fails without detaching the ledger',
      () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();
    final share = await owner.store.shareActiveGroup();
    final id = owner.store.activeGroupId!;
    expect(share.ok, isTrue);

    server.failWith = const SyncException('No internet connection.');
    final stop = await owner.store.stopSharingGroup(id);
    expect(stop.ok, isFalse);
    expect(owner.store.snapshot.groups.firstWhere((g) => g.id == id).shareCode,
        share.code);
    expect(await owner.store.shareCodeFor(id), share.code);

    // Back online the same action succeeds.
    server.failWith = null;
    final retry = await owner.store.stopSharingGroup(id);
    expect(retry.ok, isTrue, reason: retry.error ?? '');
    expect(await owner.store.shareCodeFor(id), isNull);
    await owner.close();
  });

  // The bug the person reported: the owner of a shared ledger presses "Pull new
  // entries now" and their own entries come back a second time.
  //
  // A pulled row used to be given the local id "sh<folder>-<serverRowId>" while
  // the row this device pushed kept its uuid, so the same entry existed twice.
  // The pull now resolves the server row back to the uuid that pushed it, through
  // the reverse index written at push time, and updates that row in place.
  test('pulling your own folder must not duplicate the rows you pushed', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();

    await owner.store.addEntry(
      type: EntryType.expense,
      amountCents: 16000,
      categoryId: 'transport',
      note: 'petrol',
    );
    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue, reason: share.error ?? '');
    await owner.store.flushPendingPushes();

    final before = owner.store.snapshot.entries.where((e) => e.deletedAt == null).length;
    expect(before, 1);

    await owner.store.syncNow();
    final after = owner.store.snapshot.entries.where((e) => e.deletedAt == null).toList();
    expect(after.length, before,
        reason: 'pulling your own folder returned ${after.length} rows for $before entries; '
            'the pulled copy must map onto the entry that pushed it');

    await owner.close();
  });

  test('pulling your own folder keeps the category the server cannot store', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();

    await owner.store.addEntry(
      type: EntryType.expense,
      amountCents: 16000,
      categoryId: 'transport',
      note: 'petrol',
    );
    await owner.store.shareActiveGroup();
    await owner.store.flushPendingPushes();

    await owner.store.syncNow();

    final rows = owner.store.snapshot.entries.where((e) => e.deletedAt == null).toList();
    expect(rows, hasLength(1));
    expect(rows.single.categoryId, 'transport',
        reason: 'the server has no category column; a pull must not blank it');
    expect(rows.single.note, 'petrol');
  });

  test('a delete made while offline stays deleted after a pull', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();

    await owner.store.addEntry(
      type: EntryType.expense,
      amountCents: 16000,
      categoryId: 'transport',
      note: 'petrol',
    );
    await owner.store.shareActiveGroup();
    await owner.store.flushPendingPushes();

    // The connection dies, the person deletes the entry, then the network returns.
    server.failWith = const SyncException('No internet connection.');
    final id = owner.store.snapshot.entries.single.id;
    await owner.store.deleteEntry(id);
    server.failWith = null;

    await owner.store.syncNow();

    final rows = owner.store.snapshot.entries;
    expect(rows, isEmpty,
        reason: 'the tombstone was made offline; a live server row must not undo it, '
            'and must not come back as a second live copy');
    await owner.close();
  });

  test('a name set after launch is the name used when sharing', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();

    // Rename after the repository was already built, exactly as the app does
    // when a person types their name in Settings a second after opening it.
    await owner.rename('Sri Aravindan');

    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue, reason: share.error ?? '');
    expect(server.folders.single.ownerName, 'Sri Aravindan',
        reason: 'the folder must carry the current name, not the launch-time one');
    expect(server.members_.single.displayName, 'Sri Aravindan');

    await owner.close();
  });

  test('sharing twice reuses the folder instead of creating a second one', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();

    final first = await owner.store.shareActiveGroup();
    final second = await owner.store.shareActiveGroup();
    expect(first.ok && second.ok, isTrue);
    expect(second.code, first.code);
    expect(server.folders.length, 1, reason: 'one ledger, one server folder');

    await owner.close();
  });

  test('sharing again never uploads the same entries a second time', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();

    await owner.store.addEntry(
        type: EntryType.expense, amountCents: 16000, note: 'petrol');
    await owner.store.addEntry(
        type: EntryType.expense, amountCents: 4000, note: 'tea');

    final first = await owner.store.shareActiveGroup();
    expect(first.ok, isTrue, reason: first.error ?? '');
    await owner.store.renameGroup(owner.store.activeGroupId!, 'Home');
    final second = await owner.store.shareActiveGroup();
    expect(second.ok, isTrue, reason: second.error ?? '');
    await owner.store.flushPendingPushes();

    expect(server.entryRows, hasLength(2),
        reason: 'one server row per real entry, however often Share is pressed');

    final mate = Phone('visga', server);
    await mate.boot();
    final join = await mate.store.joinByCode(second.code!);
    expect(join.ok, isTrue, reason: join.error ?? '');
    expect(join.pulledEntries, 2);
    expect(
      mate.store.snapshot.entries.where((e) => e.deletedAt == null),
      hasLength(2),
      reason: 'the joining phone sees each entry once',
    );

    await owner.close();
    await mate.close();
  });

  test('an entry added right before sharing is uploaded exactly once', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();
    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue);

    // addEntry starts its push in the background; Share runs before it lands.
    await owner.store.addEntry(
        type: EntryType.expense, amountCents: 2500, note: 'chai');
    final again = await owner.store.shareActiveGroup();
    expect(again.ok, isTrue);
    await owner.store.flushPendingPushes();

    expect(server.entryRows, hasLength(1));
    expect(server.entryRows.single.label, 'chai');

    await owner.close();
  });

  test('joining the same code again opens the ledger already here', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    final mate = Phone('visga', server);
    await owner.boot();
    await mate.boot();

    await owner.store.addEntry(
        type: EntryType.expense, amountCents: 16000, note: 'petrol');
    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue);

    final first = await mate.store.joinByCode(share.code!);
    expect(first.ok, isTrue);
    final groupsAfterFirst = mate.store.snapshot.groups.length;
    final groupId = mate.store.activeGroupId;

    final second = await mate.store.joinByCode(share.code!);
    expect(second.ok, isTrue);
    expect(second.existing, isTrue);
    expect(mate.store.snapshot.groups.length, groupsAfterFirst,
        reason: 'join must not add a duplicate ledger for the same code');
    expect(mate.store.activeGroupId, groupId);
    expect(
      mate.store.snapshot.entries.where((e) => e.deletedAt == null),
      hasLength(1),
      reason: 'and the entries are not doubled',
    );

    await owner.close();
    await mate.close();
  });

  test('a dead network never blocks saving an entry', () async {
    final server = FakeTransport();
    final owner = Phone('sri', server);
    await owner.boot();

    final share = await owner.store.shareActiveGroup();
    expect(share.ok, isTrue);

    // The connection dies after sharing.
    server.failWith = const SyncException('No internet connection.');
    final entry = await owner.store.addEntry(
      type: EntryType.expense,
      amountCents: 2500,
      categoryId: 'food',
      note: 'chai',
    );
    expect(entry, isNotNull, reason: 'the local write must still happen');
    expect(
      owner.store.snapshot.entries.any((e) => e.note == 'chai'),
      isTrue,
      reason: 'the entry must be on this device even with no network',
    );

    // And once the network is back, the pull reports what it can.
    server.failWith = null;
    await owner.store.syncNow();
    await owner.close();
  });

  test('joining a code that does not exist fails with a plain sentence', () async {
    final server = FakeTransport();
    final mate = Phone('visga', server);
    await mate.boot();

    final r = await mate.store.joinByCode('123456');
    expect(r.ok, isFalse);
    expect(r.error, contains('No folder has that code'));
    // A failed join must not leave a stray empty ledger behind.
    final names = mate.store.snapshot.groups.map((g) => g.name).toList();
    expect(names.where((n) => n == 'Shared'), isEmpty);

    await mate.close();
  });
}
