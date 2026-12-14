// The sheet that appears after a statement is written.
//
// It answers the three questions a person actually has: did it work, where is
// the file, and can I send it to someone right now. Nothing here is a toast —
// the location has to be readable and copyable, because it is the only way back
// to a file once the sheet is closed.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../state/ledger_store.dart';
import '../components/buttons.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';
import '../components/glyph_mark.dart';

/// Shows [statement]'s result. Returns true when the person shared it, so the
/// caller can refresh a "last export" row if it wants to.
Future<bool?> showExportSheet(BuildContext context, ExportedStatement statement) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (_) => _ExportSheet(statement: statement),
  );
}

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({required this.statement});

  final ExportedStatement statement;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  bool _sharing = false;
  String? _shareError;

  ExportedStatement get st => widget.statement;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final date = DateFormat('d MMM yyyy');
    final from = DateTime.fromMillisecondsSinceEpoch(st.fromMs);
    final to = DateTime.fromMillisecondsSinceEpoch(st.toMs);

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
                    Text(
                      st.isPdf ? 'Statement ready' : 'Spreadsheet ready',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${st.entryCount} ${st.entryCount == 1 ? 'entry' : 'entries'} · '
                      '${date.format(from)} – ${date.format(to)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Where it went. The full path is on its own line and wraps, so a
          // folder the person renamed is never cut off mid-word.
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
                      label: 'Copy the file location',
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
                  st.location,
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
            'Open your phone\'s Files app → Download → ${_folderName()} to find it later. '
            'The next export with the same name replaces this one.',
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

  String _folderName() {
    final parts = st.location.replaceAll(r'\', '/').split('/');
    return parts.length >= 2 ? parts[parts.length - 2] : 'ledgercalc';
  }

  Future<void> _copyLocation() async {
    final text = st.saved.uri ?? st.location;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) setState(() => _shareError = null);
  }

  Future<void> _share() async {
    setState(() {
      _sharing = true;
      _shareError = null;
    });
    try {
      final path = st.saved.path;
      // A content:// uri cannot be handed to share_plus as a file, so share the
      // real path when one exists; on Android the bytes were already written by
      // MediaStore and the path inside Download is readable in practice for a
      // share intent only through a provider. Fall back to the bytes we hold.
      final hasFile = await File(path).exists();
      final result = hasFile
          ? await SharePlus.instance.share(ShareParams(
              files: [XFile(path, mimeType: st.isPdf ? 'application/pdf' : 'text/csv')],
              subject: 'LedgerCalc — ${st.ledgerName}',
              text: '${st.ledgerName} · ${st.entryCount} entries',
            ))
          : await SharePlus.instance.share(ShareParams(
              files: [
                XFile.fromData(
                  st.saved.bytes!,
                  mimeType: st.isPdf ? 'application/pdf' : 'text/csv',
                  name: st.fileName,
                ),
              ],
              subject: 'LedgerCalc — ${st.ledgerName}',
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

/// A small centred card used by the ledger screen's overflow menu.
class ExportMenuSheet extends StatelessWidget {
  const ExportMenuSheet({
    super.key,
    required this.ledgerName,
    required this.locationLabel,
    required this.busy,
    required this.onPdf,
    required this.onCsv,
    required this.onChangeFolder,
  });

  final String ledgerName;
  final String locationLabel;
  final bool busy;
  final VoidCallback onPdf;
  final VoidCallback onCsv;
  final VoidCallback onChangeFolder;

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
        left: 20,
        right: 20,
        top: 18,
        bottom: MediaQuery.of(context).viewPadding.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlyphMark(seed: 'export', size: 20, color: Palette.cyan, stroke: 1.5),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Export $ledgerName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
          const SizedBox(height: 4),
          Text(
            'Every entry in this ledger, saved to $locationLabel.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          Btn3(
            label: 'PDF statement',
            icon: const Icon(Icons.picture_as_pdf_rounded),
            expand: true,
            height: 50,
            busy: busy,
            onTap: busy ? null : onPdf,
          ),
          const SizedBox(height: 10),
          Btn3(
            label: 'Spreadsheet (CSV)',
            kind: BtnKind.ghost,
            icon: const Icon(Icons.table_chart_rounded),
            expand: true,
            height: 50,
            onTap: busy ? null : onCsv,
          ),
          const SizedBox(height: 10),
          Btn3(
            label: 'Change save folder',
            kind: BtnKind.quiet,
            icon: const Icon(Icons.folder_open_rounded),
            expand: true,
            height: 46,
            onTap: onChangeFolder,
          ),
        ],
      ),
    );
  }
}
