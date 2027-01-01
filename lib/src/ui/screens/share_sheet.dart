// Sharing made visible per ledger.
//
// Every ledger is either Private (only on this phone) or Shared (a six-digit
// code links it to another phone). This file holds the three pieces that make
// that status obvious and keep sharing one tap away:
//
//  * [LedgerShareChip] — the little Private / Shared pill shown next to the
//    ledger name, on every row of the ledger picker and in Settings.
//  * [showShareLedgerSheet] — the share screen for one specific ledger: its
//    status, the code to copy, pull-new-entries, or the one-tap Share action.
//  * [showJoinCodeDialog] — the six-digit join prompt, reused by the picker
//    and Settings so joining does not hide in one corner of the app.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../data/models.dart';
import '../../state/ledger_store.dart';
import '../../sync/shared_ledger_repository.dart';
import '../components/buttons.dart';
import '../components/glass.dart';
import '../components/glyph_mark.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';

/// The Private / Shared pill for one ledger.
///
/// The code is read from the group row when it is there and falls back to the
/// sync layer's stored mapping, so ledgers joined before the column existed
/// still read as Shared.
class LedgerShareChip extends StatefulWidget {
  const LedgerShareChip({
    super.key,
    required this.store,
    required this.group,
    this.onTap,
    this.showCode = false,
  });

  final LedgerStore store;
  final LedgerGroup group;
  final VoidCallback? onTap;

  /// Show the six digits inside the chip ("Shared · 482913"). Off for the
  /// compact chip beside the ledger title.
  final bool showCode;

  @override
  State<LedgerShareChip> createState() => _LedgerShareChipState();
}

class _LedgerShareChipState extends State<LedgerShareChip> {
  String? _code;

  @override
  void initState() {
    super.initState();
    _code = widget.group.shareCode;
    _resolve();
  }

  @override
  void didUpdateWidget(covariant LedgerShareChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group.id != widget.group.id ||
        oldWidget.group.shareCode != widget.group.shareCode) {
      _code = widget.group.shareCode;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    var code = widget.group.shareCode;
    if (code == null || code.isEmpty) {
      try {
        code = await widget.store.shareCodeFor(widget.group.id);
      } catch (_) {
        code = null;
      }
    }
    if (!mounted) return;
    if (code != _code) setState(() => _code = code);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final code = _code?.trim();
    final shared = code != null && code.isNotEmpty;
    final fg = shared
        ? (dark ? Palette.cyan : const Color(0xFF0E7490))
        : (dark ? Palette.inkDim : const Color(0xFF5A6377));
    final bg = shared
        ? (dark ? Palette.cyan.withValues(alpha: 0.14) : const Color(0xFFE6F8FC))
        : (dark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF1F3F8));
    final border = shared
        ? Palette.cyan.withValues(alpha: 0.42)
        : (dark ? Palette.line : const Color(0xFFE0E4EE));
    final label = shared
        ? (widget.showCode ? 'Shared · $code' : 'Shared')
        : 'Private';
    final status = shared ? 'Shared' : 'Private';

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            shared ? Icons.people_alt_rounded : Icons.lock_outline_rounded,
            size: 11,
            color: fg,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.15,
              color: fg,
            ),
          ),
        ],
      ),
    );

    final semanticsLabel = shared
        ? '${widget.group.name}: $status${widget.showCode ? ', code $code' : ''}'
        : '${widget.group.name}: Private';

    final content = Semantics(
      button: widget.onTap != null,
      label: widget.onTap == null
          ? semanticsLabel
          : '$semanticsLabel. Tap to ${shared ? 'see share code' : 'share'}.',
      excludeSemantics: true,
      child: widget.onTap == null
          ? pill
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: pill,
              ),
            ),
    );
    return content;
  }
}

/// Opens the share screen for one specific ledger.
Future<void> showShareLedgerSheet(
  BuildContext context, {
  required LedgerStore store,
  required String groupId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => _ShareLedgerSheet(store: store, groupId: groupId),
  );
}

class _ShareLedgerSheet extends StatefulWidget {
  const _ShareLedgerSheet({required this.store, required this.groupId});

  final LedgerStore store;
  final String groupId;

  @override
  State<_ShareLedgerSheet> createState() => _ShareLedgerSheetState();
}

class _ShareLedgerSheetState extends State<_ShareLedgerSheet> {
  String? _code;
  bool _loading = true;
  bool _busy = false;
  bool _syncing = false;
  bool _stopping = false;
  bool _joining = false;
  bool _copied = false;
  bool _isOwner = false;
  bool _ownerKnown = false;
  String? _note;
  bool _noteIsError = false;

  LedgerStore get s => widget.store;

  @override
  void initState() {
    super.initState();
    _resolveCode();
    _resolveOwner();
  }

  Future<void> _resolveOwner() async {
    final owner = await s.isShareOwner(widget.groupId);
    if (!mounted) return;
    setState(() {
      _isOwner = owner;
      _ownerKnown = true;
    });
  }

