import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../data/backup.dart';
import '../../data/export/backup_io.dart';
import '../../data/export/export_storage.dart';
import '../../domain/category.dart';
import '../../state/ledger_store.dart';
import '../components/buttons.dart';
import '../components/glass.dart';
import '../components/glyph_mark.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';
import 'backup_sheet.dart';
import 'export_sheet.dart';

/// Settings: money format, theme, sharing, data in/out. Every row does something.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.store, required this.onThemeChanged});

  final LedgerStore store;
  final ValueChanged<String> onThemeChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _theme = 'dark';
  bool _busy = false;
  late final TextEditingController _name;
  String _savedName = '';
  String? _shareCode;

  /// True only when a non-empty name is stored, so the button never says
  /// "Saved" over an empty field.
  bool get _nameSaved =>
      _savedName.isNotEmpty && _name.text.trim() == _savedName;

  LedgerStore get s => widget.store;

  static const _currencies = [
    ('₹', 'Indian rupee'),
    ('\$', 'US dollar'),
    ('€', 'Euro'),
    ('£', 'Pound sterling'),
    ('¥', 'Yen'),
    ('AED', 'UAE dirham'),
  ];

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    // The name is what other members see, so it is loaded, not assumed.
    s.displayName.then((v) {
      if (!mounted) return;
      setState(() {
        _savedName = v;
        _name.text = v;
      });
    });
    // The switch painted Dark even when Light was stored.
    s.themeMode.then((v) {
      if (!mounted) return;
      setState(() => _theme = v);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _head(context)),
            SliverToBoxAdapter(child: _appearance(context)),
            SliverToBoxAdapter(child: _money(context)),
            SliverToBoxAdapter(child: _sharing(context)),
            SliverToBoxAdapter(child: _data(context)),
            SliverToBoxAdapter(child: _about(context)),
            const SliverToBoxAdapter(child: SizedBox(height: 110)),
          ],
        );
      },
    );
  }

  Widget _head(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 14, Metrics.pad, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // The same round gear as the dock tab, so the screen and the tab
              // that opened it carry the same mark.
              const Icon(Icons.settings_rounded, size: 18, color: Palette.inkDim),
              const SizedBox(width: 9),
              Text(
                'SETTINGS',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontFamily: 'Sora',
                      fontFamilyFallback: kMonoFallback,
                      letterSpacing: 2.6,
                      fontWeight: FontWeight.w600,
                      color: Palette.inkDim,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text('Set it up once', style: Theme.of(context).textTheme.displaySmall),
        ],
      ),
    );
  }

  Widget _appearance(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 18, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHead('Appearance'),
          Glass(
            padding: const EdgeInsets.all(6),
            radius: Metrics.r20,
            child: Row(
              children: [
                for (final (mode, label, icon) in [
                  ('dark', 'Dark', Icons.dark_mode_rounded),
                  ('light', 'Light', Icons.light_mode_rounded),
                  ('system', 'Auto', Icons.brightness_auto_rounded),
                ])
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _theme = mode);
                        widget.onThemeChanged(mode);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        height: 62,
                        decoration: BoxDecoration(
                          color: _theme == mode
                              ? Palette.violet.withValues(alpha: 0.18)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(Metrics.r16),
                          border: Border.all(
                            color: _theme == mode
                                ? Palette.violet.withValues(alpha: 0.5)
                                : Colors.transparent,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              icon,
                              size: 19,
                              color: _theme == mode ? Palette.violet : Palette.inkDim,
                            ),
                            const SizedBox(height: 5),
                            Text(
                              label,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 11.5,
                                fontWeight: _theme == mode ? FontWeight.w600 : FontWeight.w500,
                                color: _theme == mode ? Palette.ink : Palette.inkDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _money(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 24, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHead('Currency', subtitle: 'Used everywhere a figure appears'),
          Glass(
            padding: const EdgeInsets.all(14),
            radius: Metrics.r20,
            child: Column(
              children: [
                for (var i = 0; i < _currencies.length; i++) ...[
                  if (i > 0) const SizedBox(height: 4),
                  GestureDetector(
                    onTap: () => s.setCurrency(_currencies[i].$1),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 42,
                            child: Text(
                              _currencies[i].$1,
                              style: TextStyle(
                                fontFamily: 'JetBrainsMono',
                                fontFamilyFallback: kMonoFallback,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: s.currencySymbol == _currencies[i].$1
                                    ? Palette.cyan
                                    : (Theme.of(context).brightness == Brightness.dark
                                        ? Palette.ink
                                        : const Color(0xFF0B0D14)),
                              ),
                            ),
                          ),
                          Text(
                            _currencies[i].$2,
                            style: const TextStyle(fontFamily: 'Inter', fontSize: 13),
                          ),
                          const Spacer(),
                          if (s.currencySymbol == _currencies[i].$1)
                            const Icon(Icons.check_rounded, size: 17, color: Palette.cyan),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sharing(BuildContext context) {
    final group = s.snapshot.activeGroup;
    final ready = s.syncReady;
    // A ledger shared a week ago must still show its code. Reading it only from
    // the last tap meant the row fell back to "Share this ledger" on every
    // visit, and the person pressed Share again to get the same code back.
    _loadStoredShareCode(group?.id);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 24, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHead(
            'Sharing',
            subtitle: 'One code lets another phone open this ledger',
          ),
          Glass(
            padding: const EdgeInsets.all(14),
            radius: Metrics.r20,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const MicroLabel('Your name'),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _name,
                        style: const TextStyle(fontFamily: 'Inter', fontSize: 14),
                        decoration: const InputDecoration(
                          hintText: 'How other members see you',
                        ),
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _saveName(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Btn3(
                      label: _nameSaved ? 'Saved' : 'Save',
                      height: 44,
                      kind: _nameSaved ? BtnKind.ghost : BtnKind.primary,
                      onTap: _saveName,
                    ),
                  ],
                ),
                const Divider(height: 24),
                if (group == null)
                  Text(
                    'Open a ledger first, then share it from here.',
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else ...[
                  Row(
                    children: [
                      CategoryPlate(id: group.id, colorHex: group.colorHex, size: 30),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          group.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_shareCode != null)
                    _codeBox(context, _shareCode!)
                  else
                    Text(
                      'Share it to get a six-digit code. Anyone who types the code gets this ledger '
                      'on their phone, and entries flow both ways.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Btn3(
                          label: _shareCode == null ? 'Share this ledger' : 'Refresh code',
                          kind: BtnKind.ghost,
                          icon: const Icon(Icons.ios_share_rounded),
                          height: 46,
                          busy: _busy,
                          onTap: ready && !_busy ? _share : null,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Btn3(
                          label: 'Join with code',
                          icon: const Icon(Icons.key_rounded),
                          height: 46,
                          onTap: ready ? _join : null,
                        ),
                      ),
                    ],
                  ),
                  // Sharing is a two-way door: without this, a member who
                  // joined never sees the other phone's later entries, and the
                  // owner never sees theirs.
                  if (_shareCode != null) ...[
                    const SizedBox(height: 10),
                    Btn3(
                      label: 'Pull new entries now',
                      kind: BtnKind.quiet,
                      icon: const Icon(Icons.sync_rounded),
                      height: 44,
                      expand: true,
                      busy: _syncing,
                      onTap: _syncing ? null : _sync,
                    ),
                  ],
                  if (!ready)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        'Sharing needs a connection to set up.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _codeBox(BuildContext context, String code) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Palette.cyan.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(Metrics.r16),
        border: Border.all(color: Palette.cyan.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MicroLabel('Share code'),
              const SizedBox(height: 4),
              Text(
                code,
                style: TextStyle(
                  fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 4,
                  color: Palette.cyan,
                ),
              ),
            ],
          ),
          const Spacer(),
          IconBtn(
            icon: Icons.copy_rounded,
            tooltip: 'Copy code',
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (mounted) _toast('Code $code copied.');
            },
          ),
        ],
      ),
    );
  }

  Future<void> _saveName() async {
    final v = _name.text.trim();
    await s.setDisplayName(v);
    if (!mounted) return;
    setState(() {
      _savedName = v;
      _shareCode = null; // A rename changes who a new share is recorded as.
    });
    _toast(v.isEmpty ? 'Name cleared.' : 'Saved as $v.');
  }

  /// Reads the stored share code for the open ledger once per ledger, so the
  /// row shows the code that already exists instead of offering to create one.
  String? _codeForGroupId;
  bool _codeLoading = false;

  void _loadStoredShareCode(String? groupId) {
    if (groupId == null || groupId == _codeForGroupId || _codeLoading) return;
    _codeLoading = true;
    _codeForGroupId = groupId;
    s.shareCodeFor(groupId).then((code) {
      if (!mounted) return;
      setState(() {
        _shareCode = code;
        _codeLoading = false;
      });
    }, onError: (Object _) {
      if (!mounted) return;
      setState(() => _codeLoading = false);
    });
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final r = await s.shareActiveGroup();
      if (!mounted) return;
      if (r.ok) {
        setState(() => _shareCode = r.code);
        _toast('Shared. Give the code to whoever should join.');
      } else {
        _toast(r.error ?? 'Could not share.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _syncing = false;

  Future<void> _sync() async {
    setState(() => _syncing = true);
    try {
      final n = await s.syncNow();
      if (!mounted) return;
      final err = s.lastSyncError;
      if (err != null && err.isNotEmpty) {
        // A pull that failed is not "up to date" — say what went wrong.
        _toast("Couldn't reach the server: $err");
      } else {
        _toast(n == 0
            ? 'Already up to date.'
            : '$n ${n == 1 ? 'entry' : 'entries'} pulled from your shared ledgers.');
      }
    } catch (e) {
      if (mounted) _toast('Could not reach the server: $e');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _join() async {
    final ctl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Join a ledger'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          style: TextStyle(
            fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
            fontSize: 20,
            letterSpacing: 6,
          ),
          decoration: const InputDecoration(hintText: '123456'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('Join'),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (code == null || code.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await s.joinByCode(code);
      if (!mounted) return;
      if (r.ok) {
        // The joined ledger becomes the open one, so the entries that just
        // arrived are on screen instead of in a ledger the person has to find.
        await s.selectGroup(s.activeGroupId);
      }
      _toast(r.ok
          ? (r.existing
              ? 'Opened ${r.folderName ?? 'the ledger'} — already joined, ${r.pulledEntries} entries pulled.'
              : 'Joined ${r.folderName ?? 'the ledger'} — ${r.pulledEntries} entries pulled.')
          : (r.error ?? 'Could not join.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _data(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 24, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHead(
            'Your data',
            subtitle: 'Kept on this device; export or print any time',
          ),
          Glass(
            padding: const EdgeInsets.all(14),
            radius: Metrics.r20,
            child: Column(
              children: [
                // Where exports land, and the one control that changes it. A
                // person who cannot find their PDF needs this to be a place
                // name, not a filesystem path.
                _actionRow(
                  icon: Icons.folder_rounded,
                  title: 'Save location',
                  note: s.exportLocationLabel,
                  trailing: 'CHANGE',
                  onTap: _busy ? null : _changeFolder,
                ),
                const Divider(height: 22),
                _actionRow(
                  icon: Icons.table_chart_rounded,
                  title: 'Export CSV',
                  note: 'Every entry in the current view, RFC 4180 quoted',
                  onTap: _busy ? null : () => _export(csv: true),
                ),
                const Divider(height: 22),
                _actionRow(
                  icon: Icons.picture_as_pdf_rounded,
                  title: 'Export PDF statement',
                  note: 'A printable A4 summary with the entry table',
                  onTap: _busy ? null : () => _export(csv: false),
                ),
                const Divider(height: 22),
                _actionRow(
                  icon: Icons.backup_rounded,
                  title: 'Back up now',
                  note: 'One file with every ledger, entry and budget, saved to ${s.exportLocationLabel}',
                  onTap: _busy ? null : _backup,
                ),
                const Divider(height: 22),
                _actionRow(
                  icon: Icons.restore_rounded,
                  title: 'Restore a backup',
                  note: 'Bring back a backup file — on a new phone, or after a mistake',
                  onTap: _busy ? null : _restore,
                ),
                const Divider(height: 22),
                _actionRow(
                  icon: Icons.history_rounded,
                  title: 'Import from old version',
                  note: 'Reads the previous app\'s database once, skipping junk history rows',
                  onTap: _busy ? null : _import,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _changeFolder() async {
    final ctl = TextEditingController(text: s.exportFolder);
    String? error;
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          title: const Text('Save location'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Statements are saved inside Download on this phone, in this folder.',
                style: TextStyle(fontFamily: 'Inter', fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                autofocus: true,
                style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 14),
                decoration: InputDecoration(
                  prefixText: 'Download/',
                  errorText: error,
                ),
                onChanged: (_) => setInner(() => error = null),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                final v = ctl.text.trim();
                final bad = ExportStorage.validateFolder(v);
                if (bad != null) {
                  setInner(() => error = bad);
                } else {
                  Navigator.pop(ctx, v);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    ctl.dispose();
    if (chosen == null || !mounted) return;
    await s.setExportFolder(chosen);
    if (mounted) _toast('Statements now save to Download/$chosen.');
  }

  Widget _actionRow({
    required IconData icon,
    required String title,
    required String note,
    String? trailing,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            // A round plate, not a rounded square: the person asked for the
            // settings icons to be round, and the dock's gear is round already,
            // so the rows now match the tab that opens them.
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: Palette.violet.withValues(alpha: 0.12),
                shape: BoxShape.circle,
                border: Border.all(color: Palette.violet.withValues(alpha: 0.18)),
              ),
              child: Icon(icon, size: 17, color: Palette.violet),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(note, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            if (trailing != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  trailing,
                  style: const TextStyle(
                    fontFamily: 'Sora',
                    fontFamilyFallback: kMonoFallback,
                    fontSize: 9.5,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Palette.cyan,
                  ),
                ),
              ),
            if (_busy)
              const SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(strokeWidth: 1.6),
              )
            else
              const Icon(Icons.chevron_right_rounded, size: 18, color: Palette.inkFaint),
          ],
        ),
      ),
    );
  }

  Widget _about(BuildContext context) {
    final cats = Categories.all.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 24, Metrics.pad, 0),
      child: Glass(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
        radius: Metrics.r20,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // The mark sits on a round plate so the app's own mark reads as
                // part of the same round language as the rows above it.
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Palette.cyan.withValues(alpha: 0.10),
                    shape: BoxShape.circle,
                    border: Border.all(color: Palette.cyan.withValues(alpha: 0.26)),
                  ),
                  child: Image.asset(
                    'assets/logo_mark.png',
                    width: 26,
                    height: 26,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'LedgerCalc',
                      style: TextStyle(
                        fontFamily: 'Sora',
                        fontFamilyFallback: kMonoFallback,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text('Version 7.5.5 · build 50 · $cats categories',
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Money is stored as whole cents, so a balance is exact. Every entry is either income or expense — '
              'the balance is income minus expense, never a sum of signed numbers.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _export({required bool csv}) async {
    setState(() => _busy = true);
    try {
      final statement =
          csv ? await s.exportCsvStatement() : await s.exportPdfStatement();
      if (!mounted) return;
      await showExportSheet(context, statement);
    } on ExportException catch (e) {
      if (mounted) _toast(e.message);
    } catch (e) {
      if (mounted) _toast('Could not write the file: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      await s.importLegacy();
      if (!mounted) return;
      _toast('Old entries imported. Nothing was deleted.');
    } catch (e) {
      if (mounted) _toast('Nothing to import: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Writes one JSON file with everything, then says where it went.
  ///
  /// The save is one call: the repository builds the document inside a
  /// transaction, so a backup taken mid-edit is consistent rather than a mix of
  /// before and after.
  Future<void> _backup() async {
    setState(() => _busy = true);
    try {
      final saved = await s.createBackup();
      if (!mounted) return;
      await showBackupSavedSheet(context, saved);
    } on BackupException catch (e) {
      if (mounted) _toast(e.message);
    } on ExportException catch (e) {
      if (mounted) _toast(e.message);
    } catch (e) {
      if (mounted) _toast('Could not write the backup: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Picks a backup, shows what is in it, and only writes after the person
  /// chooses Merge or Replace. A bad file is a sentence, never a half-restore:
  /// the file is parsed before the confirm sheet is drawn, and the repository's
  /// own write is one transaction.
  Future<void> _restore() async {
    setState(() => _busy = true);
    PickedBackup? picked;
    try {
      // Android has no way to list Download, so the system picker is the way in.
      // Desktop and tests have a folder, so the backups already there are
      // offered instead of a sentence saying the feature is missing.
      picked = BackupIo.canPick ? await BackupIo.pick() : await _chooseFromFolder();
    } on BackupException catch (e) {
      if (mounted) _toast(e.message);
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (picked == null || !mounted) return;

    final BackupDocument doc;
    try {
      doc = s.inspectBackup(picked.text);
    } on BackupException catch (e) {
      _toast(e.message);
      return;
    }

    final mode = await showRestoreSheet(context, doc: doc, fileName: picked.name);
    if (mode == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final outcome = await s.restoreBackup(
        picked.text,
        replace: mode == RestoreMode.replace,
      );
      if (!mounted) return;
      // A restored file carries the person's own choices, so they take effect
      // now rather than after a restart.
      final theme = await s.themeMode;
      final name = await s.displayName;
      if (!mounted) return;
      setState(() {
        _theme = theme;
        _savedName = name;
        _name.text = name;
        _shareCode = null; // ids changed under the sharing row
      });
      widget.onThemeChanged(theme);
      _toast(outcome.sentence);
    } on BackupException catch (e) {
      if (mounted) _toast(e.message);
    } catch (e) {
      if (mounted) _toast('Could not restore that file: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Desktop only: the backups already in the save folder, newest first.
  Future<PickedBackup?> _chooseFromFolder() async {
    final files = await BackupIo.listIn(s.exportFolder);
    if (!mounted) return null;
    if (files.isEmpty) {
      _toast('No backups in ${s.exportLocationLabel} yet. Back up first.');
      return null;
    }
    return showModalBottomSheet<PickedBackup>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (ctx) {
        final dark = Theme.of(ctx).brightness == Brightness.dark;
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
            bottom: MediaQuery.of(ctx).viewPadding.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Choose a backup', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Newest first, from ${s.exportLocationLabel}.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              // Bounded so a folder with fifty backups does not fill the screen.
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: files.length,
                  separatorBuilder: (_, _) => const Divider(height: 18),
                  itemBuilder: (_, i) {
                    final f = files[i];
                    final at = f.exportedAt;
                    return InkWell(
                      onTap: () => Navigator.pop(ctx, f),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            const Icon(Icons.description_rounded,
                                size: 17, color: Palette.cyan),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    f.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'JetBrainsMono',
                                      fontFamilyFallback: kMonoFallback,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  if (at != null)
                                    Text(
                                      'Made ${at.day}/${at.month}/${at.year}',
                                      style: Theme.of(ctx).textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded,
                                size: 18, color: Palette.inkFaint),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              Btn3(
                label: 'Cancel',
                kind: BtnKind.quiet,
                expand: true,
                height: 44,
                onTap: () => Navigator.pop(ctx),
              ),
            ],
          ),
        );
      },
    );
  }

  void _toast(String m) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(m)));
  }
}
