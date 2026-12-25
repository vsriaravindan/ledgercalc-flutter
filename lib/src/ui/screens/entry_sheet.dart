import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../data/models.dart';
import '../../domain/category.dart';
import '../../domain/money.dart';
import '../../state/ledger_store.dart';
import '../components/buttons.dart';
import '../components/glass.dart';
import '../components/glyph_mark.dart';
import '../theme/palette.dart';

/// Add or edit one entry. Everything is a real field: nothing optional is hidden
/// behind a second screen.
class EntrySheet extends StatefulWidget {
  const EntrySheet({super.key, required this.store, this.existing});

  final LedgerStore store;
  final LedgerEntry? existing;

  @override
  State<EntrySheet> createState() => _EntrySheetState();
}

class _EntrySheetState extends State<EntrySheet> {
  late EntryType _type;
  late TextEditingController _amount;
  late TextEditingController _note;
  String? _categoryId;
  late Recurrence _recurrence;
  late DateTime _date;
  String? _error;

  LedgerStore get s => widget.store;
  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _type = e?.type ?? EntryType.expense;
    _amount = TextEditingController(
      text: e == null ? '' : Money(e.amountCents).toString(),
    );
    _note = TextEditingController(text: e?.note ?? '');
    _categoryId = e?.categoryId;
    _recurrence = e?.recurrence ?? Recurrence.none;
    _date = e == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(e.occurredAt);
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cats = Categories.forKind(
      _type == EntryType.income ? CategoryKind.income : CategoryKind.expense,
    );
    final inset = MediaQuery.of(context).viewInsets.bottom;
    final maxH = MediaQuery.of(context).size.height * 0.92;

    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: BoxDecoration(
        color: dark ? Palette.canvasLift : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(
            color: dark ? Palette.lineStrong : const Color(0xFFE4E8F1),
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Palette.inkFaint.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Text(
                          _editing ? 'Edit entry' : 'New entry',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const Spacer(),
                        IconBtn(
                          icon: Icons.close_rounded,
                          tooltip: 'Close',
                          onTap: () => Navigator.pop(context, false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    _typeToggle(),
                    const SizedBox(height: 18),
                    _amountField(dark),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            size: 14,
                            color: Palette.loss,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _error!,
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 12,
                              color: Palette.loss,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 20),
                    const MicroLabel('Category'),
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: [
                        for (final c in cats)
                          Chip3(
                            label: c.name,
                            accent: Color(c.colorHex),
                            selected: _categoryId == c.id,
                            icon: GlyphMark(
                              seed: c.id,
                              size: 12,
                              stroke: 1.4,
                              color: _categoryId == c.id
                                  ? Color(c.colorHex)
                                  : Palette.inkFaint,
                            ),
                            onTap: () => setState(
                              () => _categoryId = _categoryId == c.id
                                  ? null
                                  : c.id,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const MicroLabel('Note'),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _note,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(fontFamily: 'Inter', fontSize: 14),
                      decoration: const InputDecoration(
                        hintText: 'What was it for?',
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(child: _dateButton(dark)),
                        const SizedBox(width: 10),
                        Expanded(child: _recurrenceButton(dark)),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
            ),
          ),
          _footer(inset),
        ],
      ),
    );
  }

  Widget _footer(double inset) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // The sheet draws to the screen edge, so the system navigation bar is
    // padding rather than part of the sheet. Without this the footer's button
    // sat under the nav bar on a 360x760 phone and only its top strip was
    // tappable.
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 12, 20, inset + safeBottom + 16),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: dark ? Palette.line : const Color(0xFFE9ECF3)),
        ),
      ),
      child: Row(
        children: [
          if (_editing)
            Expanded(
              child: Btn3(
                label: 'Delete',
                kind: BtnKind.danger,
                height: 50,
                onTap: _delete,
              ),
            ),
          if (_editing) const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: Btn3(
              label: _editing
                  ? 'Save changes'
                  : 'Add ${_type == EntryType.income ? 'income' : 'expense'}',
              expand: true,
              height: 50,
              onTap: _submit,
            ),
          ),
        ],
      ),
    );
  }

  Widget _typeToggle() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? Palette.ink.withValues(alpha: 0.05)
            : const Color(0xFF000000).withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(Metrics.r14),
        border: Border.all(color: Palette.line),
      ),
      child: Row(
        children: [
          for (final t in [EntryType.expense, EntryType.income])
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() {
                  _type = t;
                  _categoryId = null;
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _type == t
                        ? (t == EntryType.income ? Palette.gain : Palette.loss)
                              .withValues(alpha: 0.16)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(Metrics.r10),
                    border: Border.all(
                      color: _type == t
                          ? (t == EntryType.income
                                    ? Palette.gain
                                    : Palette.loss)
                                .withValues(alpha: 0.45)
                          : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    t == EntryType.income ? 'Money in' : 'Money out',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _type == t
                          ? (t == EntryType.income
                                ? Palette.gain
                                : Palette.loss)
                          : Palette.inkDim,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _amountField(bool dark) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          s.currencySymbol,
          style: TextStyle(
            fontFamily: 'Sora',
            fontSize: 30,
            fontWeight: FontWeight.w500,
            color: Palette.inkDim,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _amount,
            autofocus: !_editing,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            style: TextStyle(
              fontFamily: 'Sora',
              fontSize: 34,
              height: 1.1,
              fontWeight: FontWeight.w600,
              letterSpacing: -1,
              color: _type == EntryType.income
                  ? Palette.gain
                  : (Theme.of(context).brightness == Brightness.dark
                      ? Palette.ink
                      : const Color(0xFF0B0D14)),
            ),
            decoration: const InputDecoration(
              hintText: '0.00',
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
        ),
      ],
    );
  }

  Widget _dateButton(bool dark) {
    return GestureDetector(
      onTap: _pickDate,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: dark ? Palette.surfaceHigh : const Color(0xFFEFF1F7),
          borderRadius: BorderRadius.circular(Metrics.r12),
          border: Border.all(
            color: dark ? Palette.line : const Color(0xFFE3E6EF),
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.event_rounded, size: 16, color: Palette.inkDim),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                DateFormat('d MMM yyyy').format(_date),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: 'Inter', fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _recurrenceButton(bool dark) {
    return GestureDetector(
      onTap: _pickRecurrence,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: dark ? Palette.surfaceHigh : const Color(0xFFEFF1F7),
          borderRadius: BorderRadius.circular(Metrics.r12),
          border: Border.all(
            color: _recurrence == Recurrence.none
                ? (dark ? Palette.line : const Color(0xFFE3E6EF))
                : Palette.violet.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.repeat_rounded,
              size: 16,
              color: _recurrence == Recurrence.none
                  ? Palette.inkDim
                  : Palette.violet,
            ),
            const SizedBox(width: 9),
            Text(
              _recurrence == Recurrence.none
                  ? 'One time'
                  : _recurrenceLabel(_recurrence),
              style: const TextStyle(fontFamily: 'Inter', fontSize: 13),
            ),
            const Spacer(),
            const Icon(
              Icons.expand_more_rounded,
              size: 16,
              color: Palette.inkFaint,
            ),
          ],
        ),
      ),
    );
  }

  String _recurrenceLabel(Recurrence r) => switch (r) {
    Recurrence.none => 'One time',
    Recurrence.weekly => 'Every week',
    Recurrence.monthly => 'Every month',
    Recurrence.yearly => 'Every year',
  };

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1970),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme
              .copyWith(primary: Palette.violet),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickRecurrence() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).bottomSheetTheme.backgroundColor,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            for (final r in Recurrence.values)
              ListTile(
                title: Text(
                  _recurrenceLabel(r),
                  style: const TextStyle(fontFamily: 'Inter', fontSize: 14),
                ),
                trailing: _recurrence == r
                    ? const Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: Palette.cyan,
                      )
                    : null,
                onTap: () {
                  setState(() => _recurrence = r);
                  Navigator.pop(ctx);
                },
              ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    final cents = parseMoneyToCents(_amount.text.trim());
    if (cents == null || cents == 0) {
      setState(() => _error = 'Enter an amount above zero.');
      HapticFeedback.heavyImpact();
      return;
    }
    if (cents < 0) {
      setState(
        () =>
            _error = 'Use Money in for income; the amount is always positive.',
      );
      return;
    }

    if (_editing) {
      await s.updateEntry(
        widget.existing!.copyWith(
          type: _type,
          amountCents: cents.abs(),
          categoryId: _categoryId ?? Categories.fallback.id,
          note: _note.text.trim(),
          occurredAt: _date.millisecondsSinceEpoch,
          recurrence: _recurrence,
        ),
      );
    } else {
      await s.addEntry(
        type: _type,
        amountCents: cents.abs(),
        categoryId:
            _categoryId ??
            Categories.forKind(
              _type == EntryType.income
                  ? CategoryKind.income
                  : CategoryKind.expense,
            ).first.id,
        note: _note.text.trim(),
        occurredAt: _date.millisecondsSinceEpoch,
        recurrence: _recurrence,
      );
    }
    if (mounted) Navigator.pop(context, true);
  }

  /// Asks before deleting, and stays open when the answer is no.
  ///
  /// This used to pop the sheet first and delete behind it, so the confirmation
  /// the person asked for never appeared: one tap on Delete and the entry was
  /// gone with nothing but an undo. The question comes first now, and the sheet
  /// only closes once the row is actually gone.
  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? Palette.canvasLift
            : Colors.white,
        title: const Text('Delete this entry?'),
        content: const Text(
          'It leaves the ledger and the balance. You can undo straight after.',
          style: TextStyle(fontFamily: 'Inter', fontSize: 13.5),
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
    if (ok != true || !mounted) return;

    final navigator = Navigator.of(context);
    final id = widget.existing!.id;
    navigator.pop(true);
    final handle = await s.deleteEntry(id);
    if (!mounted) {
      await handle.undo();
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        content: const Text('Entry deleted'),
        action: SnackBarAction(
          label: 'UNDO',
          textColor: Palette.cyan,
          onPressed: () async {
            await handle.undo();
            await s.refresh();
          },
        ),
      ),
    );
  }
}
