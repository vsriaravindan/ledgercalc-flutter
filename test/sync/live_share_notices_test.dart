// The person's two new rules, tested where they live:
//
//  1. "when two devices are connected using otp it should automatically pull
//     entries but note pull should happen only when the app is open"
//  2. "if a user deletes something while otp connected it should ... say this
//     message or calc was deleted by the (username)" — so a shared ledger cannot
//     be quietly emptied by the other phone.
import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/db.dart';
import 'package:ledgercalc/src/data/ledger_repository.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:ledgercalc/src/data/notice.dart';
import 'package:ledgercalc/src/state/ledger_store.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/sync_mapper.dart';
import 'package:ledgercalc/src/sync/sync_models.dart';
import 'package:ledgercalc/src/sync/sync_transport.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_transport.dart';

/// Two phones over one fake server. Each has its own database, its own store and
/// its own device id, which is what the real app has.
class Phone {
  Phone(this.name, this.transport) {
    deviceId = 'device-$name';
  }

  final String name;
  final FakeTransport transport;
  late String deviceId;
  late Directory dir;
  late Database db;
  late LedgerRepository repo;
  late LedgerStore store;
  late SharedLedgerRepository sync;
  String groupId = '';

  Future<void> open({String displayName = ''}) async {
    // A real file each, never `inMemoryDatabasePath`: that is ONE database
    // shared by every opener in the process, which would make two "phones" the
    // same phone and hide exactly the bugs these tests exist for.
    dir = Directory.systemTemp.createTempSync('lc_phone_${name}_');
    db = await Db.openAt('${dir.path}/ledger.db');
    repo = LedgerRepository(db);
    await repo.seedIfEmpty();
    if (displayName.isNotEmpty) {
      await repo.setSetting('display_name', displayName);
    }
    store = LedgerStore(repo);
    await store.init();
    sync = SharedLedgerRepository(
      transport: transport,
      ids: SettingSyncIdStore(repo),
      sink: LedgerRepositorySink(repo),
      deviceId: deviceId,
    );
    store.attachSync(sync);
    groupId = store.snapshot.activeGroup!.id;
  }

