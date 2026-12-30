// What the other phone did, as a screen.
//
// The store already keeps the records (`LedgerStore.notices`) and turns each one
// into a sentence — "Sri deleted −₹1,200.00 — Petrol (2209*3)". This file is
// only the reading surface: a badge on the ledger header that opens this list,
// the list itself, and the two rules that make it honest:
//
//  * Opening the list marks rows as read for their "New" highlight, but the
//    header alert symbol counts every notice still kept. It disappears only
//    when the person deletes the alerts, one by one or with Clear all.
//  * A row is never a snackbar. A snackbar disappears in four seconds; a change
//    on the other phone has to still be there the next morning.
//
// Nothing here talks to the network. The store's own lifecycle observer pulls
// every 20 seconds while the app is open, so this list simply repaints when the
// store notifies.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../data/notice.dart';
import '../../state/ledger_store.dart';
import '../components/buttons.dart';
import '../theme/palette.dart';

/// Opens the notice list and marks what it showed as seen.
///
/// Marking happens after the sheet is built, so the rows still carry their
/// unseen dot on this first look — the dot is the person's cue to read them,
/// and clearing it before they are on screen would hide that.
Future<void> showNoticesSheet(BuildContext context, LedgerStore store) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => _NoticesSheet(store: store),
  );
}

class _NoticesSheet extends StatefulWidget {
  const _NoticesSheet({required this.store});

  final LedgerStore store;

  @override
  State<_NoticesSheet> createState() => _NoticesSheetState();
}

class _NoticesSheetState extends State<_NoticesSheet> {
  /// The ids this sheet opened onto, captured before anything is marked seen,
  /// so the rows can keep their "new" dot for this visit.
  late final Set<String> _fresh;

  LedgerStore get s => widget.store;

  @override
  void initState() {
    super.initState();
    _fresh = {
      for (final n in s.notices)
        if (n.isUnseen) n.id,
    };
    // After the first frame: the list is on screen, so it is safe to clear the
    // badge. Marking inside initState would repaint the store mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(s.markNoticesSeen());
    });
    // A pull may land while the sheet is open; ask for the newest once.
    unawaited(s.refreshNotices());
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final notices = s.notices;
        return Container(
          decoration: BoxDecoration(
            color: dark ? Palette.canvasLift : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: const Border(top: BorderSide(color: Palette.line)),
          ),
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 16,
            bottom: MediaQuery.of(context).viewPadding.bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'What changed',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Changes the other phone made to your shared ledgers',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (notices.isNotEmpty)
                    TextButton(
                      onPressed: () => s.clearNotices(),
                      child: const Text('Clear all'),
                    ),
                  IconBtn(
                    icon: Icons.close_rounded,
                    tooltip: 'Close',
                    onTap: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (notices.isEmpty)
                _empty()
              else
                // Bounded so a hundred notices scroll inside the sheet rather
                // than pushing it past the top of the screen.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.62,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: notices.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) => _row(
                      context,
                      notices[i],
                      fresh: _fresh.contains(notices[i].id),
                    ),
                  ),
                ),
              if (s.syncing) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    const SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: Palette.cyan,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Checking for changes…',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _empty() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 30),
      child: Center(
        child: Column(
          children: [
            const Icon(Icons.check_circle_outline_rounded,
                size: 34, color: Palette.inkFaint),
            const SizedBox(height: 12),
            Text(
              'Nothing has changed on the other phone',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 5),
            Text(
              'Deletes, edits and restores from a shared phone show up here, '
              'and stay until you delete them.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  /// One notice. The sentence is the store's, not this file's: it is the string
  /// the tests pin and the one the person asked for, so the screen must not
  /// rebuild it differently.
  Widget _row(BuildContext context, SyncNotice n, {required bool fresh}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // The alert list is shared across every ledger, so each row has to say
    // which ledger the other phone changed. Without this, "Visakan deleted
    // −₹405 — Poori" is ambiguous when two or more ledgers are joined.
    String? ledgerName;
    for (final g in s.snapshot.groups) {
      if (g.id == n.groupId) {
        ledgerName = g.name;
        break;
      }
    }
    final (color, icon) = switch (n.kind) {
      SyncNoticeKind.deleted => (Palette.loss, Icons.delete_outline_rounded),
      SyncNoticeKind.restored => (Palette.gain, Icons.undo_rounded),
      SyncNoticeKind.edited => (Palette.warn, Icons.edit_rounded),
      SyncNoticeKind.added => (Palette.cyan, Icons.add_rounded),
    };
    final when = n.at == 0
        ? ''
        : DateFormat('d MMM, h:mm a')
            .format(DateTime.fromMillisecondsSinceEpoch(n.at));

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: fresh
            ? color.withValues(alpha: dark ? 0.10 : 0.06)
            : (dark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF7F8FC)),
        borderRadius: BorderRadius.circular(Metrics.r16),
        border: Border.all(
          color: fresh
              ? color.withValues(alpha: 0.34)
              : (dark ? Palette.line : const Color(0xFFE7EAF2)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (ledgerName != null && ledgerName.trim().isNotEmpty) ...[
                  _ledgerChip(ledgerName.trim(), dark),
                  const SizedBox(height: 5),
                ],
                Text(
                  // The person's line, verbatim, in this app's currency.
                  n.sentence(symbol: s.currencySymbol),
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (when.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (fresh) ...[
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        fresh ? 'New · $when' : when,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 10.5,
                          color: fresh ? color : Palette.inkFaint,
                          fontWeight: fresh ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            icon: const Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: Palette.loss,
            ),
            tooltip: 'Delete alert',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: () => s.deleteNotice(n.id),
          ),
        ],
      ),
    );
  }

  /// The ledger's name on a small folder chip, so every alert says where the
  /// change happened.
  Widget _ledgerChip(String name, bool dark) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 230),
      padding: const EdgeInsets.fromLTRB(7, 3, 9, 3),
      decoration: BoxDecoration(
        color: Palette.violet.withValues(alpha: dark ? 0.16 : 0.09),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Palette.violet.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.folder_rounded,
            size: 11,
            color: dark ? Palette.ink : Palette.violetDeep,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.15,
                color: dark ? Palette.ink : Palette.violetDeep,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
