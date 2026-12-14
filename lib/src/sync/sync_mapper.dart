// Pure mapping between the app's models and the frozen Supabase tables.
//
// The server schema is fixed, so this file is where every mismatch is resolved.
// Nothing here does I/O, nothing here throws for bad data, and the only double
// in the app lives here for one expression at the network boundary.
import '../data/models.dart';
import '../data/notice.dart';
import 'sync_models.dart';

/// How many cents in a shared-amount unit. `amount` is rupees on the server.
const int kCentsPerUnit = 100;

/// Local entry -> the server's signed amount. Income is positive, expense is
/// negative; the magnitude is the same positive cents the app stores.
///
/// This is the single place a double is allowed, and it is derived from an int,
/// so `(cents / 100).round() * 100 == cents` for every amount ≤ 2^52 cents.
double sharedAmountFor(int amountCents, EntryType type) {
  final magnitude = amountCents.abs().toDouble() / kCentsPerUnit;
  return type == EntryType.income ? magnitude : -magnitude;
}

/// Server amount -> (type, positive magnitude in cents). Zero is an expense of
/// nothing, which is what the old app wrote when a row was empty.
({EntryType type, int cents}) localAmountFor(double amount) {
  final cents = (amount * kCentsPerUnit).round();
  return (
    type: amount >= 0 ? EntryType.income : EntryType.expense,
    cents: cents.abs(),
  );
}

