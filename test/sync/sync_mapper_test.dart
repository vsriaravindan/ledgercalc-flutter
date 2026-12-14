// The mapping is the whole risk of a frozen schema: prove both directions are
// lossless for every amount that matters, and that a joined entry arrives with
// no category rather than a faked one.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/data/models.dart';
import 'package:ledgercalc/src/sync/sync_mapper.dart';
import 'package:ledgercalc/src/sync/shared_ledger_repository.dart';
import 'package:ledgercalc/src/sync/sync_models.dart';

LedgerEntry entry({
  String id = 'e1',
  EntryType type = EntryType.expense,
  int cents = 16000,
  String note = 'petrol',
  String expression = '160',
  int occurredAt = 1752486747000,
  int? deletedAt,
}) =>
    LedgerEntry(
      id: id,
      groupId: 'g1',
      type: type,
      amountCents: cents,
      categoryId: 'transport',
      note: note,
      expression: expression,
      occurredAt: occurredAt,
      deletedAt: deletedAt,
    );

void main() {
  group('amount sign carries the type', () {
    test('expense is negative, income is positive', () {
      expect(sharedAmountFor(16000, EntryType.expense), -160.0);
      expect(sharedAmountFor(16000, EntryType.income), 160.0);
    });

    test('zero is an income of nothing, not an expense', () {
      expect(sharedAmountFor(0, EntryType.expense), -0.0);
      final back = localAmountFor(sharedAmountFor(0, EntryType.expense));
      expect(back.cents, 0);
      // -0.0 >= 0 is true in Dart, so a zero row reads back as income. It only
      // ever occurs for a zero-magnitude entry, which the app refuses to write.
      expect(back.type, EntryType.income);
    });

    test('round-trips every plausible amount exactly', () {
      const cases = [
        1, 5, 99, 100, 101, 999, 1234, 16000, 123456, 999999,
        1000000, 123456789, 999999999999,
      ];
      for (final cents in cases) {
        for (final t in EntryType.values) {
          final amount = sharedAmountFor(cents, t);
          final back = localAmountFor(amount);
          expect(back.cents, cents, reason: '$cents as ${t.name}');
          expect(back.type, t, reason: '$cents as ${t.name}');
        }
      }
    });

    test('a half-cent from the server rounds to the nearest cent', () {
      // The server stores a double; an old row could hold 12.345.
      final back = localAmountFor(12.345);
      expect(back.cents, 1235, reason: '(12.345 * 100).round() == 1235');
      expect(back.type, EntryType.income);
    });

    test('a server row with a negative amount is an expense of the magnitude', () {
      final back = localAmountFor(-160.0);
      expect(back.type, EntryType.expense);
      expect(back.cents, 16000);
    });
  });

  group('text fields travel verbatim', () {
    test('note -> label, expression -> expression, and back', () {
      final e = entry(note: 'petrol, "full tank"\nline two', expression: '160+0');
      final row = toSharedRow(
        entry: e,
        sharedFolderId: 7,
        localEntryId: 42,
        actorName: 'Sri',
      );
      expect(row.label, e.note);
      expect(row.expression, e.expression);
      expect(row.createdBy, 'Sri');
      expect(row.localEntryId, 42);

      final back = fromSharedRow(row, groupId: 'g9');
      expect(back.note, e.note);
      expect(back.expression, e.expression);
    });

    test('a joined entry lands in no category at all, never a faked one', () {
      final back = fromSharedRow(
        SharedEntryRow(
          id: 5,
          sharedFolderId: 3,
          localEntryId: 99,
          amount: -25.5,
          label: 'tea',
          expression: '25.5',
          createdBy: 'Peer',
          createdAt: '2026-07-14T09:52:27.525861+00:00',
        ),
        groupId: 'g1',
      );
      expect(back.categoryId, isNull);
      expect(back.type, EntryType.expense);
      expect(back.amountCents, 2550);
    });

    test('the category is not smuggled into the expression', () {
      final e = entry(note: 'petrol', expression: '160');
      final row = toSharedRow(
        entry: e,
        sharedFolderId: 1,
        localEntryId: 1,
        actorName: 'Sri',
      );
      expect(row.expression.contains('transport'), isFalse);
      expect(row.expression, '160');
    });

    test('an empty label is still an empty label, not the word null', () {
      final row = toSharedRow(
        entry: entry(note: ''),
        sharedFolderId: 1,
        localEntryId: 1,
        actorName: 'Sri',
      );
      expect(row.label, '');
      final back = fromSharedRow(row, groupId: 'g1');
      expect(back.note, '');
    });
  });

  group('timestamps', () {
    test('epoch ms -> ISO UTC -> epoch ms', () {
      const ms = 1752486747525;
      final iso = isoUtcFromMs(ms);
      expect(iso.endsWith('Z'), isTrue);
      expect(msFromIso(iso), ms);
    });

    test('a server timestamp with a +00:00 offset is understood', () {
      expect(
        msFromIso('2026-07-14T09:52:27.525861+00:00'),
        DateTime.utc(2026, 7, 14, 9, 52, 27, 525, 861).millisecondsSinceEpoch,
      );
    });

    test('a broken timestamp is null, never a crash', () {
      expect(msFromIso(null), isNull);
      expect(msFromIso(''), isNull);
      expect(msFromIso('yesterday'), isNull);
    });

    test('a live row has deleted_at null and a deleted one carries the stamp', () {
      final live = toSharedRow(
        entry: entry(),
        sharedFolderId: 1,
        localEntryId: 1,
        actorName: 'Sri',
      );
      expect(live.deletedAt, isNull);

      final dead = toSharedRow(
        entry: entry(deletedAt: 1752486747525),
        sharedFolderId: 1,
        localEntryId: 1,
        actorName: 'Sri',
      );
      expect(dead.deletedAt, isNotNull);
      expect(msFromIso(dead.deletedAt), 1752486747525);
    });
  });

  group('ids are derived once and never drift', () {
    test('the same entry id always yields the same local_entry_id', () {
      const id = '9f1c2f6a-2a7b-4a4a-9f4e-1b2c3d4e5f60';
      final a = deriveLocalEntryId(id);
      final b = deriveLocalEntryId(id);
      expect(a, b);
      expect(a, greaterThan(0));
      expect(a, lessThan(1125899906842624));
    });

    test('different ids mostly differ, and none is a fixed constant', () {
      final ids = List.generate(500, (i) => deriveLocalEntryId('entry-$i'));
      expect(ids.toSet().length, greaterThan(495));
    });

    test('the local id derived from a server row is stable across pulls', () {
      expect(sharedLocalId(3, 42), sharedLocalId(3, 42));
      expect(sharedLocalId(3, 42), isNot(sharedLocalId(4, 42)));
    });

    test('an unparseable entry id still yields a usable integer', () {
      expect(deriveLocalEntryId(''), greaterThan(0));
    });
  });

  group('audit rows', () {
    test('an edit carries both the old and the new values', () {
      final before = entry(cents: 16000, note: 'petrol');
      final after = entry(cents: 25000, note: 'diesel');
      final e = editedEvent(
        folderId: 1,
        entryId: 9,
        actorName: 'Sri',
        before: before,
        after: after,
      );
      expect(e.eventType, 'edited');
      expect(e.amount, -250.0);
      expect(e.label, 'diesel');
      expect(e.oldAmount, -160.0);
      expect(e.oldLabel, 'petrol');
    });

    test('a delete is a tombstone patch, never a row delete', () {
      final patch = toDeletePatchJson(actorName: 'Sri', atMs: 1752486747525);
      expect(patch.containsKey('deleted_at'), isTrue);
      expect(patch.containsKey('id'), isFalse);
      expect(patch['deleted_by'], 'Sri');
    });
  });
}
