// The two sheets backup needs: one after a file was written, one before a
// restore touches the ledger.
//
// The saved sheet is deliberately the export sheet's twin — same header, same
// "SAVED TO" plate, same Share now / Done pair — because a backup and a
// statement land in the same folder and a person should not have to learn a
// second confirmation screen.
//
// The restore sheet exists to make the difference between the two choices
// obvious before anything is written: Merge keeps what is here, Replace throws
// it away. Replace is painted as destructive and says what will go.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/backup.dart';
import '../../data/export/backup_io.dart';
import '../components/buttons.dart';
import '../components/glyph_mark.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';

/// What the person chose on the restore sheet.
enum RestoreMode { merge, replace }

/// Shows where a backup was written. Returns true when it was shared.
Future<bool?> showBackupSavedSheet(BuildContext context, SavedBackup backup) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (_) => _BackupSavedSheet(backup: backup),
  );
}

/// Confirms a restore of [doc]. Null means the person backed out.
Future<RestoreMode?> showRestoreSheet(
  BuildContext context, {
  required BackupDocument doc,
  required String fileName,
}) {
  return showModalBottomSheet<RestoreMode>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (_) => _RestoreSheet(doc: doc, fileName: fileName),
  );
}

String _plural(int n, String one, String many) => '$n ${n == 1 ? one : many}';

/// "3.4 KB" — a size a person can compare with the file manager's own column.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  return '${(kb / 1024).toStringAsFixed(1)} MB';
}

class _BackupSavedSheet extends StatefulWidget {
  const _BackupSavedSheet({required this.backup});

  final SavedBackup backup;

  @override
  State<_BackupSavedSheet> createState() => _BackupSavedSheetState();
}

class _BackupSavedSheetState extends State<_BackupSavedSheet> {
  bool _sharing = false;
  String? _shareError;