/// Epoch ms -> ISO-8601 UTC, the format both `created_at` and `deleted_at` use.
String isoUtcFromMs(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

/// ISO-8601 with or without a zone -> epoch ms. Null for anything unparseable,
/// so a bad server row never crashes a pull.
int? msFromIso(Object? raw) {
  if (raw == null) return null;
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  final parsed = DateTime.tryParse(s);
  return parsed?.millisecondsSinceEpoch;
}

/// Local entry -> a draft row for insert. `createdAt` carries the entry's own
/// date so the other device restores the day it happened, not the day it synced.
/// The caller may drop it (see [asInsertWithoutCreatedAt]) when a server rejects
/// an explicit timestamp.
SharedEntryRow toSharedRow({
  required LedgerEntry entry,
  required int sharedFolderId,
  required int localEntryId,
  required String actorName,
}) =>
    SharedEntryRow(
      id: 0,
      sharedFolderId: sharedFolderId,
      localEntryId: localEntryId,
      amount: sharedAmountFor(entry.amountCents, entry.type),
      label: entry.note,
      expression: entry.expression,
      createdBy: actorName,
      createdAt: isoUtcFromMs(entry.occurredAt),
      deletedAt: entry.deletedAt == null ? null : isoUtcFromMs(entry.deletedAt!),
    );

/// The same row with the timestamp left to the server's default.
SharedEntryRow asInsertWithoutCreatedAt(SharedEntryRow row) => SharedEntryRow(
      id: row.id,
      sharedFolderId: row.sharedFolderId,
      localEntryId: row.localEntryId,
      amount: row.amount,
      label: row.label,
      expression: row.expression,
      createdBy: row.createdBy,
      createdAt: null,
      deletedAt: row.deletedAt,
      deletedBy: row.deletedBy,
    );

/// Server row -> a local entry.
///
/// [localId] is the local row this server row belongs to when it is known (see
/// [SharedLedgerRepository.pullEntries]); it is what stops a device's own entry
/// coming back as a second row. Without it the id is derived from the server
/// row, which is stable across pulls either way.
///
/// `categoryId` stays null: categories have no column on the server, so a joined
/// entry always lands in `Categories.fallback` and the UI shows "Other".
LedgerEntry fromSharedRow(
  SharedEntryRow row, {
  required String groupId,
  String? localId,
}) {
  final local = localAmountFor(row.amount);
  return LedgerEntry(
    id: localId ?? sharedLocalId(row.sharedFolderId, row.id),
    groupId: groupId,
    type: local.type,
    amountCents: local.cents,
    categoryId: null,
    note: row.label,
    expression: row.expression,
    occurredAt: msFromIso(row.createdAt) ?? 0,
    recurrence: Recurrence.none,
    deletedAt: msFromIso(row.deletedAt),
    syncKey: 'shared:${row.sharedFolderId}:${row.id}',
  );
}

/// An edit that has not reached the server yet wins over the server's older
/// copy, or the pull would undo the person's own change in front of them. The
/// push that is still queued (or the next one) brings the server up to date
/// instead.
LedgerEntry mergeLocalWhenDirty(
  LedgerEntry incoming,
  LedgerEntry local, {
  required bool dirty,
}) =>
    !dirty
        ? incoming
        : incoming.copyWith(
            type: local.type,
            amountCents: local.amountCents,
            note: local.note,
            expression: local.expression,
            deletedAt: local.deletedAt,
            clearDeletedAt: local.deletedAt == null,
          );

/// Stable local id for an entry that came from the server.
String sharedLocalId(int folderId, int rowId) => 'sh$folderId-$rowId';

/// An edit as a PostgREST patch. Only the columns that can change.
Map<String, dynamic> toPatchJson({
  required LedgerEntry entry,
  required String actorName,
}) =>
    {
      'amount': sharedAmountFor(entry.amountCents, entry.type),
      'label': entry.note,
      'expression': entry.expression,
      'updated_at': isoUtcFromMs(DateTime.now().millisecondsSinceEpoch),
      'updated_by': actorName,
    };

/// A delete as a PostgREST patch: tombstone, never a row delete.
Map<String, dynamic> toDeletePatchJson({
  required String actorName,
  required int atMs,
}) =>
    {
      'deleted_at': isoUtcFromMs(atMs),
      'deleted_by': actorName,
    };

/// Undo of a delete: clear the tombstone, and say who undid it.
///
/// Without this, pressing UNDO on a shared ledger only fixed this phone. The
/// server row stayed tombstoned, so the next pull deleted it again here and the
/// other phone was told it had been deleted — twice, by someone who had visibly
/// put it back. A person restoring their own row must not look like a cheat.
Map<String, dynamic> toRestorePatchJson({required String actorName}) => {
      'deleted_at': null,
      'deleted_by': null,
      'updated_at': isoUtcFromMs(DateTime.now().millisecondsSinceEpoch),
      'updated_by': actorName,
    };

/// Audit event for an add, with the values as they now stand.
SyncEventRow addedEvent({
  required int folderId,
  required int? entryId,
  required String actorName,
  required LedgerEntry entry,
}) =>
    SyncEventRow(
      sharedFolderId: folderId,
      eventType: 'added',
      entryId: entryId,
      actorName: actorName,
      amount: sharedAmountFor(entry.amountCents, entry.type),
      label: entry.note,
      expression: entry.expression,
    );

/// Audit event for an edit, carrying both old and new so the other device can
/// show what changed.
SyncEventRow editedEvent({
  required int folderId,
  required int? entryId,
  required String actorName,
  required LedgerEntry before,
  required LedgerEntry after,
}) =>
    SyncEventRow(
      sharedFolderId: folderId,
      eventType: 'edited',
      entryId: entryId,
      actorName: actorName,
      amount: sharedAmountFor(after.amountCents, after.type),
      label: after.note,
      expression: after.expression,
      oldAmount: sharedAmountFor(before.amountCents, before.type),
      oldLabel: before.note,
      oldExpression: before.expression,
    );

/// Audit event for a tombstone.
SyncEventRow deletedEvent({
  required int folderId,
  required int? entryId,
  required String actorName,
  required LedgerEntry entry,
}) =>
    SyncEventRow(
      sharedFolderId: folderId,
      eventType: 'deleted',
      entryId: entryId,
      actorName: actorName,
      amount: sharedAmountFor(entry.amountCents, entry.type),
      label: entry.note,
      expression: entry.expression,
    );

/// The notice a server row amounts to, or null when nothing changed that this
/// person needs to be told about.
///
/// This is the anti-cheating rule, and it reads only what the server recorded:
/// `deleted_by` / `deleted_at` on the row itself, `updated_by` / `updated_at`
/// for an edit. The other phone cannot make a deletion look like nothing,
/// because the tombstone is the row and not a message from it.
///
/// Null in these cases, each for a reason:
///  * the actor is this person — you do not need telling what you did;
///  * the change was already reported (the local copy already shows it), so a
///    pull every ten seconds cannot produce the same notice ten times;
///  * a live row this device has never held — that is simply new, not tampering.
SyncNotice? noticeForRow({
  required SharedEntryRow row,
  required String groupId,
  required String localEntryId,
  required String me,
  required LedgerEntry? before,
}) {
  final wasDeletedBefore = before?.deletedAt != null;
  final at = msFromIso(row.deletedAt) ?? msFromIso(row.updatedAt) ?? 0;
  final stamp = at == 0 ? DateTime.now().millisecondsSinceEpoch : at;

  if (row.isDeleted) {
    // Only worth reporting when this device actually had the row: a tombstone
    // for something the person never saw removed no money from their screen, and
    // a notice about it would be noise, not protection.
    if (wasDeletedBefore || before == null) return null;
    final actor = row.deletedBy?.trim().isNotEmpty == true
        ? row.deletedBy!.trim()
        : row.createdBy.trim();
    if (actor.isNotEmpty && actor == me.trim()) return null;
    final local = localAmountFor(row.amount);
    return SyncNotice(
      id: 'del:${row.sharedFolderId}:${row.id}',
      groupId: groupId,
      kind: SyncNoticeKind.deleted,
      actorName: actor,
      entryLocalId: localEntryId,
      at: stamp,
      amountCents: local.cents,
      entryType: local.type,
      label: row.label,
      expression: row.expression,
    );
  }

  // A live row this device has never held: a row someone else added, which is
  // news — a member can invent a payment between phones that never happened.
  if (before == null) {
    final created = msFromIso(row.createdAt);
    final updated = msFromIso(row.updatedAt);
    final looksRestored = updated != null && created != null && updated > created;
    final actor = row.createdBy.trim();
    // Never report this device's own rows back to it.
    if (actor.isNotEmpty && actor == me.trim()) return null;
    final local = localAmountFor(row.amount);
    if (!looksRestored) {
      return SyncNotice(
        id: 'add:${row.sharedFolderId}:${row.id}',
        groupId: groupId,
        kind: SyncNoticeKind.added,
        actorName: actor,
        entryLocalId: localEntryId,
        at: created ?? DateTime.now().millisecondsSinceEpoch,
        amountCents: local.cents,
        entryType: local.type,
        label: row.label,
        expression: row.expression,
      );
    }
  }

  // A live row that changed under this device.
  final copy = before;
  if (copy == null) {
    // No copy here and nothing was deleted: could be a row pulled for the first
    // time, or a restore of a row this device had already dropped. Only the
    // second is news, and it cannot be told apart from a new row without the
    // update stamp, so a restored row is reported and a new one is not.
    final updated = msFromIso(row.updatedAt);
    final created = msFromIso(row.createdAt);
    final looksRestored = updated != null && created != null && updated > created;
    if (!looksRestored) return null;
  } else {
    final owedRestore = copy.deletedAt != null;
    final changed = copy.amountCents != localAmountFor(row.amount).cents ||
        copy.note != row.label ||
        copy.expression != row.expression ||
        copy.type != localAmountFor(row.amount).type;
    if (!owedRestore && !changed) return null;
  }

  final actor = (row.updatedBy ?? '').trim().isNotEmpty
      ? row.updatedBy!.trim()
      : row.createdBy.trim();
  if (actor.isNotEmpty && actor == me.trim()) return null;

  final local = localAmountFor(row.amount);
  final restored = copy != null && copy.deletedAt != null;
  return SyncNotice(
    id: '${restored ? 'res' : 'edit'}:${row.sharedFolderId}:${row.id}:$stamp',
    groupId: groupId,
    kind: restored ? SyncNoticeKind.restored : SyncNoticeKind.edited,
    actorName: actor,
    entryLocalId: localEntryId,
    at: stamp,
    amountCents: local.cents,
    entryType: local.type,
    label: row.label,
    expression: row.expression,
    oldAmountCents: copy?.amountCents,
    oldLabel: copy?.note ?? '',
    oldExpression: copy?.expression ?? '',
  );
}
