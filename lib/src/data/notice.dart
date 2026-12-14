// What the other phone did to a shared ledger.
//
// The person's rule: a change made on one device must never be silent on the
// other. The server tables cannot change, so the deletion's own row is the only
// record of who did it — `deleted_by` and `deleted_at` on `shared_entries`. A
// pull reads those and turns each one into a notice this device can show in the
// person's own words:
//
//   "Ravi deleted ₹1,200.00 — Petrol (2209*3)"   on 12 Dec, 7:38 PM
//
// A notice is a record, not a message: it stays until dismissed, so a phone that
// was closed at the time still shows it when it opens. Nothing is hidden behind
// a snackbar that can vanish before the person looks.
//
// The same table carries edits and restores, because "who changed my entry"
// is the same question and the person asked for the same protection from being
// short-changed on a shared ledger.
import '../domain/money.dart';
import 'models.dart';

/// What happened. `deleted` and `edited` are the two the server can prove;
/// `added` is a new row arriving rather than a change to one already seen.
enum SyncNoticeKind { added, edited, deleted, restored }

SyncNoticeKind syncNoticeKindFromName(String s) => switch (s) {
      'added' => SyncNoticeKind.added,
      'edited' => SyncNoticeKind.edited,
      'restored' => SyncNoticeKind.restored,
      _ => SyncNoticeKind.deleted,
    };

/// One notice, as stored and as shown.
class SyncNotice {
  const SyncNotice({
    required this.id,
    required this.groupId,
    required this.kind,
    required this.actorName,
    required this.entryLocalId,
    required this.at,
    this.amountCents,
    this.entryType,
    this.label = '',
    this.expression = '',
    this.oldAmountCents,
    this.oldLabel = '',
    this.oldExpression = '',
    this.seenAt,
  });

  final String id;
  final String groupId;
  final SyncNoticeKind kind;

  /// The name the other phone had set when it made the change. Empty when the
  /// server row did not record one — the sentence then says "another phone".
  final String actorName;

  /// The local id the entry was pulled under, so tapping the notice can open the
  /// row. Empty when the row was removed here already.
  final String entryLocalId;

  final int at;
  final int? amountCents;
  final EntryType? entryType;
  final String label;
  final String expression;

  /// What the entry said before an edit, so the notice can show both sides.
  final int? oldAmountCents;
  final String oldLabel;
  final String oldExpression;

  final int? seenAt;

  bool get isUnseen => seenAt == null;

  /// Who did it, in the person's words. A row the server stored without a name
  /// still says something honest about the actor, rather than a blank.
  String get actor => actorName.trim().isEmpty ? 'another phone' : actorName.trim();

  /// The money as the person reads it: "₹1,200.00", income/expense included.
  String amountText(String symbol) {
    final c = amountCents;
    if (c == null) return '';
    final base = formatMoney(c, symbol: symbol);
    return entryType == EntryType.income ? '+$base' : '−$base';
  }

  /// What was deleted or changed, with the calculator expression when there was
  /// one. This is the part the person asked for: "show the actual msg and calc".
  String get entryText {
    final note = label.trim();
    final expr = expression.trim();
    final amount = amountCents == null ? '' : formatMoney(amountCents!);
    final what = note.isNotEmpty ? note : (expr.isNotEmpty ? expr : amount);
    if (expr.isNotEmpty && expr != what) return '$what ($expr)';
    return what.isEmpty ? 'an entry' : what;
  }

  /// One line, fit for a list row or a snackbar.
  ///
  ///   "Ravi deleted −₹1,200.00 — Petrol (2209*3)"
  ///   "Ravi changed ₹900.00 → ₹400.00 — Petrol"
  ///   "Ravi restored −₹1,200.00 — Petrol"
  ///   "Ravi added −₹950.00 — Dinner"
  ///
  /// The sign belongs only on the single amount a delete, restore or add is
  /// about, where it says which way the money moved. An edit shows two
  /// **magnitudes**, because the server keeps no type for the old value: signing
  /// only the new side would read as "₹900 became −₹400", implying the entry
  /// flipped from income to expense whenever it merely shrank.
  String sentence({String symbol = '₹'}) {
    final who = actor;
    final now = amountText(symbol);
    final was = oldAmountCents;
    switch (kind) {
      case SyncNoticeKind.deleted:
        return '$who deleted $now — $entryText';
      case SyncNoticeKind.restored:
        return '$who restored $now — $entryText';
      case SyncNoticeKind.edited:
        final wasNote = oldLabel.trim();
        final nowNote = label.trim();
        final noteChange = wasNote != nowNote && nowNote.isNotEmpty && wasNote.isNotEmpty
            ? ' ($wasNote → $nowNote)'
            : '';
        if (was == null) return '$who changed $now — $entryText$noteChange';
        final before = formatMoney(was, symbol: symbol);
        final after = formatMoney(amountCents ?? 0, symbol: symbol);
        if (before == after) return '$who changed $entryText$noteChange';
        return '$who changed $before → $after — $entryText$noteChange';
      case SyncNoticeKind.added:
        return '$who added $now — $entryText';
    }
  }

  SyncNotice copyWith({int? seenAt}) => SyncNotice(
        id: id,
        groupId: groupId,
        kind: kind,
        actorName: actorName,
        entryLocalId: entryLocalId,
        at: at,
        amountCents: amountCents,
        entryType: entryType,
        label: label,
        expression: expression,
        oldAmountCents: oldAmountCents,
        oldLabel: oldLabel,
        oldExpression: oldExpression,
        seenAt: seenAt ?? this.seenAt,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'group_id': groupId,
        'kind': kind.name,
        'actor_name': actorName,
        'entry_local_id': entryLocalId,
        'amount_cents': amountCents,
        'entry_type': entryType?.name,
        'label': label,
        'expression': expression,
        'old_amount_cents': oldAmountCents,
        'old_label': oldLabel,
        'old_expression': oldExpression,
        'at': at,
        'seen_at': seenAt,
      };

  static SyncNotice fromRow(Map<String, Object?> r) => SyncNotice(
        id: (r['id'] as String?) ?? '',
        groupId: (r['group_id'] as String?) ?? '',
        kind: syncNoticeKindFromName((r['kind'] as String?) ?? 'deleted'),
        actorName: (r['actor_name'] as String?) ?? '',
        entryLocalId: (r['entry_local_id'] as String?) ?? '',
        amountCents: r['amount_cents'] as int?,
        entryType: (r['entry_type'] as String?) == 'income'
            ? EntryType.income
            : ((r['entry_type'] as String?) == 'expense' ? EntryType.expense : null),
        label: (r['label'] as String?) ?? '',
        expression: (r['expression'] as String?) ?? '',
        oldAmountCents: r['old_amount_cents'] as int?,
        oldLabel: (r['old_label'] as String?) ?? '',
        oldExpression: (r['old_expression'] as String?) ?? '',
        at: (r['at'] as int?) ?? 0,
        seenAt: r['seen_at'] as int?,
      );
}