  Future<void> close() async {
    store.dispose();
    await repo.dispose();
    await db.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

/// Waits for [done] without a fixed sleep, up to two seconds. A file-backed
/// database plus a fake server is fast but not instant, and a bare 50 ms wait is
/// how a test becomes flaky on a loaded machine.
Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late FakeTransport server;
  late Phone owner;
  late Phone member;

  setUp(() async {
    server = FakeTransport();
    owner = Phone('a', server);
    member = Phone('b', server);
    await owner.open(displayName: 'Sri');
    await member.open(displayName: 'Ravi');

    // Owner shares, member joins with the code. This is the "two devices
    // connected using otp" state.
    final shared = await owner.store.shareActiveGroup();
    expect(shared.ok, isTrue, reason: shared.error ?? 'share failed');
    final joined = await member.store.joinByCode(shared.code!);
    expect(joined.ok, isTrue, reason: joined.error ?? 'join failed');
    member.groupId = member.store.snapshot.activeGroup!.id;
  });

  tearDown(() async {
    await owner.close();
    await member.close();
  });

  group('a join pulls, and nothing is noisy about the ledger arriving', () {
    test('the joining phone has the owner\'s rows straight away', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 120000, note: 'Petrol', expression: '2209*3');
      await owner.store.flushPendingPushes();

      final n = await member.store.syncNow();
      expect(n, greaterThan(0));
      expect(member.store.snapshot.entries.single.note, 'Petrol');
      expect(member.store.snapshot.entries.single.amountCents, 120000);
    });

    test('the first pull of a folder does not produce notices', () async {
      // The join itself already pulled. Opening the ledger for the first time
      // must not greet the person with a wall of "added" notices for rows that
      // are simply what they just joined.
      expect(member.store.notices, isEmpty,
          reason: 'the ledger arriving is not a change to report');
    });

    test('an entry the other phone adds later is reported, with who added it',
        () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 120000, note: 'Petrol');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      // A member inventing a payment is the other half of the same risk: the
      // split moves without the other person having any way to see it.
      final added = member.store.notices
          .singleWhere((n) => n.kind == SyncNoticeKind.added);
      expect(added.actorName, 'Sri');
      expect(added.amountCents, 120000);
      expect(added.sentence(), contains('Sri added'));
      expect(added.sentence(), contains('₹1,200.00'));
    });
  });

  group('a delete on the other phone is reported here', () {
    test('the notice names the person, the amount and the expression', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 120000, note: 'Petrol', expression: '2209*3');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      final pulledId = member.store.snapshot.entries.single.id;

      // Owner deletes it — the shape the person is worried about.
      await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();

      await member.store.syncNow();

      final notice = member.store.notices
          .singleWhere((n) => n.kind == SyncNoticeKind.deleted);
      expect(notice.kind, SyncNoticeKind.deleted);
      expect(notice.actorName, 'Sri');
      expect(notice.amountCents, 120000);
      expect(notice.entryLocalId, pulledId);
      expect(notice.sentence(), contains('Sri deleted'));
      expect(notice.sentence(), contains('₹1,200.00'));
      expect(notice.sentence(), contains('Petrol'));
      expect(notice.sentence(), contains('2209*3'));
    });

    test('the row is gone here too, so the total drops with it', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 120000, note: 'Petrol');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      expect(member.store.snapshot.expenseCents, 120000);

      await owner.store
          .deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      expect(member.store.snapshot.expenseCents, 0);
      expect(
          member.store.notices
              .where((n) => n.kind == SyncNoticeKind.deleted)
              .length,
          1,
          reason: 'and the person is told why it disappeared');
    });

    test('pulling again does not repeat the same notice', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 500, note: 'Tea');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();

      await member.store.syncNow();
      await member.store.syncNow();
      await member.store.syncNow();

      expect(
          member.store.notices
              .where((n) => n.kind == SyncNoticeKind.deleted)
              .length,
          1,
          reason: 'a pull every twenty seconds must not repeat it');
    });

    test('your own delete is not reported to you', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 500, note: 'Tea');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      // The owner deletes their own row and then pulls their own folder.
      await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();
      await owner.store.syncNow();
      await member.store.syncNow();

      expect(owner.store.notices, isEmpty,
          reason: 'you never need telling what you did yourself');
      expect(member.store.notices.where((n) => n.kind == SyncNoticeKind.deleted),
          hasLength(1));
    });

    test('opening the notices marks them seen but keeps the record', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 700, note: 'Dinner');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      expect(member.store.unseenNoticeCount, greaterThanOrEqualTo(1));
      final kept = member.store.notices.length;
      await member.store.markNoticesSeen();
      expect(member.store.unseenNoticeCount, 0);
      expect(member.store.notices, hasLength(kept),
          reason: 'seen means read, not deleted');
    });
  });

  group('an edit on the other phone is reported with both amounts', () {
    test('the sentence shows what it was and what it became', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 90000, note: 'Petrol');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      final local = owner.store.snapshot.entries.single;
      await owner.store.updateEntry(local.copyWith(amountCents: 40000));
      await owner.store.flushPendingPushes();

      await member.store.syncNow();

      final notice = member.store.notices
          .singleWhere((n) => n.kind == SyncNoticeKind.edited);
      expect(notice.actorName, 'Sri');
      expect(notice.oldAmountCents, 90000);
      expect(notice.amountCents, 40000);
      expect(notice.sentence(), contains('₹900.00'));
      expect(notice.sentence(), contains('₹400.00'));
      expect(member.store.snapshot.expenseCents, 40000,
          reason: 'the local row follows the server');
    });
  });

  group('undo on a shared ledger reaches the other phone', () {
    test('undo restores the row here AND on the server', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 2500, note: 'Lunch');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      final handle =
          await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();
      await handle.undo();
      await owner.store.flushPendingPushes();

      final serverRow = server.entryRows.single;
      expect(serverRow.deletedAt, isNull,
          reason: 'a tombstone left behind would delete it again on the next pull');

      await member.store.syncNow();
      expect(member.store.snapshot.entries.single.note, 'Lunch',
          reason: 'the row must not vanish after the person restored it');
    });

    test('the other phone sees a restore, not a delete', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 2500, note: 'Lunch');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      final handle =
          await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      expect(member.store.notices.where((n) => n.kind == SyncNoticeKind.deleted),
          hasLength(1));

      await handle.undo();
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      final restored = member.store.notices
          .where((n) => n.kind == SyncNoticeKind.restored)
          .toList();
      expect(restored, hasLength(1));
      expect(restored.single.sentence(), contains('Sri restored'));
      expect(member.store.notices.where((n) => n.kind == SyncNoticeKind.deleted),
          hasLength(1),
          reason: 'the delete that really happened stays on record');
    });

    test('a restore is not reported as a second delete', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 800, note: 'Cab');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      final handle =
          await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();
      await handle.undo();
      await owner.store.flushPendingPushes();

      await member.store.syncNow();
      await member.store.syncNow();

      expect(
          member.store.notices.where((n) => n.kind == SyncNoticeKind.deleted),
          isEmpty,
          reason: 'this device never saw the row deleted, so it was never news');
      expect(member.store.snapshot.entries.single.note, 'Cab');
    });
  });

  group('an edit made offline is not undone by the next pull', () {
    test('the local change survives, and the server is brought up to date',
        () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 30000, note: 'Diesel');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      final local = member.store.snapshot.entries.single;
      // The push fails: the phone is offline at that moment.
      server.failWith = const SyncException('offline');
      await member.store
          .updateEntry(local.copyWith(amountCents: 12000));
      await member.store.flushPendingPushes();
      server.failWith = null;

      // A pull lands before the edit ever reached the server.
      await member.store.syncNow();

      expect(member.store.snapshot.entries.single.amountCents, 12000,
          reason: 'the pull must not flip the person\'s own change back');
      expect(member.store.notices.where((n) => n.kind == SyncNoticeKind.edited),
          isEmpty,
          reason: 'and must not report it as somebody else changing it');
    });
  });

  group('auto pull only while the app is open', () {
    test('a backgrounded app polls nothing', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 100, note: 'one');
      await owner.store.flushPendingPushes();

      // Backgrounded: no tick, no pull, no network call at all. (The test
      // binding reports `resumed`, so the app has to be put in the background
      // the way a real one is, through the lifecycle callback.)
      member.store.didChangeAppLifecycleState(AppLifecycleState.paused);
      final before = server.calls.length;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(server.calls.length, before);

      // Making it visible pulls once immediately. The pull is fire-and-forget
      // (the UI must not wait for the network), so give it real time to land.
      member.store.setAppVisible(true);
      await _until(() =>
          member.store.snapshot.entries.any((e) => e.note == 'one'));
      expect(member.store.snapshot.entries.map((e) => e.note), contains('one'));
      member.store.setAppVisible(false);
    });

    test('while visible it keeps pulling, so a change arrives on its own',
        () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 100, note: 'first');
      await owner.store.flushPendingPushes();
      member.store.setAppVisible(true);
      await _until(() => member.store.snapshot.entries.isNotEmpty);

      // The other phone adds something while this one is sitting open.
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 200, note: 'second');
      await owner.store.flushPendingPushes();

      // One tick of the timer is 20 s in the app; the same code path is called
      // directly here rather than waiting that long.
      await member.store.syncNow();
      expect(member.store.snapshot.entries.map((e) => e.note),
          containsAll(<String>['first', 'second']));
      member.store.setAppVisible(false);
    });
  });

  group('the logic holes that let one person cheat the other', () {
    test('deleting then re-adding under the same amount is still two notices',
        () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 5000, note: 'Chai');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 5000, note: 'Chai');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      expect(member.store.notices.where((n) => n.kind == SyncNoticeKind.deleted),
          hasLength(1), reason: 'the delete is on record even though a row is back');
    });

    test('a notice survives the app being restarted before it is read',
        () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 1500, note: 'Auto');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      expect(member.store.unseenNoticeCount, greaterThanOrEqualTo(1));
      final beforeRestart = member.store.notices.length;

      // A restart: same database, new store, fresh memory.
      member.store.dispose();
      final reopened = LedgerStore(member.repo);
      await reopened.init();
      expect(reopened.unseenNoticeCount, greaterThanOrEqualTo(1),
          reason: 'a closed app must not lose what happened while it was shut');
      expect(reopened.notices.length, beforeRestart,
          reason: 'and it does not invent new ones either');
      expect(
          reopened.notices
              .singleWhere((n) => n.kind == SyncNoticeKind.deleted)
              .actorName,
          'Sri');
      // The reopened store becomes the one tearDown closes; nothing closes it
      // twice.
      member.store = reopened;
    });

    test('a member cannot quietly drop a row and have it look like nothing',
        () async {
      // The member deletes the OWNER's row, which the frozen tables allow as a
      // tombstone. The owner must see it, with the member's name on it.
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 9900, note: 'Fuel');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();

      // The member deletes the row they were given; the owner then opens the app
      // and pulls, which is the moment the deletion must surface.
      await member.store
          .deleteEntry(member.store.snapshot.entries.single.id);
      await member.store.flushPendingPushes();
      await owner.store.syncNow();
      await owner.store.syncNow();

      final notice = owner.store.notices.singleWhere(
          (n) => n.kind == SyncNoticeKind.deleted);
      expect(notice.actorName, 'Ravi');
      expect(notice.amountCents, 9900);
      expect(notice.sentence(), contains('Ravi deleted'));
    });

    test('two pulls racing cannot double a row or a notice', () async {
      await owner.store.addEntry(
          type: EntryType.expense, amountCents: 300, note: 'Snack');
      await owner.store.flushPendingPushes();
      await member.store.syncNow();
      await owner.store.deleteEntry(owner.store.snapshot.entries.single.id);
      await owner.store.flushPendingPushes();

      // The timer and the person's button can fire together.
      await Future.wait([member.store.syncNow(), member.store.syncNow()]);

      expect(member.store.notices.where((n) => n.kind == SyncNoticeKind.deleted),
          hasLength(1));
      expect(member.store.snapshot.entries, isEmpty);
    });
  });

  group('the mapper decides what is worth telling', () {
    SharedEntryRow row({
      int id = 1,
      double amount = -1200,
      String label = 'Petrol',
      String createdBy = 'Sri',
      String? deletedAt,
      String? deletedBy,
      String? updatedAt,
      String? updatedBy,
    }) =>
        SharedEntryRow(
          id: id,
          sharedFolderId: 7,
          localEntryId: 42,
          amount: amount,
          label: label,
          expression: '2209*3',
          createdBy: createdBy,
          createdAt: '2026-12-01T10:00:00Z',
          updatedAt: updatedAt,
          updatedBy: updatedBy,
          deletedAt: deletedAt,
          deletedBy: deletedBy,
        );

    test('a tombstone by someone else is a notice', () {
      final n = noticeForRow(
        row: row(deletedAt: '2026-12-02T10:00:00Z', deletedBy: 'Ravi'),
        groupId: 'g',
        localEntryId: 'sh7-1',
        me: 'Sri',
        before: const LedgerEntry(
          id: 'sh7-1',
          groupId: 'g',
          type: EntryType.expense,
          amountCents: 120000,
          occurredAt: 1,
        ),
      );
      expect(n, isNotNull);
      expect(n!.actorName, 'Ravi');
      expect(n.sentence(), 'Ravi deleted −₹1,200.00 — Petrol (2209*3)'.replaceAll('−', '−'));
    });

    test('a tombstone with no name still says someone did it', () {
      final n = noticeForRow(
        row: row(deletedAt: '2026-12-02T10:00:00Z', createdBy: ''),
        groupId: 'g',
        localEntryId: 'sh7-1',
        me: 'Sri',
        before: const LedgerEntry(
          id: 'sh7-1',
          groupId: 'g',
          type: EntryType.expense,
          amountCents: 120000,
          occurredAt: 1,
        ),
      );
      expect(n!.sentence(), startsWith('another phone deleted'));
    });

    test('a tombstone for a row this device never had is not news', () {
      final n = noticeForRow(
        row: row(deletedAt: '2026-12-02T10:00:00Z', deletedBy: 'Ravi'),
        groupId: 'g',
        localEntryId: 'sh7-1',
        me: 'Sri',
        before: null,
      );
      expect(n, isNull, reason: 'nothing disappeared from this screen');
    });

    test('a live row that matches the local copy is not news', () {
      final n = noticeForRow(
        row: row(),
        groupId: 'g',
        localEntryId: 'sh7-1',
        me: 'Sri',
        before: const LedgerEntry(
          id: 'sh7-1',
          groupId: 'g',
          type: EntryType.expense,
          amountCents: 120000,
          note: 'Petrol',
          expression: '2209*3',
          occurredAt: 1,
        ),
      );
      expect(n, isNull);
    });

    test('a live row with a different amount is an edit notice', () {
      final n = noticeForRow(
        row: row(amount: -400, updatedAt: '2026-12-03T10:00:00Z', updatedBy: 'Ravi'),
        groupId: 'g',
        localEntryId: 'sh7-1',
        me: 'Sri',
        before: const LedgerEntry(
          id: 'sh7-1',
          groupId: 'g',
          type: EntryType.expense,
          amountCents: 120000,
          note: 'Petrol',
          occurredAt: 1,
        ),
      );
      expect(n, isNotNull);
      expect(n!.kind, SyncNoticeKind.edited);
      expect(n.oldAmountCents, 120000);
      expect(n.amountCents, 40000);
      // Both sides unsigned: the server keeps no type for the old value, and
      // "₹900 → −₹400" would read as the entry flipping to income when it only
      // shrank. This is the exact string the screen renders, so pin it whole.
      expect(n.sentence(), 'Ravi changed ₹1,200.00 → ₹400.00 — Petrol (2209*3)');
    });

    test('a shrink and an expand both read without a stray minus', () {
      SyncNotice edit(int before, int after) => SyncNotice(
            id: 'e',
            groupId: 'g',
            kind: SyncNoticeKind.edited,
            actorName: 'Ravi',
            entryLocalId: 'sh7-1',
            at: 1,
            amountCents: after,
            entryType: EntryType.expense,
            label: 'Petrol',
            oldAmountCents: before,
            oldLabel: 'Petrol',
          );
      expect(edit(90000, 40000).sentence(), contains('₹900.00 → ₹400.00'));
      expect(edit(40000, 90000).sentence(), contains('₹400.00 → ₹900.00'));
      // An income entry edited to another income amount is also just magnitudes.
      final raised = SyncNotice(
        id: 'e2',
        groupId: 'g',
        kind: SyncNoticeKind.edited,
        actorName: 'Ravi',
        entryLocalId: 'sh7-1',
        at: 1,
        amountCents: 500000,
        entryType: EntryType.income,
        label: 'Salary',
        oldAmountCents: 400000,
        oldLabel: 'Salary',
      );
      expect(raised.sentence(), contains('₹4,000.00 → ₹5,000.00'));
      expect(raised.sentence(), isNot(contains('−₹')));
    });

    test('a delete still says which way the money went', () {
      final n = SyncNotice(
        id: 'd',
        groupId: 'g',
        kind: SyncNoticeKind.deleted,
        actorName: 'Sri',
        entryLocalId: 'sh7-1',
        at: 1,
        amountCents: 120000,
        entryType: EntryType.expense,
        label: 'Petrol',
        expression: '2209*3',
      );
      expect(n.sentence(), 'Sri deleted −₹1,200.00 — Petrol (2209*3)');

      final income = SyncNotice(
        id: 'd2',
        groupId: 'g',
        kind: SyncNoticeKind.deleted,
        actorName: 'Sri',
        entryLocalId: 'sh7-2',
        at: 1,
        amountCents: 500000,
        entryType: EntryType.income,
        label: 'Salary',
      );
      expect(income.sentence(), 'Sri deleted +₹5,000.00 — Salary');
    });

    test('your own edit is not reported to you', () {
      final n = noticeForRow(
        row: row(amount: -400, updatedAt: '2026-12-03T10:00:00Z', updatedBy: 'Sri'),
        groupId: 'g',
        localEntryId: 'sh7-1',
        me: 'Sri',
        before: const LedgerEntry(
          id: 'sh7-1',
          groupId: 'g',
          type: EntryType.expense,
          amountCents: 120000,
          note: 'Petrol',
          occurredAt: 1,
        ),
      );
      expect(n, isNull);
    });
  });
}