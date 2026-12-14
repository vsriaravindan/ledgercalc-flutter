// "Add from messages": the review sheet between the phone's SMS inbox and a
// ledger entry.
//
// The rule this sheet is built around: **reading is not adding**. Opening it
// touches nothing in the database. Every row is off by default, the running
// total says exactly what confirming will do, and the write happens once, on
// the confirm tap, for the rows that are ticked.
//
// The filtering is not here — it is `spendingFrom` in `domain/sms_spending.dart`,
// which is where the owner's rule lives (a card repayment is not spending, a
// UPI debit is). This file only draws what that returns and remembers what has
// already been added, so the same message cannot be offered twice.
//
// Every state the read can end in gets its own sentence. The one that matters
// most is `permissionDenied`: telling a person "nothing found" when they never
// granted access sends them looking for a bug instead of a setting.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../data/sms_reader.dart';
import '../../domain/money.dart';
import '../../domain/sms_spending.dart';
import '../../state/ledger_store.dart';
import '../components/buttons.dart';
import '../components/glass.dart';
import '../theme/palette.dart';

/// The windows the sheet offers. 30 days is the default because that is the
/// question a person actually has — "what did I spend this month that I have
/// not written down".
const List<({int days, String label})> kMessageWindows =
    <({int days, String label})>[
      (days: 7, label: '7 days'),
      (days: 30, label: '30 days'),
      (days: 90, label: '90 days'),
      (days: 365, label: '1 year'),
    ];

/// Opens the review sheet. Resolves with how many entries were added, so the
/// caller can say so once instead of the sheet leaving a snackbar behind it.
Future<int> showMessagesSheet(BuildContext context, LedgerStore store) async {
  final added = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => _MessagesSheet(store: store),
  );
  return added ?? 0;
}

class _MessagesSheet extends StatefulWidget {
  const _MessagesSheet({required this.store});

  final LedgerStore store;

  @override
  State<_MessagesSheet> createState() => _MessagesSheetState();
}

class _MessagesSheetState extends State<_MessagesSheet> {
  LedgerStore get s => widget.store;

  int _days = 30;
  bool _reading = false;
  SmsReadOutcome? _outcome;
  List<SpendingCandidate> _candidates = const <SpendingCandidate>[];
  final Set<String> _picked = <String>{};

