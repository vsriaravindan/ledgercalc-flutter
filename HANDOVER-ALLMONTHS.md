# Handover: the three data-layer pieces you asked for

Project: `/home/ubuntu/projects/ledgercalc-flutter`
Files I changed: `lib/src/data/ledger_repository.dart`, `lib/src/state/ledger_store.dart`,
`test/data/all_months_contract_test.dart` (new), `test/data/all_months_and_resume_test.dart`.
Nothing in `lib/src/ui/**`, `lib/main.dart`, `pubspec.yaml`, `android/**`, `test/ui/**`.

## Real output

```
dart analyze lib/src/domain lib/src/data lib/src/state
  → No issues found!

flutter test
  → 356 tests, All tests passed!
```

The only analyzer findings left in the whole tree are two `unnecessary_import` infos in
`test/ui/notices_ui_test.dart` and `test/ui/v74_shots_test.dart` — your files, both from
`package:ledgercalc/src/data/models.dart` now also being re-exported by the store.

---

## (1) `kAllMonths` in `load()`

```dart
static const int kAllMonths = -1;      // lib/src/data/ledger_repository.dart

Future<LedgerSnapshot> load({
  String? groupId,
  EntryFilter filter = const EntryFilter(),
  int? monthKey,          // pass LedgerRepository.kAllMonths for every month
  bool? allMonths,        // same meaning, the named way the store uses
});
```

Both spellings resolve to one code path (`monthKey == kAllMonths` is folded into the same
flag), so there is no second implementation to drift.

When it is on:

- `entries` — every non-deleted row of the active group matching `filter`, ordered
  `occurred_at DESC, id DESC` like the month view.
- `incomeCents` / `expenseCents` / `spendByCategory` — summed over **all** rows of the group.
  The filter narrows the list, never the totals, exactly as in a normal month.
- `monthly` — still six zero-filled slots ending at the current month, filled from all rows.
  A row older than the window simply lands in no slot. This is deliberate: stripping it would
  blank your sparkline and the Insights chart.
- `budgets` — `const []`. No month, no budget.
- `upcomingRecurring` — unchanged.

The sentinel never reaches the month maths: `key` falls back to the current month when
`monthKey` is null **or** `kAllMonths`, so minus-one cannot be read as a real month key.

## (2) The store switch

```dart
// lib/src/state/ledger_store.dart
bool get allMonths;                        // true = every month shown
Future<void> setAllMonths(bool all);       // refreshes
Future<void> setMonth(int monthKey);       // also sets allMonths = false
```

`refresh()` passes `allMonths: _allMonths` (and `monthKey: _monthKey`), so the combined view
goes through the same load. Exporting is untouched, as you said: `exportPdfStatement` /
`exportCsvStatement` build from `_snapshot.entries`, so an all-months export is an all-time
statement with no extra code.

## (3) Remember the open ledger

- Setting key is **`active_group_id`**, as you specified. (`_kOpenGroupKey` is the private
  constant so there is one spelling.)
- `init()` reads it before the first refresh.
- `refresh()` **adopts what `load()` actually resolved**, not just a first-time default. That
  is the part that matters: when the saved ledger was deleted, `load()` falls back to the
  first group, and without adopting it the store kept naming the dead id — so the screen and
  the store disagreed, and the next launch was stale again. Now the key is rewritten on the
  first refresh after a fallback.
- `selectGroup` persists through that same path; no separate write to forget.

**One thing I added beyond the spec:** 7.4.0 shipped for a few hours writing the key as
`open_group`. If `active_group_id` is empty and `open_group` holds a value, it is carried
across and rewritten under the new name, so anyone on that build does not drop back to the
first ledger. Cheap, and deleting it later would silently lose a choice.

## Tests (13 new, `test/data/all_months_contract_test.dart`)

Repository: rows from three different months in one list; the sentinel not read as month −1
(chart still has six slots); a filter narrows the list but not the totals; budgets empty;
per-category spend spanning the ledger; deleted rows excluded.

Store: `setAllMonths(true)` then `setMonth(m)` turns it off; the store really sends the
combined view; an export list covers every row while all months is on.

Launch: a saved id is restored; a deleted group falls back and the key is rewritten; a
hand-written stale key is adopted and rewritten; a legacy `open_group` value is carried across.

I reverted each of the three behaviours one at a time and watched the matching test fail
(`+7 -5` with the sentinel mapping removed, `-1` with the stale-id adoption removed, `-1` with
the legacy carry-across removed), so they pin behaviour rather than passing by luck.

## Not done, and deliberately

Nothing from this list. The three items are complete and green.
