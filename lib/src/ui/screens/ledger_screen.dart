import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../data/export/export_storage.dart';
import '../../data/models.dart';
import '../../domain/category.dart';
import '../../domain/money.dart';
import '../../state/ledger_store.dart';
import '../back_controller.dart';
import '../components/buttons.dart';
import '../components/figures.dart';
import '../components/glass.dart';
import '../components/glyph_mark.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';
import 'entry_sheet.dart';
import 'export_sheet.dart';
import 'messages_sheet.dart';
import 'notices_sheet.dart';
import 'share_sheet.dart';

/// Home: where the money is, this month, and what moved it.
class LedgerScreen extends StatefulWidget {
  const LedgerScreen({
    super.key,
    required this.store,
    required this.onOpenCalc,
    this.backController,
  });

  final LedgerStore store;
  final VoidCallback onOpenCalc;

  /// When the shell owns the Android back button it passes this in, so a
  /// selection or a search is closed before the app goes anywhere.
  final BackController? backController;

  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  final _searchCtl = TextEditingController();
  final _scrollCtl = ScrollController();
  bool _searching = false;

  /// Multi-select. Deleting is a deliberate act now: the row menu and a
  /// confirmation, never a stray sideways swipe on a scrolling list.
  bool _selecting = false;
  final Set<String> _selected = <String>{};

  LedgerStore get s => widget.store;

  @override
  void initState() {
    super.initState();
    widget.backController?.onScreen = _handleBack;
  }

  @override
  void dispose() {
    if (widget.backController?.onScreen == _handleBack) {
      widget.backController?.clear();
    }
    _searchCtl.dispose();
    _scrollCtl.dispose();
    super.dispose();
  }

  /// One back press closes the closest thing: the selection first, then the
  /// search box. False means the screen had nothing open and the shell may keep
  /// unwinding.
  bool _handleBack() {
    if (_selecting) {
      setState(() {
        _selecting = false;
        _selected.clear();
      });
      return true;
    }
    if (_searching) {
      setState(() {
        _searching = false;
        _searchCtl.clear();
        s.setFilter(s.filter.copyWith(query: ''));
      });
      return true;
    }
    return false;
  }

