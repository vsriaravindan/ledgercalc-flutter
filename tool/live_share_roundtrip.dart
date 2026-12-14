// Live read/write check of sharing against the real Supabase project.
//
// Not part of `flutter test` (it needs the network). Run by hand:
//   flutter test tool/live_share_roundtrip.dart
//
// It creates ONE temporary folder with a random code, writes an entry, reads it
// back, and tombstones that entry. It never deletes a row (the anon role has no
// DELETE grant) and never touches an existing folder.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/supabase_transport.dart';
import 'package:ledgercalc/src/sync/sync_models.dart';

void main() {
  test('a folder can be created, found by code, written to and read back', () async {
    final t = SupabaseTransport(timeout: const Duration(seconds: 25));
    final code = generateSecretCode();

    final created = await t.createFolder(SharedFolderRow(
      id: 0,
      localFolderId: 987654321,
      folderName: 'zz-v71-check',
      secretCode: code,
      ownerDeviceId: 'v71-check-device',
      ownerName: 'v71 check',
      permission: 'full',
      currency: '₹',
    ));
    // ignore: avoid_print
    print('created folder id=${created.id} code=${created.secretCode}');
    expect(created.id, greaterThan(0));
    expect(created.secretCode, code);

    final found = await t.findFoldersByCode(code);
    // ignore: avoid_print
    print('found by code: ${found.length}');
    expect(found.length, 1, reason: 'the code must find the folder it was made with');
    expect(found.first.id, created.id);

    await t.addMember(SharedMemberRow(
      id: 0,
      sharedFolderId: created.id,
      deviceId: 'v71-check-device',
      displayName: 'v71 check',
      isOwner: true,
    ));
    final members = await t.members(created.id);
    // ignore: avoid_print
    print('members: ${members.length}');
    expect(members.length, 1);

    final row = await t.addEntry(SharedEntryRow(
      id: 0,
      sharedFolderId: created.id,
      localEntryId: 424242,
      amount: -125.50,
      label: 'round trip',
      expression: '125.50',
      createdBy: 'v71 check',
    ));
    // ignore: avoid_print
    print('entry id=${row.id} amount=${row.amount}');

    final back = await t.entries(created.id, includeDeleted: true);
    // ignore: avoid_print
    print('entries back: ${back.length}');
    expect(back.length, 1);
    expect(back.first.amount, -125.5);
    expect(back.first.label, 'round trip');

    // Tombstone it, the way a delete reaches the other phone.
    await t.patchEntry(row.id, {
      'deleted_at': DateTime.now().toUtc().toIso8601String(),
      'deleted_by': 'v71 check',
    });
    final afterDelete = await t.entries(created.id);
    // ignore: avoid_print
    print('live entries after tombstone: ${afterDelete.length}');
    expect(afterDelete.length, 0, reason: 'a tombstoned row is excluded by default');
    final withDeleted = await t.entries(created.id, includeDeleted: true);
    expect(withDeleted.length, 1);
    expect(withDeleted.first.isDeleted, isTrue);

    t.close();
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a wrong code finds nothing instead of the wrong folder', () async {
    final t = SupabaseTransport(timeout: const Duration(seconds: 25));
    final none = await t.findFoldersByCode('000000');
    // ignore: avoid_print
    print('folders for 000000: ${none.length}');
    // 000000 is not one of the real codes; if it ever becomes one, this test
    // should be changed rather than the check removed.
    expect(none, isEmpty);
    t.close();
  }, timeout: const Timeout(Duration(minutes: 2)));
}