  /// Ids already turned into entries. Read once per load: a message that is in
  /// here is never drawn, so nothing the person already recorded comes back.
  Set<String> _used = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    setState(() {
      _reading = true;
      _picked.clear();
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    final since = now - _days * 24 * 60 * 60 * 1000;
    final result = await readInbox(sinceMs: since);
    final used = await s.smsMessageIdsUsed();
    // A second tap's answer can arrive after the sheet was popped; setState on
    // an unmounted state is the crash this guard prevents.
    if (!mounted) return;
    final fresh = result.messages.isEmpty
        ? <SpendingCandidate>[]
        : spendingFrom(result.messages)
              .where((c) => !used.contains(c.messageId))
              .toList();
    fresh.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    setState(() {
      _used = used;
      _outcome = result.outcome;
      _candidates = fresh;
      _reading = false;
    });
  }

  void _toggle(SpendingCandidate c) {
    setState(() {
      if (!_picked.add(c.messageId)) _picked.remove(c.messageId);
    });
  }

  List<SpendingCandidate> get _selected =>
      _candidates.where((c) => _picked.contains(c.messageId)).toList();

  Future<void> _confirm() async {
    final picks = _selected;
    if (picks.isEmpty) return;
    final added = await s.addFromMessages(picks);
    if (!mounted) return;
    Navigator.pop(context, added);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final picked = _selected;
    final outTotal = picked
        .where((c) => !c.isIncome)
        .fold<int>(0, (sum, c) => sum + c.amountCents);
    final inTotal = picked
        .where((c) => c.isIncome)
        .fold<int>(0, (sum, c) => sum + c.amountCents);

    // A *maximum* height, not a fixed one, and the Column sizes to its content.
    //
    // A fixed height made the sheet overflow on a short phone: the header, the
    // range chips and the confirm bar are all fixed, so the leftover given to
    // the list shrank below what those need and the Column clipped its own
    // children (84px at 320x640, still 20px once the chrome was trimmed). With
    // a cap the sheet is exactly as tall as its contents until they would pass
    // the cap, and only then does the list scroll inside it.
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        decoration: BoxDecoration(
          color: dark ? Palette.canvasLift : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: const Border(top: BorderSide(color: Palette.line)),
        ),
        // Flexible, not Expanded: the list takes what the chrome leaves, and a
        // short list does not stretch the sheet to the cap.
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Add from messages',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Nothing is added until you confirm.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconBtn(
                    icon: Icons.close_rounded,
                    tooltip: 'Close',
                    onTap: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 32,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  for (final w in kMessageWindows)
                    Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: Chip3(
                        label: w.label,
                        dense: true,
                        selected: _days == w.days,
                        onTap: () {
                          if (_days == w.days) return;
                          setState(() => _days = w.days);
                          unawaited(_read());
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Flexible(child: _body(dark)),
            if (!_reading && _candidates.isNotEmpty)
              _confirmBar(picked, outTotal, inTotal),
          ],
        ),
      ),
    );
  }

  Widget _body(bool dark) {
    if (_reading) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: Palette.cyan),
        ),
      );
    }
    switch (_outcome) {
      case SmsReadOutcome.permissionDenied:
        return _message(
          icon: Icons.lock_outline_rounded,
          title: 'Messages are not allowed',
          body:
              'LedgerCalc needs SMS permission to read your bank messages. '
              'Allow it for this app in Android settings, then try again.',
          retry: true,
        );
      case SmsReadOutcome.noProvider:
        return _message(
          icon: Icons.smartphone_rounded,
          title: 'No messages on this device',
          body: 'This device has no SMS inbox to read, so there is nothing to import here.',
        );
      case SmsReadOutcome.failed:
        return _message(
          icon: Icons.error_outline_rounded,
          title: 'Could not read messages',
          body: 'The inbox could not be opened. Try again in a moment.',
          retry: true,
        );
      case SmsReadOutcome.busy:
        return _message(
          icon: Icons.hourglass_empty_rounded,
          title: 'Still waiting',
          body:
              'A permission prompt is already open. Answer it, then try again.',
          retry: true,
        );
      case SmsReadOutcome.empty:
        return _message(
          icon: Icons.inbox_rounded,
          title: 'No messages in the last $_daysLabel',
          body: 'Nothing arrived in this window. Try a longer range.',
        );
      case SmsReadOutcome.ok:
        break;
      case null:
        return const SizedBox.shrink();
    }
    if (_candidates.isEmpty) {
      return _message(
        icon: Icons.receipt_long_rounded,
        title: 'Nothing to add in the last $_daysLabel',
        body: _used.isEmpty
            ? 'No spending messages were found in this range. Card payments and '
                  'repayments are left out on purpose.'
            : 'Every spending message in this range is already in the ledger.',
      );
    }
    // shrinkWrap so three rows make a short sheet and thirty make a full one:
    // a plain ListView takes every pixel it is offered, which left a dead gap
    // between the last row and the confirm bar.
    return ListView.separated(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      itemCount: _candidates.length,
      separatorBuilder: (_, _) =>
          const Divider(height: 1, color: Palette.lineFaint),
      itemBuilder: (context, i) => _row(_candidates[i]),
    );
  }

  String get _daysLabel => _days == 1 ? 'day' : '$_days days';

  Widget _row(SpendingCandidate c) {
    final on = _picked.contains(c.messageId);
    final when = DateTime.fromMillisecondsSinceEpoch(c.occurredAt);
    final account = c.accountTail.isEmpty ? null : c.accountTail;
    return Semantics(
      selected: on,
      button: true,
      label:
          '${c.label}, ${formatMoney(c.amountCents, symbol: s.currencySymbol)}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => _toggle(c),
        behavior: HitTestBehavior.opaque,
        child: Container(
          color: on
              ? Palette.violet.withValues(alpha: 0.08)
              : Colors.transparent,
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
          child: Row(
            children: [
              _Tick(on: on),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        DateFormat('d MMM').format(when),
                        if (account != null) 'A/c $account',
                        if (c.isIncome) 'in',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 11.5,
                        color: Palette.inkFaint,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${c.isIncome ? '+' : '−'}${formatMoney(c.amountCents, symbol: s.currencySymbol)}',
                style: TextStyle(
                  fontFamily: 'JetBrainsMono',
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: c.isIncome ? Palette.gain : Palette.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _confirmBar(
    List<SpendingCandidate> picked,
    int outTotal,
    int inTotal,
  ) {
    final count = picked.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Palette.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  count == 0
                      ? 'Nothing selected'
                      : '$count ${count == 1 ? 'message' : 'messages'} selected',
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  count == 0
                      ? 'Tick the spending you want in this ledger.'
                      : [
                          if (outTotal > 0)
                            '−${formatMoney(outTotal, symbol: s.currencySymbol)} out',
                          if (inTotal > 0)
                            '+${formatMoney(inTotal, symbol: s.currencySymbol)} in',
                        ].join(' · '),
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11.5,
                    color: Palette.inkFaint,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Btn3(
            label: 'Add to ledger',
            icon: const Icon(Icons.add_rounded),
            height: 44,
            onTap: count == 0 ? null : _confirm,
          ),
        ],
      ),
    );
  }

  Widget _message({
    required IconData icon,
    required String title,
    required String body,
    bool retry = false,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Glass(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 26),
        radius: Metrics.r20,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 34, color: Palette.violet.withValues(alpha: 0.85)),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (retry) ...[
              const SizedBox(height: 16),
              Btn3(
                label: 'Try again',
                kind: BtnKind.ghost,
                height: 42,
                onTap: _reading ? null : _read,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A tick that is drawn rather than a Checkbox, so the row keeps the sheet's
/// own shape; a Material checkbox inside this dark surface reads as a foreign
/// widget and steals 48px of width from the merchant name.
class _Tick extends StatelessWidget {
  const _Tick({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: on ? Palette.violet : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: on ? Palette.violet : Palette.lineStrong,
          width: 1.4,
        ),
      ),
      child: on
          ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
          : null,
    );
  }
}