  Future<void> _openEntrySheet({LedgerEntry? existing}) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => EntrySheet(store: s, existing: existing),
    );
    if (result == true) await s.refresh();
  }

  // ------------------------------------------------------------- selection

  void _startSelecting([String? seedId]) {
    setState(() {
      _selecting = true;
      _selected.clear();
      if (seedId != null) _selected.add(seedId);
    });
  }

  void _stopSelecting() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
      // Unticking the last row leaves select mode, so the bar never sits there
      // saying "0 selected".
      if (_selected.isEmpty) _selecting = false;
    });
  }

  void _selectAll() {
    setState(() {
      final ids = s.snapshot.entries.map((e) => e.id).toSet();
      if (_selected.length == ids.length) {
        _selected.clear();
        _selecting = false;
      } else {
        _selected
          ..clear()
          ..addAll(ids);
      }
    });
  }

  /// Asks, then deletes. A multi-row delete is one action with one undo, and
  /// the confirmation names the count so nobody deletes eleven rows thinking
  /// they picked one.
  Future<void> _deleteSelected() async {
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    final count = ids.length;
    final ok = await _confirmDelete(count);
    if (ok != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    // One call, one tombstone per row, one undo for the batch: eleven separate
    // deletes meant eleven snackbars fighting over the same slot and an undo
    // that only ever brought the last row back.
    final handle = await s.deleteEntries(ids);
    _stopSelecting();
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        content: Text('Deleted $count ${count == 1 ? 'entry' : 'entries'}'),
        action: SnackBarAction(
          label: 'UNDO',
          textColor: Palette.cyan,
          onPressed: () => handle.undo(),
        ),
      ),
    );
  }

  Future<bool?> _confirmDelete(int count) {
    final one = count == 1;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? Palette.canvasLift
            : Colors.white,
        title: Text(one ? 'Delete this entry?' : 'Delete $count entries?'),
        content: Text(
          one
              ? 'It leaves the ledger and the balance. You can undo straight after.'
              : 'All $count leave the ledger and the balance. You can undo straight after.',
          style: const TextStyle(fontFamily: 'Inter', fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Palette.loss, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  String _entryTitle(LedgerEntry e) => e.note.isNotEmpty
      ? e.note
      : (Categories.byId(e.categoryId ?? Categories.fallback.id)?.name ??
            'Entry');

  // ------------------------------------------------------------------ export

  /// Every ledger exports its own statement from its own screen, which is where
  /// a person looks when they want "this ledger as a PDF".
  Future<void> _openExport() async {
    final name = s.snapshot.activeGroup?.name ?? 'this ledger';
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (_) => ExportMenuSheet(
        ledgerName: name,
        locationLabel: s.exportLocationLabel,
        busy: _exporting,
        onPdf: () => Navigator.pop(context, 'pdf'),
        onCsv: () => Navigator.pop(context, 'csv'),
        onChangeFolder: () => Navigator.pop(context, 'folder'),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'pdf':
        await _export(pdf: true);
      case 'csv':
        await _export(pdf: false);
      case 'folder':
        await _editExportFolder();
    }
  }

  bool _exporting = false;

  Future<void> _export({required bool pdf}) async {
    setState(() => _exporting = true);
    try {
      final statement =
          pdf ? await s.exportPdfStatement() : await s.exportCsvStatement();
      if (!mounted) return;
      await showExportSheet(context, statement);
    } on ExportException catch (e) {
      if (mounted) _toast(e.message);
    } catch (e) {
      if (mounted) _toast('Could not write the file: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _editExportFolder() async {
    final ctl = TextEditingController(text: s.exportFolder);
    String? error;
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          title: const Text('Save folder'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Statements go into Download, inside this folder.',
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

  void _toast(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final snap = s.snapshot;
        // With extendBody the Scaffold reports the whole bottomNavigationBar
        // (dock + its margin + the system safe area) as the body's bottom
        // padding, so 14 more lifts the pill 14 above the dock on every phone.
        final addBottom = MediaQuery.paddingOf(context).bottom + 14;
        return Stack(
          children: [
            _list(snap),
            if (_selecting)
              _selectionBar(snap)
            else
              Positioned(
                left: 0,
                right: 0,
                bottom: addBottom,
                child: Center(
                  child: _AddEntryButton(onTap: () => _openEntrySheet()),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _list(LedgerSnapshot snap) {
    return CustomScrollView(
      controller: _scrollCtl,
      slivers: [
        SliverToBoxAdapter(child: _header(snap)),
        SliverToBoxAdapter(child: _hero(snap)),
        SliverToBoxAdapter(child: _monthStrip()),
        // The entries are the point of the screen, so they sit directly
        // under the balance. Budgets and scheduled used to come first and
        // pushed the whole activity list below the fold.
        SliverToBoxAdapter(child: _entryTools()),
        if (snap.entries.isEmpty)
          SliverToBoxAdapter(child: _empty(snap))
        else
          SliverList.builder(
            itemCount: snap.entries.length,
            itemBuilder: (context, i) {
              final e = snap.entries[i];
              final showDay =
                  i == 0 ||
                  !_sameDay(snap.entries[i - 1].occurredAt, e.occurredAt);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showDay) _dayDivider(e.occurredAt),
                  _entryRow(e),
                ],
              );
            },
          ),
        // No budget card in the all-months view: a monthly limit against a
        // multi-month total draws a meaningless ring (500%+), and the store
        // deliberately returns no budgets there.
        if (!s.allMonths && snap.budgets.isNotEmpty)
          SliverToBoxAdapter(child: _budgets(snap)),
        if (snap.upcomingRecurring.isNotEmpty)
          SliverToBoxAdapter(child: _upcoming(snap.upcomingRecurring)),
        SliverToBoxAdapter(child: _footer()),
      ],
    );
  }

  /// The bar that sits over the list while rows are ticked.
  ///
  /// It lives above the list rather than inside it so it cannot scroll away:
  /// the count and the delete button have to stay reachable while the person
  /// scrolls to find the next row. Bottom padding keeps it clear of the dock.
  Widget _selectionBar(LedgerSnapshot snap) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final count = _selected.length;
    final total = snap.entries.length;
    return Positioned(
      left: 12,
      right: 12,
      bottom: 92,
      child: Container(
        decoration: BoxDecoration(
          color: dark ? Palette.canvasLift : Colors.white,
          borderRadius: BorderRadius.circular(Metrics.r20),
          border: Border.all(color: Palette.violet.withValues(alpha: 0.35)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.45 : 0.14),
              blurRadius: 26,
              spreadRadius: -8,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            IconBtn(
              icon: Icons.close_rounded,
              tooltip: 'Cancel selection',
              size: 34,
              onTap: _stopSelecting,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    count == 0
                        ? 'Select entries'
                        : '$count of $total selected',
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  GestureDetector(
                    onTap: _selectAll,
                    behavior: HitTestBehavior.opaque,
                    child: Text(
                      count == total && total > 0 ? 'Clear all' : 'Select all',
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Palette.cyan,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Btn3(
              label: 'Delete',
              kind: BtnKind.danger,
              icon: const Icon(Icons.delete_outline_rounded),
              height: 42,
              onTap: count == 0 ? null : _deleteSelected,
            ),
          ],
        ),
      ),
    );
  }

  bool _sameDay(int a, int b) {
    final da = DateTime.fromMillisecondsSinceEpoch(a);
    final db = DateTime.fromMillisecondsSinceEpoch(b);
    return da.year == db.year && da.month == db.month && da.day == db.day;
  }

  Widget _header(LedgerSnapshot snap) {
    final t = Theme.of(context).textTheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 14, Metrics.pad, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Image.asset(
                'assets/logo_mark.png',
                width: 24,
                height: 24,
                filterQuality: FilterQuality.medium,
              ),
              const SizedBox(width: 8),
              Text(
                'LEDGERCALC',
                style: t.labelSmall?.copyWith(
                  fontFamily: 'Sora',
                  fontFamilyFallback: kMonoFallback,
                  letterSpacing: 3.2,
                  fontWeight: FontWeight.w600,
                  color: dark ? Palette.inkDim : const Color(0xFF5A6377),
                ),
              ),
              const Spacer(),
              // The alert symbol stays for as long as an alert exists. Reading
              // the list used to clear it, which made a real change on the
              // other phone vanish from the header on the next look. It now
              // goes away only when the person deletes the alerts.
              if (s.noticeCount > 0)
                _NoticeBadge(
                  count: s.noticeCount,
                  onTap: () => showNoticesSheet(context, s),
                ),
              if (s.noticeCount > 0) const SizedBox(width: 6),
              IconBtn(
                icon: Icons.ios_share_rounded,
                tooltip: 'Export this ledger',
                onTap: () => _openExport(),
              ),
              const SizedBox(width: 6),
              IconBtn(
                icon: Icons.search_rounded,
                tooltip: 'Search entries',
                active: _searching,
                onTap: () => setState(() {
                  _searching = !_searching;
                  if (!_searching) {
                    _searchCtl.clear();
                    s.setFilter(s.filter.copyWith(query: ''));
                  }
                }),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: GestureDetector(
                        onTap: () => _showGroupPicker(snap),
                        behavior: HitTestBehavior.opaque,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                snap.activeGroup?.name ?? 'All ledgers',
                                style: t.displaySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: dark
                                    ? Colors.white.withValues(alpha: 0.07)
                                    : const Color(0xFFEDF0F6),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.unfold_more_rounded,
                                size: 14,
                                color: dark ? Palette.inkDim : const Color(0xFF5A6377),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (snap.activeGroup != null) ...[
                      const SizedBox(width: 6),
                      // One glance tells whose ledger this is: a lock for
                      // Private, a people pill for Shared. Tapping it opens the
                      // share sheet for this ledger, not Settings.
                      LedgerShareChip(
                        store: s,
                        group: snap.activeGroup!,
                        onTap: () => showShareLedgerSheet(
                          context,
                          store: s,
                          groupId: snap.activeGroup!.id,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconBtn(
                icon: Icons.sms_outlined,
                tooltip: 'Add from messages',
                onTap: _openMessages,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Opens the SMS review sheet, then says once what it added.
  ///
  /// The count comes back from the sheet rather than being read off the store,
  /// so a person who ticks ten rows and confirms sees "10" even though the
  /// ledger's snapshot has since been refiltered to the open month.
  Future<void> _openMessages() async {
    final added = await showMessagesSheet(context, s);
    if (!mounted || added == 0) return;
    _toast('Added $added ${added == 1 ? 'entry' : 'entries'} from messages.');
  }

  Future<void> _showGroupPicker(LedgerSnapshot snap) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => _GroupSheet(store: s, snap: snap),
    );
  }

  // ---------------------------------------------------------------- hero

  Widget _hero(LedgerSnapshot snap) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final t = Theme.of(context).textTheme;
    final income = snap.incomeCents;
    final expense = snap.expenseCents;
    final balance = snap.balanceCents;
    final sym = s.currencySymbol;

    final prev = s.allMonths ? const <MapEntry<int, ({int income, int expense})>>[] : snap.monthly.entries.where((m) => m.key < s.monthKey).toList();
    int? deltaPct;
    if (prev.isNotEmpty) {
      final last = prev.last.value;
      final lastNet = last.income - last.expense;
      // A percentage off a tiny base is noise: ₹20 to ₹2,000 reads as
      // "+9,900%", which tells the person nothing. Only compare when last
      // month actually had money moving.
      final meaningful = lastNet.abs() >= 100000; // ₹1,000
      if (meaningful) {
        deltaPct = (((balance - lastNet) / lastNet.abs()) * 100).round();
        // Beyond ±999% the number stops being readable in a chip.
        if (deltaPct.abs() > 999) deltaPct = null;
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 16, Metrics.pad, 0),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Metrics.r28),
          border: Border.all(
            color: dark ? Palette.line : const Color(0xFFE4E8F1),
          ),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? [const Color(0xFF141627), const Color(0xFF0A0C14)]
                : [Colors.white, const Color(0xFFF2F4FA)],
          ),
          boxShadow: [
            BoxShadow(
              color: Palette.violet.withValues(alpha: dark ? 0.16 : 0.10),
              blurRadius: 40,
              spreadRadius: -18,
              offset: const Offset(0, 20),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Metrics.r28),
          child: Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: Palette.heroGlow(opacity: dark ? 1 : 0.55),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        MicroLabel(
                          s.allMonths
                              ? 'Every month'
                              : DateFormat('MMMM yyyy')
                                  .format(_monthDate(s.monthKey)),
                        ),
                        const SizedBox(width: 8),
                        if (deltaPct != null) _DeltaChip(pct: deltaPct),
                        const Spacer(),
                        _TinySpark(values: _sparkValues(snap)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: AnimatedMoney(
                        cents: balance,
                        format: (c) =>
                            formatMoney(c, symbol: sym, showSign: true),
                        style: TextStyle(
                          fontFamily: 'Sora',
                          fontFamilyFallback: kMonoFallback,
                          fontSize: 40,
                          height: 1.02,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -1.6,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: dark ? Palette.ink : const Color(0xFF0B0D14),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.allMonths
                          ? (balance >= 0
                              ? 'net saved across every month'
                              : 'over budget across every month')
                          : (balance >= 0
                              ? 'net saved this month'
                              : 'over budget this month'),
                      style: t.bodySmall,
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: _HeroMetric(
                            label: 'In',
                            cents: income,
                            symbol: sym,
                            color: Palette.gain,
                            icon: Icons.south_west_rounded,
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 34,
                          color: dark ? Palette.line : const Color(0xFFE4E8F1),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _HeroMetric(
                            label: 'Out',
                            cents: expense,
                            symbol: sym,
                            color: Palette.loss,
                            icon: Icons.north_east_rounded,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _SplitBar(income: income, expense: expense),
                    const SizedBox(height: 7),
                    Text(
                      '${formatMoney(expense, symbol: sym)} spent for every ${formatMoney(income, symbol: sym)} received',
                      style: TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontFamilyFallback: kMonoFallback,
                        fontSize: 10,
                        letterSpacing: 0.1,
                        color: dark
                            ? Palette.inkFaint
                            : const Color(0xFF8A93A6),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<double> _sparkValues(LedgerSnapshot snap) {
    final keys = snap.monthly.keys.toList()..sort();
    return [
      for (final k in keys)
        (snap.monthly[k]!.income - snap.monthly[k]!.expense).toDouble(),
    ];
  }

  DateTime _monthDate(int monthKey) =>
      DateTime(monthKey ~/ 100, monthKey % 100);

  // ---------------------------------------------------------- month strip

  Widget _monthStrip() {
    // Every month the ledger has activity in, newest first, not just the last
    // six: a ledger that started in March must still have March reachable. The
    // strip used to be the six calendar months ending now, so an empty May
    // pushed a real March off the end.
    final keys = <int>{};
    final now = DateTime.now();
    for (var i = 5; i >= 0; i--) {
      final d = DateTime(now.year, now.month - i);
      keys.add(d.year * 100 + d.month);
    }
    keys.addAll(s.snapshot.monthly.keys);
    final months = keys.toList()..sort((a, b) => b.compareTo(a));

    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 18, Metrics.pad, 0),
      child: SizedBox(
        height: 34,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: months.length + 1,
          separatorBuilder: (_, _) => const SizedBox(width: 7),
          itemBuilder: (context, i) {
            if (i == 0) {
              // The combined total: every entry this ledger holds, in one
              // figure, with the same filters and the same list underneath.
              return Chip3(
                label: 'All months',
                dense: true,
                accent: Palette.cyan,
                icon: Icon(
                  Icons.all_inclusive_rounded,
                  size: 12,
                  color: s.allMonths ? Palette.cyan : Palette.inkFaint,
                ),
                selected: s.allMonths,
                onTap: () => s.setAllMonths(true),
              );
            }
            final m = months[i - 1];
            final label = DateFormat('MMM').format(DateTime(m ~/ 100, m % 100));
            final year = m ~/ 100;
            // Two Septembers in one strip read as a bug unless the year shows.
            final spansYears = year != now.year;
            return Chip3(
              label: spansYears ? '$label $year' : label,
              dense: true,
              selected: !s.allMonths && m == s.monthKey,
              onTap: () => s.setMonth(m),
            );
          },
        ),
      ),
    );
  }

  // ------------------------------------------------------------- upcoming

  Widget _upcoming(List<LedgerEntry> items) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 20, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHead(
            'Scheduled',
            subtitle: 'Repeating entries waiting for the next period',
          ),
          SizedBox(
            height: 66,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final e = items[i];
                final cat =
                    Categories.byId(e.categoryId ?? Categories.fallback.id) ??
                    Categories.fallback;
                return Glass(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  radius: Metrics.r16,
                  child: Row(
                    children: [
                      CategoryPlate(
                        id: cat.id,
                        colorHex: cat.colorHex,
                        size: 32,
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _entryTitle(e),
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            '${e.recurrence.name} · ${formatMoney(e.amountCents, symbol: s.currencySymbol)}',
                            style: TextStyle(
                              fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
                              fontSize: 10.5,
                              color: Palette.inkFaint,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- budgets

  Widget _budgets(LedgerSnapshot snap) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 22, Metrics.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHead(
            'Budgets',
            subtitle: '${snap.budgets.length} active this month',
            trailing: GestureDetector(
              onTap: () => _editBudget(snap),
              child: const Text(
                'Edit',
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Palette.cyan,
                ),
              ),
            ),
          ),
          Glass(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            radius: Metrics.r20,
            child: Column(
              children: [
                for (var i = 0; i < snap.budgets.length; i++) ...[
                  if (i > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Container(height: 1, color: Palette.lineFaint),
                    ),
                  _budgetRow(snap, snap.budgets[i]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _budgetRow(LedgerSnapshot snap, Budget b) {
    final cat = b.categoryId == null ? null : Categories.byId(b.categoryId!);
    final spent = b.categoryId == null
        ? snap.expenseCents
        : (snap.spendByCategory[b.categoryId!] ?? 0);
    final ratio = b.limitCents <= 0 ? 0.0 : spent / b.limitCents;
    final c = cat == null ? Palette.violet : Color(cat.colorHex);
    final over = ratio > 1;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          ProgressRing(
            value: ratio,
            size: 48,
            stroke: 4.5,
            color: over ? Palette.loss : c,
            child: Text(
              '${(ratio * 100).round()}%',
              style: TextStyle(
                fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: over
                    ? Palette.loss
                    : (Theme.of(context).brightness == Brightness.dark
                        ? Palette.ink
                        : const Color(0xFF0B0D14)),
              ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        cat?.name ?? 'Everything',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      '${formatMoney(spent, symbol: s.currencySymbol)} / ${formatMoney(b.limitCents, symbol: s.currencySymbol)}',
                      style: TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontFamilyFallback: kMonoFallback,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: over ? Palette.loss : Palette.inkDim,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  over
                      ? 'Over by ${formatMoney(spent - b.limitCents, symbol: s.currencySymbol)}'
                      : '${formatMoney(b.limitCents - spent, symbol: s.currencySymbol)} still available',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 10.5,
                    color: over ? Palette.loss : Palette.inkFaint,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editBudget(LedgerSnapshot snap) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _BudgetSheet(store: s),
    );
    await s.refresh();
  }

  // ---------------------------------------------------------- entry tools

  Widget _entryTools() {
    final f = s.filter;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 26, Metrics.pad, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_searching)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: _searchCtl,
                autofocus: true,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontFamily: 'Inter', fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Search notes, amounts, expressions',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: f.query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtl.clear();
                            s.setFilter(f.copyWith(query: ''));
                          },
                        ),
                ),
                onChanged: (v) => s.setFilter(f.copyWith(query: v)),
              ),
            ),
          Row(
            children: [
              Text('Activity', style: Theme.of(context).textTheme.titleLarge),
              const Spacer(),
              if (!f.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () {
                      _searchCtl.clear();
                      s.setFilter(const EntryFilter());
                    },
                    child: const Text(
                      'Clear',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Palette.cyan,
                      ),
                    ),
                  ),
                ),
              MicroLabel('${s.snapshot.entries.length} entries'),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                Chip3(
                  label: 'All',
                  dense: true,
                  selected: f.type == null && f.categoryId == null,
                  onTap: () => s.setFilter(
                    f.copyWith(clearType: true, clearCategory: true),
                  ),
                ),
                const SizedBox(width: 7),
                Chip3(
                  label: 'In',
                  dense: true,
                  accent: Palette.gain,
                  selected: f.type == EntryType.income,
                  onTap: () => s.setFilter(
                    f.copyWith(
                      type: EntryType.income,
                      clearType: f.type == EntryType.income,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Chip3(
                  label: 'Out',
                  dense: true,
                  accent: Palette.loss,
                  selected: f.type == EntryType.expense,
                  onTap: () => s.setFilter(
                    f.copyWith(
                      type: EntryType.expense,
                      clearType: f.type == EntryType.expense,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                for (final c in Categories.all)
                  Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: Chip3(
                      label: c.name,
                      dense: true,
                      accent: Color(c.colorHex),
                      selected: f.categoryId == c.id,
                      icon: GlyphMark(
                        seed: c.id,
                        size: 12,
                        stroke: 1.4,
                        color: f.categoryId == c.id
                            ? Color(c.colorHex)
                            : Palette.inkFaint,
                      ),
                      onTap: () => s.setFilter(
                        f.copyWith(
                          categoryId: c.id,
                          clearCategory: f.categoryId == c.id,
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

  Widget _dayDivider(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    final label = switch (diff) {
      0 => 'Today',
      1 => 'Yesterday',
      _ => DateFormat('EEE d MMM').format(d),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad + 2, 14, Metrics.pad, 8),
      child: Row(
        children: [
          MicroLabel(label),
          const SizedBox(width: 10),
          Expanded(child: Container(height: 1, color: Palette.lineFaint)),
        ],
      ),
    );
  }

  /// One entry.
  ///
  /// There is no swipe here on purpose. A sideways drag on a list that also
  /// scrolls vertically deleted rows people never meant to touch, and a
  /// half-swiped row left the whole list looking broken. Deleting is now a
  /// deliberate act: long-press to enter select mode (or the row's own menu),
  /// tick what you mean, then confirm the count.
  ///
  /// In select mode a tap ticks the row instead of opening it, which is the
  /// behaviour a person already expects from a photo gallery or an inbox.
  Widget _entryRow(LedgerEntry e) {
    final cat =
        Categories.byId(e.categoryId ?? Categories.fallback.id) ??
        Categories.fallback;
    final isIncome = e.type == EntryType.income;
    final accent = isIncome ? Palette.gain : Palette.loss;
    final picked = _selected.contains(e.id);

    return Semantics(
      selected: _selecting ? picked : null,
      child: InkWell(
        key: ValueKey(e.id),
        onTap: _selecting
            ? () => _toggleSelected(e.id)
            : () => _openEntrySheet(existing: e),
        // A long-press enters select mode with nothing ticked: seeding the
        // row makes "1 of 3 selected" appear before the person has chosen
        // anything, and the first tap then reads as a second selection.
        onLongPress: _selecting ? null : _startSelecting,
        onSecondaryTap: _selecting ? null : () => _rowMenu(e),
        child: Container(
          decoration: BoxDecoration(
            color: picked
                ? Palette.violet.withValues(alpha: 0.10)
                : Colors.transparent,
            border: Border(
              left: BorderSide(
                width: 2,
                color: picked ? Palette.violet : Colors.transparent,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Metrics.pad,
              vertical: 9,
            ),
            child: Row(
              children: [
                if (_selecting)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: _Tick(on: picked),
                  )
                else
                  const SizedBox(width: 0),
                CategoryPlate(id: cat.id, colorHex: cat.colorHex, size: 40),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _entryTitle(e),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Text(
                            cat.name,
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 11.5,
                              color: Palette.inkFaint,
                            ),
                          ),
                          if (e.expression.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            const Text(
                              '·',
                              style: TextStyle(
                                color: Palette.inkFaint,
                                fontSize: 11,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                e.expression,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'JetBrainsMono',
                                  fontFamilyFallback: kMonoFallback,
                                  fontSize: 10.5,
                                  color: Palette.inkFaint,
                                ),
                              ),
                            ),
                          ],
                          if (e.recurrence != Recurrence.none) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.repeat_rounded,
                              size: 11,
                              color: Palette.inkFaint,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${isIncome ? '+' : '−'}${formatMoney(e.amountCents, symbol: s.currencySymbol)}',
                  style: TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontFamilyFallback: kMonoFallback,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.3,
                    color: accent,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (!_selecting)
                  Padding(
                    padding: const EdgeInsets.only(left: 2),
                    child: IconBtn(
                      icon: Icons.more_horiz_rounded,
                      tooltip: 'Entry actions',
                      size: 30,
                      onTap: () => _rowMenu(e),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The row's own menu: the discoverable way into select mode and delete.
  ///
  /// A long-press alone is invisible to someone who has never used it; the menu
  /// is the same actions written out. Delete here is one row and still asks.
  Future<void> _rowMenu(LedgerEntry e) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) {
        final dark = Theme.of(ctx).brightness == Brightness.dark;
        return Container(
          decoration: BoxDecoration(
            color: dark ? Palette.canvasLift : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            border: const Border(top: BorderSide(color: Palette.line)),
          ),
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 16,
            bottom: MediaQuery.of(ctx).viewPadding.bottom + 18,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 2, bottom: 12),
                child: Text(
                  _entryTitle(e),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
              _menuRow(
                ctx,
                icon: Icons.edit_rounded,
                label: 'Edit this entry',
                value: 'edit',
              ),
              _menuRow(
                ctx,
                icon: Icons.checklist_rounded,
                label: 'Select entries',
                note: 'Tick several, then delete them together',
                value: 'select',
              ),
              _menuRow(
                ctx,
                icon: Icons.delete_outline_rounded,
                label: 'Delete this entry',
                value: 'delete',
                danger: true,
              ),
              const SizedBox(height: 8),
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
    if (!mounted || action == null) return;
    switch (action) {
      case 'edit':
        await _openEntrySheet(existing: e);
      case 'select':
        _startSelecting(e.id);
      case 'delete':
        _startSelecting(e.id);
        await _deleteSelected();
    }
  }

  Widget _menuRow(
    BuildContext ctx, {
    required IconData icon,
    required String label,
    required String value,
    String? note,
    bool danger = false,
  }) {
    final color = danger ? Palette.loss : null;
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: note == null ? label : '$label. $note',
      child: InkWell(
        onTap: () => Navigator.pop(ctx, value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 2),
          child: Row(
            children: [
              Icon(icon, size: 18, color: color ?? Palette.inkDim),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: color,
                      ),
                    ),
                    if (note != null)
                      Text(note, style: Theme.of(ctx).textTheme.bodySmall),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: Palette.inkFaint),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty(LedgerSnapshot snap) {
    final filtered = !s.filter.isEmpty;
    // A ledger that has entries in another month is NOT empty. At the turn of
    // the month the view opens on the new, still-empty month, which made real
    // December entries look deleted on 1 January. Offer a one-tap jump.
    int? otherMonth;
    if (!filtered && !s.allMonths) {
      final keys = snap.monthly.keys.where((k) => k != s.monthKey).toList()
        ..sort();
      if (keys.isNotEmpty) otherMonth = keys.last;
    }
    final otherLabel = otherMonth == null
        ? null
        : DateFormat('MMMM yyyy').format(_monthDate(otherMonth));
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 34, Metrics.pad, 20),
      child: Glass(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 30),
        radius: Metrics.r20,
        child: Column(
          children: [
            GlyphMark(
              seed: filtered ? 'no-results' : 'first-entry',
              size: 44,
              color: Palette.violet.withValues(alpha: 0.8),
              stroke: 1.8,
            ),
            const SizedBox(height: 16),
            Text(
              filtered ? 'Nothing matches that' : 'No entries this month',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              filtered
                  ? 'Try a different search, or clear the filters to see everything.'
                  : otherMonth != null
                      ? 'Nothing was deleted. Your entries from $otherLabel are '
                          'still here — open that month to see them.'
                      : 'Tap Add entry below, or use the calculator and commit a result.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (otherMonth != null) ...[
              const SizedBox(height: 16),
              Btn3(
                label: 'View $otherLabel',
                kind: BtnKind.ghost,
                icon: const Icon(Icons.calendar_month_rounded),
                expand: true,
                height: 44,
                onTap: () => s.setMonth(otherMonth!),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _footer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Metrics.pad, 26, Metrics.pad, 164),
      child: Center(
        child: Text(
          'Stored on this device · ${s.currencySymbol} · month ${s.monthKey}',
          style: TextStyle(
            fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
            fontSize: 10,
            color: Palette.inkFaint,
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ pieces

/// The one primary action, placed where a thumb reaches it: a glowing pill
/// floating just above the dock. It replaces the small header button that
/// fought the ledger name for space and sat in the hardest corner to reach.
class _AddEntryButton extends StatefulWidget {
  const _AddEntryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_AddEntryButton> createState() => _AddEntryButtonState();
}

class _AddEntryButtonState extends State<_AddEntryButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Add entry',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) {
          setState(() => _down = false);
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _down ? 0.955 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: Container(
            height: 56,
            padding: const EdgeInsets.fromLTRB(8, 8, 24, 8),
            decoration: BoxDecoration(
              gradient: Palette.accentGradient,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
              boxShadow: [
                BoxShadow(
                  color: Palette.violet.withValues(alpha: 0.42),
                  blurRadius: 28,
                  spreadRadius: -6,
                  offset: const Offset(0, 12),
                ),
                BoxShadow(
                  color: Palette.cyan.withValues(alpha: 0.18),
                  blurRadius: 18,
                  spreadRadius: -8,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
                  ),
                  child: const Icon(Icons.add_rounded, size: 24, color: Colors.white),
                ),
                const SizedBox(width: 10),
                const Text(
                  'Add entry',
                  style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                    color: Colors.white,
                    height: 1.0,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The count badge in the header: how many changes from the other phone this
/// device has not shown yet.
///
/// It is a round button rather than a plain dot so it is big enough to hit with a
/// thumb, and it carries the number because "some changes" is not as useful as
/// "four changes".
class _NoticeBadge extends StatelessWidget {
  const _NoticeBadge({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = count > 99 ? '99+' : '$count';
    return Semantics(
      button: true,
      label: count == 1
          ? '1 change from the other phone'
          : '$count changes from the other phone',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 28,
          constraints: const BoxConstraints(minWidth: 28),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: Palette.warn.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Palette.warn.withValues(alpha: 0.5)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.notifications_active_rounded,
                  size: 13, color: Palette.warn),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  fontFamily: 'JetBrainsMono',
                  fontFamilyFallback: kMonoFallback,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Palette.warn,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The tick that appears in front of a row in select mode.
///
/// Filled violet when ticked, a hollow ring when not: two states a person can
/// tell apart at a glance down a list, and neither one reads as a checkbox the
/// rest of the app does not otherwise use.
class _Tick extends StatelessWidget {
  const _Tick({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? Palette.violet : Colors.transparent,
        border: Border.all(
          color: on ? Palette.violet : Palette.inkFaint,
          width: 1.6,
        ),
      ),
      child: on
          ? const Icon(Icons.check_rounded, size: 13, color: Colors.white)
          : null,
    );
  }
}

class _HeroMetric extends StatelessWidget {
  const _HeroMetric({
    required this.label,
    required this.cents,
    required this.symbol,
    required this.color,
    required this.icon,
  });

  final String label;
  final int cents;
  final String symbol;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 5),
            MicroLabel(label),
          ],
        ),
        const SizedBox(height: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: AnimatedMoney(
            cents: cents,
            format: (c) => formatMoney(c, symbol: symbol),
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontFamilyFallback: kMonoFallback,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.4,
              // A hardcoded Palette.ink is the dark theme's white, which made
              // these figures invisible on the light card.
              color: Theme.of(context).brightness == Brightness.dark
                  ? Palette.ink
                  : const Color(0xFF0B0D14),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _SplitBar extends StatelessWidget {
  const _SplitBar({required this.income, required this.expense});

  final int income;
  final int expense;

  @override
  Widget build(BuildContext context) {
    final total = income + expense;
    final ratio = total == 0 ? 0.5 : income / total;
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        height: 5,
        child: LayoutBuilder(
          builder: (context, c) => Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                width: c.maxWidth * ratio,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Palette.gain, Palette.teal],
                  ),
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                width: c.maxWidth * (1 - ratio),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Palette.loss, Palette.warn],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeltaChip extends StatelessWidget {
  const _DeltaChip({required this.pct});

  final int pct;

  @override
  Widget build(BuildContext context) {
    final up = pct >= 0;
    final c = up ? Palette.gain : Palette.loss;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
            size: 10,
            color: c,
          ),
          const SizedBox(width: 2),
          Text(
            '${pct.abs()}%',
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontFamilyFallback: kMonoFallback,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: c,
            ),
          ),
        ],
      ),
    );
  }
}

class _TinySpark extends StatelessWidget {
  const _TinySpark({required this.values});

  final List<double> values;

  @override
  Widget build(BuildContext context) {
    if (values.length < 2) return const SizedBox(width: 56, height: 22);
    return SizedBox(
      width: 58,
      height: 22,
      child: CustomPaint(painter: _SparkPainter(values)),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values);

  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    final minV = values.reduce((a, b) => a < b ? a : b);
    final maxV = values.reduce((a, b) => a > b ? a : b);
    final span = (maxV - minV).abs() < 1 ? 1.0 : (maxV - minV);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * (i / (values.length - 1));
      final y = size.height - ((values[i] - minV) / span) * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..shader = const LinearGradient(colors: [Palette.violet, Palette.cyan])
            .createShader(Offset.zero & size),
    );
    // last point
    final lastX = size.width;
    final lastY = size.height - ((values.last - minV) / span) * size.height;
    canvas.drawCircle(Offset(lastX, lastY), 2, Paint()..color = Palette.cyan);
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.values != values;
}

/// Group picker.
class _GroupSheet extends StatefulWidget {
  const _GroupSheet({required this.store, required this.snap});

  final LedgerStore store;
  final LedgerSnapshot snap;

  @override
  State<_GroupSheet> createState() => _GroupSheetState();
}

class _GroupSheetState extends State<_GroupSheet> {
  final _name = TextEditingController();
  bool _adding = false;
  bool _joining = false;

  /// Opens the share screen for one ledger right inside the picker, so a
  /// ledger can be shared without first switching to it or visiting Settings.
  Future<void> _openShare(LedgerGroup g) async {
    await showShareLedgerSheet(context, store: _store, groupId: g.id);
    if (mounted) setState(() {});
  }

  /// Joins a ledger by its six-digit code. The joined ledger becomes the open
  /// one, so the picker closes onto the entries that just arrived.
  Future<void> _joinWithCode() async {
    final code = await showJoinCodeDialog(context);
    if (code == null || !mounted) return;
    setState(() => _joining = true);
    try {
      final r = await _store.joinByCode(code);
      if (!mounted) return;
      if (r.ok) {
        await _store.selectGroup(_store.activeGroupId);
        if (!mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(SnackBar(content: Text(joinResultMessage(r))));
      } else {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Could not join'),
            content: Text(r.error ?? 'Could not join that ledger.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  LedgerStore get _store => widget.store;

  /// Renames a ledger from inside the picker. The pencil sits on every row so
  /// the option is visible instead of hidden behind a long-press.
  Future<void> _renameGroup(LedgerGroup g) async {
    var draft = g.name;
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? Palette.canvasLift
            : Colors.white,
        title: const Text('Rename ledger'),
        content: TextFormField(
          initialValue: g.name,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Ledger name'),
          onChanged: (v) => draft = v,
          onFieldSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, draft.trim()),
            child: const Text(
              'Save',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    await _store.renameGroup(g.id, chosen);
    if (mounted) setState(() {});
  }

  /// Asks, then deletes the ledger the person named.
  ///
  /// The count is read from the ledger itself, not from the snapshot the sheet
  /// opened with: that snapshot is one month of one group, so it would report
  /// "3 entries" for a ledger holding 214. Naming the real number is the whole
  /// point of the confirmation.
  Future<void> _confirmDeleteGroup(LedgerGroup g) async {
    final total = widget.snap.groups.length;
    final count = await _store.entryCountForGroup(g.id);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? Palette.canvasLift
            : Colors.white,
        title: Text("Delete '${g.name}'?"),
        content: Text(
          count == 0
              ? 'This ledger is empty. Deleting it cannot be undone.'
              : 'Delete ${count == 1 ? 'its 1 entry' : 'all $count entries'}? '
                  'This cannot be undone.',
          style: const TextStyle(fontFamily: 'Inter', fontSize: 13.5),
        ),
        actions: [
          // Cancel is first and the only default-focused control: a destructive
          // action must never be one stray Enter away, and this dialog is the
          // one place where "no" has to be easier than "yes".
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete ledger',
              style: TextStyle(color: Palette.loss, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final wasActive = _store.activeGroupId == g.id;
    final left = total - 1;
    final done = await _store.deleteGroup(g.id);
    if (!mounted) return;
    if (!done) {
      // The store refuses to delete the last ledger; the row offers no delete
      // button in that case, so this is the belt to that braces.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A ledger is needed, so this one stays.')),
      );
      return;
    }
    if (!mounted) return;
    // Both the sheet and its picker are gone: the ledger named in the header
    // may be the one just deleted, and leaving the sheet open would show a row
    // that no longer exists. Popping the sheet closes the scope it borrowed.
    Navigator.pop(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          wasActive && left > 0
              ? "Deleted '${g.name}'. You are now in another ledger."
              : "Deleted '${g.name}'.",
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // An app with zero ledgers has no screen, so the last one is not
    // deletable. The reason is shown rather than a dead button, so the rule
    // reads as a decision instead of a bug.
    final canDelete = widget.snap.groups.length > 1;
    final media = MediaQuery.of(context);
    // The sheet is capped to most of the phone, the ledger list scrolls inside
    // that cap, and the New ledger control stays pinned below the list. With
    // several ledgers the whole Column used to grow past the screen and push
    // the button (and its box) completely out of sight.
    final maxHeight = media.size.height * 0.86;
    final groups = _store.snapshot.groups;
    final activeId = _store.snapshot.activeGroup?.id;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        decoration: BoxDecoration(
          color: dark ? Palette.canvasLift : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: const Border(top: BorderSide(color: Palette.line)),
        ),
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 18,
          // Clear the keyboard and the system navigation bar. The sheet draws
          // to the screen edge, and skipping the bottom safe area cut the New
          // ledger button in half on a 360x760 phone.
          bottom: media.viewInsets.bottom + media.padding.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Ledgers', style: Theme.of(context).textTheme.headlineSmall),
                const Spacer(),
                IconBtn(
                  icon: Icons.close_rounded,
                  tooltip: 'Close',
                  onTap: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final g in groups)
                      // A ListTile paints its background and ink splash on the
                      // nearest Material ancestor, which the sheet's own
                      // decorated Container is not: without this wrapper the
                      // row's tap highlight is drawn underneath the sheet's
                      // fill and never seen.
                      Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading:
                              CategoryPlate(id: g.id, colorHex: g.colorHex, size: 36),
                          title: Text(
                            g.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 14.5,
                            ),
                          ),
                          // Private (lock) or Shared with its code (people).
                          // Tapping the chip opens this ledger's share screen
                          // without selecting it or going to Settings.
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: LedgerShareChip(
                                store: _store,
                                group: g,
                                showCode: true,
                                onTap: () => _openShare(g),
                              ),
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (activeId == g.id)
                                const Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: Palette.cyan,
                                ),
                              IconButton(
                                icon: const Icon(
                                  Icons.edit_outlined,
                                  size: 19,
                                  color: Palette.cyan,
                                ),
                                tooltip: 'Edit name of ${g.name}',
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints.tightFor(
                                  width: 38,
                                  height: 38,
                                ),
                                padding: EdgeInsets.zero,
                                onPressed: () => _renameGroup(g),
                              ),
                              if (canDelete)
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 19,
                                    color: Palette.loss,
                                  ),
                                  tooltip: 'Delete ${g.name}',
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 38,
                                    height: 38,
                                  ),
                                  padding: EdgeInsets.zero,
                                  onPressed: () => _confirmDeleteGroup(g),
                                ),
                            ],
                          ),
                          onTap: () async {
                            await widget.store.selectGroup(g.id);
                            if (context.mounted) Navigator.pop(context);
                          },
                        ),
                      ),
                    if (!canDelete)
                      Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 6),
                        child: Text(
                          'Your only ledger stays. Add another to be able to delete this one.',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 11.5,
                            color: Palette.inkFaint,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (_adding)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _name,
                      autofocus: true,
                      decoration: const InputDecoration(hintText: 'Ledger name'),
                      onSubmitted: (_) => _create(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Btn3(label: 'Create', height: 46, onTap: _create),
                ],
              )
            else
              Row(
                children: [
                  Expanded(
                    child: Btn3(
                      label: 'Join with code',
                      kind: BtnKind.ghost,
                      icon: const Icon(Icons.key_rounded),
                      height: 46,
                      busy: _joining,
                      onTap: _joining ? null : _joinWithCode,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Btn3(
                      label: 'New ledger',
                      kind: BtnKind.ghost,
                      icon: const Icon(Icons.add_rounded),
                      height: 46,
                      onTap: () => setState(() => _adding = true),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    await widget.store.createGroup(name);
    if (mounted) Navigator.pop(context);
  }
}

/// Budget editor.
class _BudgetSheet extends StatefulWidget {
  const _BudgetSheet({required this.store});

  final LedgerStore store;

  @override
  State<_BudgetSheet> createState() => _BudgetSheetState();
}

class _BudgetSheetState extends State<_BudgetSheet> {
  String? _categoryId;
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final budgets = widget.store.snapshot.budgets;
    return Container(
      decoration: BoxDecoration(
        color: dark ? Palette.canvasLift : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: const Border(top: BorderSide(color: Palette.line)),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 18,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Monthly budgets',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const Spacer(),
              IconBtn(
                icon: Icons.close_rounded,
                tooltip: 'Close',
                onTap: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'A limit per category. Progress fills against this month\'s spend.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 18),
          if (budgets.isNotEmpty) ...[
            for (final b in budgets)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        b.categoryId == null
                            ? 'Everything'
                            : (Categories.byId(b.categoryId!)?.name ??
                                  b.categoryId!),
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    Text(
                      formatMoney(
                        b.limitCents,
                        symbol: widget.store.currencySymbol,
                      ),
                      style: TextStyle(
                        fontFamily: 'JetBrainsMono',
                fontFamilyFallback: kMonoFallback,
                        fontSize: 12.5,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () async {
                        await widget.store.removeBudget(b.id);
                        setState(() {});
                      },
                    ),
                  ],
                ),
              ),
            const Divider(height: 22),
          ],
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final c in Categories.forKind(CategoryKind.expense))
                Chip3(
                  label: c.name,
                  dense: true,
                  accent: Color(c.colorHex),
                  selected: _categoryId == c.id,
                  onTap: () => setState(
                    () => _categoryId = _categoryId == c.id ? null : c.id,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Limit',
                    prefixText: '${widget.store.currencySymbol} ',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Btn3(
                label: 'Set',
                height: 46,
                onTap: () async {
                  final cents = parseMoneyToCents(_amount.text.trim());
                  if (cents == null || cents <= 0) return;
                  await widget.store.setBudget(
                    categoryId: _categoryId,
                    limitCents: cents,
                  );
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