  /// Joins someone else's ledger by its six-digit code from any share sheet.
  /// On success the joined ledger becomes the open one and the sheet closes
  /// onto it, so the entries that just arrived are on screen.
  Future<void> _joinWithCode() async {
    final code = await showJoinCodeDialog(context);
    if (code == null || !mounted) return;
    setState(() {
      _joining = true;
      _note = null;
    });
    try {
      final r = await s.joinByCode(code);
      if (!mounted) return;
      if (r.ok) {
        await s.selectGroup(s.activeGroupId);
        if (!mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(SnackBar(content: Text(joinResultMessage(r))));
        return;
      }
      setState(() {
        _joining = false;
        _note = r.error ?? 'Could not join that ledger.';
        _noteIsError = true;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _joining = false;
          _note = 'Could not join: $e';
          _noteIsError = true;
        });
      }
    }
  }

  Future<void> _confirmStop() async {
    final g = _group;
    if (g == null) return;
    var owner = _isOwner;
    if (!_ownerKnown) {
      owner = await s.isShareOwner(widget.groupId);
      if (!mounted) return;
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: dark ? Palette.canvasLift : Colors.white,
        title: Text("Stop sharing '${g.name}'?"),
        content: Text(
          owner
              ? 'The six-digit code stops working, and linked phones on this '
                  'version stop syncing on their next check. Every phone keeps '
                  'the entries it already has; this ledger becomes Private on '
                  'this phone.'
              : 'You stop sending and receiving changes for this ledger. Your '
                  'entries stay on this phone as a Private ledger; the owner '
                  'and other members keep theirs.',
          style: const TextStyle(fontFamily: 'Inter', fontSize: 13.5),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Stop sharing',
              style: TextStyle(color: Palette.loss, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _stopping = true;
      _note = null;
    });
    try {
      final r = await s.stopSharingGroup(widget.groupId);
      if (!mounted) return;
      if (r.ok) {
        setState(() {
          _code = null;
          _copied = false;
          _isOwner = false;
          _ownerKnown = true;
          _note = 'Sharing stopped. This ledger is Private now.';
          _noteIsError = false;
        });
      } else {
        setState(() {
          _note = r.error ?? 'Could not stop sharing.';
          _noteIsError = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _note = 'Could not stop sharing: $e';
          _noteIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  LedgerGroup? get _group {
    for (final g in s.snapshot.groups) {
      if (g.id == widget.groupId) return g;
    }
    return null;
  }

  Future<void> _resolveCode() async {
    var code = _group?.shareCode;
    if (code == null || code.isEmpty) {
      try {
        code = await s.shareCodeFor(widget.groupId);
      } catch (_) {
        code = null;
      }
    }
    if (!mounted) return;
    setState(() {
      _code = code;
      _loading = false;
    });
  }

  Future<void> _share() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final r = await s.shareGroupById(widget.groupId);
      if (!mounted) return;
      if (r.ok && r.code != null) {
        setState(() {
          _code = r.code;
          _copied = false;
          _note = 'Shared. Give the code to whoever should join.';
          _noteIsError = false;
        });
      } else {
        setState(() {
          _note = r.error ?? 'Could not share.';
          _noteIsError = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _note = 'Could not share: $e';
          _noteIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    setState(() {
      _copied = true;
      _note = 'Code $code copied.';
      _noteIsError = false;
    });
  }

  Future<void> _sync() async {
    setState(() {
      _syncing = true;
      _note = null;
    });
    try {
      final n = await s.syncNow();
      if (!mounted) return;
      final err = s.lastSyncError;
      if (err != null && err.isNotEmpty) {
        setState(() {
          _note = "Couldn't reach the server: $err";
          _noteIsError = true;
        });
      } else {
        setState(() {
          _note = n == 0
              ? 'Already up to date.'
              : '$n ${n == 1 ? 'entry' : 'entries'} pulled from your shared ledgers.';
          _noteIsError = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _note = 'Could not reach the server: $e';
          _noteIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final g = _group;
        final code = _code?.trim();
        final shared = code != null && code.isNotEmpty;
        final ready = s.syncReady;
        return Container(
          decoration: BoxDecoration(
            color: dark ? Palette.canvasLift : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: const Border(top: BorderSide(color: Palette.line)),
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.viewPaddingOf(context).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: dark ? Palette.lineStrong : const Color(0xFFD8DDE8),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (g != null) ...[
                    CategoryPlate(id: g.id, colorHex: g.colorHex, size: 40),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          g?.name ?? 'Ledger',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            if (g != null)
                              LedgerShareChip(store: s, group: g, showCode: false),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                !shared
                                    ? 'Only on this phone'
                                    : 'On your friend’s phone too',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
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
              const SizedBox(height: 18),
              if (g == null)
                Text(
                  'That ledger is no longer here.',
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 26),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Palette.cyan),
                    ),
                  ),
                )
              else if (!shared) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: dark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF5F7FB),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: dark ? Palette.line : const Color(0xFFE4E8F1),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: (dark ? Palette.inkDim : const Color(0xFF5A6377))
                              .withValues(alpha: 0.14),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.lock_outline_rounded,
                          size: 16,
                          color: dark ? Palette.inkDim : const Color(0xFF5A6377),
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Private ledger',
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'No one else can see it. Share it to get a six-digit code — '
                              'anyone who types that code gets this ledger on their phone, '
                              'and new entries flow both ways.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // Share this ledger or join someone else's by code, side by
                // side — the two halves of sharing a ledger live together.
                Row(
                  children: [
                    Expanded(
                      child: Btn3(
                        label: 'Share ledger',
                        icon: const Icon(Icons.people_alt_rounded),
                        height: 50,
                        labelSize: 13.5,
                        busy: _busy,
                        onTap: ready && !_busy ? _share : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Btn3(
                        label: 'Join with code',
                        kind: BtnKind.ghost,
                        icon: const Icon(Icons.key_rounded),
                        height: 50,
                        labelSize: 13.5,
                        busy: _joining,
                        onTap: ready && !_joining ? _joinWithCode : null,
                      ),
                    ),
                  ],
                ),
                if (!ready)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'Sharing needs a connection to set up.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
                  decoration: BoxDecoration(
                    color: Palette.cyan.withValues(alpha: dark ? 0.10 : 0.08),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Palette.cyan.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const MicroLabel('Share code', color: Palette.cyan),
                            const SizedBox(height: 5),
                            Text(
                              code,
                              style: const TextStyle(
                                fontFamily: 'JetBrainsMono',
                                fontFamilyFallback: kMonoFallback,
                                fontSize: 30,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 7,
                                color: Palette.cyan,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Anyone who types this code in Join gets this ledger.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      IconBtn(
                        icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
                        tooltip: _copied ? 'Copied' : 'Copy code',
                        onTap: () => _copy(code),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Btn3(
                        label: 'Pull entries',
                        semanticLabel: 'Pull new entries now',
                        kind: BtnKind.ghost,
                        icon: const Icon(Icons.sync_rounded),
                        height: 48,
                        labelSize: 13.5,
                        busy: _syncing,
                        onTap: _syncing ? null : _sync,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Btn3(
                        label: 'Join with code',
                        kind: BtnKind.ghost,
                        icon: const Icon(Icons.key_rounded),
                        height: 48,
                        labelSize: 13.5,
                        busy: _joining,
                        onTap: ready && !_joining ? _joinWithCode : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                Text(
                  'Reopen this ledger any time from its Shared chip. Changes the '
                  'other phone makes appear under the alerts bell in the header.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Btn3(
                  label: 'Stop sharing',
                  kind: BtnKind.danger,
                  icon: const Icon(Icons.link_off_rounded),
                  expand: true,
                  height: 46,
                  busy: _stopping,
                  onTap: _stopping ? null : _confirmStop,
                ),
              ],
              if (_note != null && _note!.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _noteIsError
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 15,
                      color: _noteIsError ? Palette.loss : Palette.gain,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _note!,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 12,
                          height: 1.3,
                          color: _noteIsError
                              ? Palette.loss
                              : (dark ? Palette.ink : const Color(0xFF2F3747)),
                        ),
                      ),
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
}

/// The six-digit join prompt, shared by the share sheet, the ledger picker and
/// Settings. The controller lives in the dialog's own State so it is disposed
/// with the route, after the closing animation — not while the field is still
/// being painted.
Future<String?> showJoinCodeDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (_) => const _JoinCodeDialog(),
  );
}

class _JoinCodeDialog extends StatefulWidget {
  const _JoinCodeDialog();

  @override
  State<_JoinCodeDialog> createState() => _JoinCodeDialogState();
}

class _JoinCodeDialogState extends State<_JoinCodeDialog> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Join a ledger'),
      content: TextField(
        controller: _ctl,
        autofocus: true,
        keyboardType: TextInputType.number,
        maxLength: 6,
        style: const TextStyle(
          fontFamily: 'JetBrainsMono',
          fontFamilyFallback: kMonoFallback,
          fontSize: 20,
          letterSpacing: 6,
        ),
        decoration: const InputDecoration(hintText: '123456'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, _ctl.text.trim()),
          child: const Text('Join'),
        ),
      ],
    );
  }
}

/// The one sentence a join result deserves, whether it came from Settings or
/// the ledger picker.
String joinResultMessage(JoinResult r) {
  if (!r.ok) return r.error ?? 'Could not join.';
  final name = r.folderName ?? 'the ledger';
  if (r.existing) {
    return 'Opened $name — already joined, ${r.pulledEntries} entries pulled.';
  }
  return 'Joined $name — ${r.pulledEntries} entries pulled.';
}
