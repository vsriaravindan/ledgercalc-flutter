// A backup has to keep a shared ledger shared.
//
// Restoring a backup onto a new phone brought every entry back, but the ledger
// looked private: the six-digit code was still printed on it and nothing could
// be pulled, because the server-folder link lives in the settings table under
// `sharefolder:` / `sharecode:` and the backup deliberately carried only the
// person's own choices. Worse, pressing Share then created a SECOND server
// folder for the same ledger — two codes, and everyone on the older one stops
// seeing new entries.
//
// These tests pin the fix: the link travels with the backup, it is restored even
// with Replace, a sync-mapping key never overwrites the phone's own identity,
// and a restored ledger reuses its folder instead of creating another.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/backup.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/sync_models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../sync/fake_transport.dart';

/// One phone: a database, a repository, and (optionally) the sync layer over a
/// transport shared with another phone.
class _Phone {
  _Phone(this.dir);

  final Directory dir;
  late final Database db;
  late final LedgerRepository repo;

  Future<void> boot() async {
    db = await Db.openAt('${dir.path}/ledger.db');
    repo = LedgerRepository(db);
    await repo.seedIfEmpty();
  }

  SettingSyncIdStore get ids => SettingSyncIdStore(repo);

  Future<void> close() async {
    await repo.dispose();
    await db.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory dirA;
  late Directory dirB;
  late _Phone owner;
  late _Phone fresh;
  late FakeTransport net;

  setUp(() async {
    dirA = Directory.systemTemp.createTempSync('lc_share_backup_a_');
    dirB = Directory.systemTemp.createTempSync('lc_share_backup_b_');
    net = FakeTransport();
    owner = _Phone(dirA);
    fresh = _Phone(dirB);
    await owner.boot();
    await fresh.boot();
  });

  tearDown(() async {
    await owner.close();
    await fresh.close();
    if (dirA.existsSync()) dirA.deleteSync(recursive: true);
    if (dirB.existsSync()) dirB.deleteSync(recursive: true);
  });

  SharedLedgerRepository syncFor(_Phone phone, String name, String device) =>
      SharedLedgerRepository(
        transport: net,
        ids: phone.ids,
        sink: LedgerRepositorySink(phone.repo),
        deviceId: device,
        displayName: name,
      );

  test('a shared ledger is still shared after a restore onto a new phone',
      () async {
    final s = syncFor(owner, 'Sri', 'dev-owner');
    final g = (await owner.repo.load()).groups.first;
    final shared = await s.shareGroup(g);
    expect(shared.ok, isTrue);
    final folderId = shared.serverFolderId!;

    final doc = await owner.repo.createBackup();
    final text = doc.toPrettyJson();

    // The link left this phone inside the file, under a name of its own.
    final json = BackupDocument.parse(text);
    expect(json.shares, isNotEmpty,
        reason: 'the file must carry the server folder it belongs to');

    await fresh.repo.restoreBackup(json, replace: true);
    final restored = (await fresh.repo.load()).groups.first;

    expect(await fresh.ids.read('sharefolder:${restored.id}'), '$folderId');
    expect(await fresh.ids.read('sharecode:${restored.id}'), shared.code);
    // The group row keeps the code too, so the screen shows it with no network.
    expect(restored.shareCode, shared.code);
  });

  test('a restored ledger pulls from its old folder instead of making a new one',
      () async {
    final s = syncFor(owner, 'Sri', 'dev-owner');
    final g = (await owner.repo.load()).groups.first;
    final shared = await s.shareGroup(g);

    // A real row exists on the server; the new phone should pull exactly it.
    await net.addEntry(SharedEntryRow(
      id: 0,
      sharedFolderId: shared.serverFolderId!,
      localEntryId: 424242,
      amount: -160.0,
      label: 'petrol',
      expression: '160',
      createdBy: 'Sri',
      createdAt: '2026-07-14T08:33:06.833797+00:00',
      updatedAt: '2026-07-14T08:33:06.833797+00:00',
      updatedBy: 'Sri',
    ));

    final text = (await owner.repo.createBackup()).toPrettyJson();
    await fresh.repo.restoreBackup(BackupDocument.parse(text), replace: true);
    final restored = (await fresh.repo.load()).groups.first;

    final freshSync = syncFor(fresh, 'Sri', 'dev-new');
    final pulled = await freshSync.pullAll();
    expect(pulled.error, isNull);
    expect(pulled.pulled, 1);

    final rows = await fresh.repo.load(groupId: restored.id, monthKey: 202607);
    expect(rows.entries.single.note, 'petrol');
    expect(rows.entries.single.amountCents, 16000);

    // And sharing it again must reuse that folder, not open a second one.
    final before = net.folders.length;
    final again = await freshSync.shareGroup(restored);
    expect(again.ok, isTrue);
    expect(again.serverFolderId, shared.serverFolderId);
    expect(net.folders.length, before, reason: 'no second folder, ever');
    expect(again.code, shared.code);
  });

  test('a merge also brings the link, without adopting the old device identity',
      () async {
    final s = syncFor(owner, 'Sri', 'dev-owner');
    final g = (await owner.repo.load()).groups.first;
    final shared = await s.shareGroup(g);
    await owner.repo.setSetting('device_id', 'dev-owner');

    final text = (await owner.repo.createBackup()).toPrettyJson();
    await fresh.repo.setSetting('device_id', 'dev-new');
    await fresh.repo.restoreBackup(BackupDocument.parse(text), replace: false);

    final restored = (await fresh.repo.load()).groups.first;
    expect(await fresh.repo.setting('device_id', ''), 'dev-new',
        reason: 'another phone\'s identity is never adopted');
    expect(await fresh.ids.read('sharefolder:${restored.id}'), '${shared.serverFolderId}');
  });

  test('the file names where its shared folders are, and a private ledger has none',
      () async {
    final s = syncFor(owner, 'Sri', 'dev-owner');
    final snap = await owner.repo.load();
    final petrol = snap.groups.first;
    // A second, never-shared ledger.
    final private = await owner.repo.createGroup('Home');
    await s.shareGroup(petrol);

    final doc = await owner.repo.createBackup();
    final byGroup = {for (final sh in doc.shares) sh.groupId: sh};
    expect(byGroup.containsKey(petrol.id), isTrue);
    expect(byGroup.containsKey(private.id), isFalse);
    expect(byGroup[petrol.id]!.folderId, greaterThan(0));
    expect(byGroup[petrol.id]!.code, matches(RegExp(r'^\d{6}$')));
  });

  test('an older backup with no share section still restores, and stays private',
      () async {
    final g = (await owner.repo.load()).groups.first;
    final doc = await owner.repo.createBackup();
    // A file from the build before this one: no "shares" key at all.
    final old = doc.toJson()..remove('shares');

    await fresh.repo.restoreBackup(BackupDocument.parse(_encode(old)), replace: true);
    final restored = (await fresh.repo.load()).groups.first;
    expect(restored.id, g.id);
    expect(await fresh.ids.read('sharefolder:${restored.id}'), isNull);
  });
}

String _encode(Map<String, Object?> json) =>
    const JsonEncoder().convert(json);