  SavedBackup get b => widget.backup;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: dark ? Palette.canvasLift : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: const Border(top: BorderSide(color: Palette.line)),
      ),
      padding: EdgeInsets.only(
        left: 22,
        right: 22,
        top: 20,
        bottom: MediaQuery.of(context).viewPadding.bottom + 22,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Palette.gain.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(Metrics.r12),
                ),
                child: const Icon(Icons.check_rounded, size: 22, color: Palette.gain),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Backup saved', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '${_plural(b.entryCount, 'entry', 'entries')} in '
                      '${_plural(b.groupCount, 'ledger', 'ledgers')} · ${formatBytes(b.bytes)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            decoration: BoxDecoration(
              color: Palette.cyan.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(Metrics.r16),
              border: Border.all(color: Palette.cyan.withValues(alpha: 0.28)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.folder_rounded, size: 14, color: Palette.cyan),
                    const SizedBox(width: 6),
                    Text(
                      'SAVED TO',
                      style: TextStyle(
                        fontFamily: 'Sora',
                        fontFamilyFallback: kMonoFallback,
                        fontSize: 9,
                        letterSpacing: 1.6,
                        fontWeight: FontWeight.w600,
                        color: Palette.cyan.withValues(alpha: 0.9),
                      ),
                    ),
                    const Spacer(),
                    Semantics(
                      button: true,
                      label: 'Copy the backup location',
                      child: GestureDetector(
                        onTap: _copyLocation,
                        behavior: HitTestBehavior.opaque,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          child: Icon(Icons.copy_rounded, size: 15, color: Palette.cyan),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SelectableText(
                  b.location,
                  style: TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontFamilyFallback: kMonoFallback,
                    fontSize: 12.5,
                    height: 1.35,
                    color: dark ? Palette.ink : const Color(0xFF10131C),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Keep this file somewhere safe — on a drive or in a chat with yourself. '
            'Restoring it later brings back every ledger, entry and budget.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_shareError != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline_rounded, size: 15, color: Palette.loss),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    _shareError!,
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      height: 1.4,
                      color: Palette.loss,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: Btn3(
                  label: 'Share now',
                  icon: const Icon(Icons.ios_share_rounded),
                  height: 48,
                  busy: _sharing,
                  onTap: _sharing ? null : _share,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Btn3(
                  label: 'Done',
                  kind: BtnKind.ghost,
                  height: 48,
                  onTap: () => Navigator.pop(context, false),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _copyLocation() async {
    await Clipboard.setData(ClipboardData(text: b.saved.uri ?? b.location));
    if (mounted) setState(() => _shareError = null);
  }

  Future<void> _share() async {
    setState(() {
      _sharing = true;
      _shareError = null;
    });
    try {
      final path = b.saved.path;
      final hasFile = await File(path).exists();
      final result = hasFile
          ? await SharePlus.instance.share(ShareParams(
              files: [XFile(path, mimeType: 'application/json')],
              subject: 'LedgerCalc backup',
              text: 'LedgerCalc backup · ${_plural(b.entryCount, 'entry', 'entries')}',
            ))
          : await SharePlus.instance.share(ShareParams(
              files: [
                XFile.fromData(
                  b.saved.bytes!,
                  mimeType: 'application/json',
                  name: b.fileName,
                ),
              ],
              subject: 'LedgerCalc backup',
            ));
      if (!mounted) return;
      if (result.status == ShareResultStatus.dismissed) {
        setState(() => _sharing = false);
        return;
      }
      Navigator.pop(context, true);
    } on MissingPluginException {
      if (mounted) {
        setState(() {
          _sharing = false;
          _shareError =
              'This phone could not open a share sheet. The file is already saved at the location above.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sharing = false;
          _shareError = 'Could not share it: $e. The file is still saved above.';
        });
      }
    }
  }
}

class _RestoreSheet extends StatelessWidget {
  const _RestoreSheet({required this.doc, required this.fileName});

  final BackupDocument doc;
  final String fileName;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final madeOn = doc.exportedAt == 0
        ? null
        : DateFormat('d MMM yyyy, h:mm a').format(
            DateTime.fromMillisecondsSinceEpoch(doc.exportedAt),
          );
    final groups = doc.groups.length;
    final entries = doc.entryCount;

    return Container(
      decoration: BoxDecoration(
        color: dark ? Palette.canvasLift : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: const Border(top: BorderSide(color: Palette.line)),
      ),
      padding: EdgeInsets.only(
        left: 22,
        right: 22,
        top: 18,
        bottom: MediaQuery.of(context).viewPadding.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlyphMark(seed: 'restore', size: 20, color: Palette.cyan, stroke: 1.5),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Restore backup',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconBtn(
                icon: Icons.close_rounded,
                tooltip: 'Close',
                onTap: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // The file's own name, because two backups from the same day are only
          // told apart by it.
          Text(
            fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontFamilyFallback: kMonoFallback,
              fontSize: 12,
              color: Palette.cyan,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Palette.violet.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(Metrics.r16),
              border: Border.all(color: Palette.violet.withValues(alpha: 0.24)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_plural(groups, 'ledger', 'ledgers')} · '
                  '${_plural(entries, 'entry', 'entries')}',
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (madeOn != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Made $madeOn',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          _choice(
            context,
            title: 'Merge',
            note: 'Adds what is missing and updates rows that match. '
                'Entries you made after this backup stay.',
            onTap: () => Navigator.pop(context, RestoreMode.merge),
          ),
          const SizedBox(height: 8),
          _choice(
            context,
            title: 'Replace everything',
            note: 'Deletes every ledger and entry on this phone first, '
                'then writes this backup. This cannot be undone.',
            danger: true,
            onTap: () => Navigator.pop(context, RestoreMode.replace),
          ),
          const SizedBox(height: 12),
          Btn3(
            label: 'Cancel',
            kind: BtnKind.quiet,
            expand: true,
            height: 44,
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _choice(
    BuildContext context, {
    required String title,
    required String note,
    required VoidCallback onTap,
    bool danger = false,
  }) {
    final accent = danger ? Palette.loss : Palette.cyan;
    return Semantics(
      button: true,
      label: '$title. $note',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(Metrics.r16),
            border: Border.all(color: accent.withValues(alpha: 0.30)),
          ),
          child: Row(
            children: [
              Icon(
                danger ? Icons.warning_amber_rounded : Icons.merge_rounded,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: danger ? Palette.loss : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(note, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}
