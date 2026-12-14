# Handover: data/state half, for 7.4.0 (build 44)

Files I own and changed: `lib/src/data/{db,ledger_repository,notice}.dart`,
`lib/src/state/ledger_store.dart`, `lib/src/sync/{shared_ledger_repository,sync_mapper}.dart`,
`test/**`. Nothing in `lib/src/ui/**`, `lib/main.dart`, `pubspec.yaml`, `android/**`, `linux/**`.

`dart analyze lib test` → **No issues found!**
`flutter test` → **338 tests, All tests passed!**

---

# PART 1 — the person's 7.4 list (data/state half, done)

## 1. "Show all months"

```dart
bool get allMonths;                   // LedgerStore
Future<void> setAllMonths(bool);      // your chip already calls this
Future<void> setMonth(int);           // now also clears allMonths
```

In the all-months view: `incomeCents`/`expenseCents`/`balanceCents` cover **every entry in
the ledger**; `entries` is every row (newest first, filter applies); `spendByCategory` sums
across months; `budgets` is **empty on purpose** — hide the budget card, a monthly limit
against a multi-month total is a meaningless 500% ring. `monthly` still holds the six months
ending at `monthKey`, so the sparkline and Insights are unchanged.

## 2. "Remember which ledger folder the user was in"

Nothing to call. The store writes the `open_group` setting on every `selectGroup` and reads it
in `init()`, so a relaunch opens the same ledger. A ledger deleted between launches falls back
to the first group. (New: `LedgerRepository.setSettingQuiet` — same write, no change
notification, because a notifying write from inside the `changes` listener loops forever.)

## 3. Select + delete

```dart
Future<UndoHandle> deleteEntries(List<String> ids);   // one action, one undo
```

Soft-deletes every live row in `ids`, pushes one tombstone each, refreshes once. Ids already
deleted are skipped. `_deleteSelected` can be:

```dart
final handle = await s.deleteEntries(_selected.toList());
_stopSelecting();
messenger.showSnackBar(SnackBar(
  content: Text('Deleted $count ${count == 1 ? 'entry' : 'entries'}'),
  action: SnackBarAction(label: 'UNDO', onPressed: () => handle.undo()),
));
```

`_entryRow` still returns a `Dismissible` (line ~1098), so **swipe-to-delete is still live** and
`_startSelecting`/`_toggleSelected`/`_selectAll`/`_deleteSelected` are unreferenced — that is
the 4 `unused_element` warnings in your file. Enter select mode with `_startSelecting(e.id)`
from a long-press and from the row menu.

---

# PART 2 — auto pull and "who deleted this"

## Auto pull, only while the app is open

The store is now a `WidgetsBindingObserver` and runs this itself: nothing for `main.dart` or any
screen to wire.

- `setAppVisible(bool)` starts/stops a `Timer.periodic` of `LedgerStore.autoSyncEvery` (20 s).
- On resume it pulls **once immediately**, then every 20 s while open.
- On `paused`/`hidden`/`detached` the timer is cancelled. `inactive` is ignored on purpose — a
  sheet opening must not stop the poller.
- `bool get syncing` — true while a pull is in flight, for a thin progress line.
- **Background mode** (`background: true` in `_attachSync`) still pulls once at launch; the timer
  needs a foreground app, which it does not have, so it stays quiet until opened.

## What the other phone did: notices

```dart
List<SyncNotice> get notices;         // newest first, up to 100, survives a restart
int get unseenNoticeCount;            // badge
Future<void> refreshNotices();
Future<void> markNoticesSeen([List<String>? ids]);   // null = all
bool get syncing;
```

`SyncNotice` (`lib/src/data/notice.dart`): `kind` = `added|edited|deleted|restored`,
`actorName`/`actor`, `amountCents`, `entryType`, `label`, `expression`, `oldAmountCents`,
`oldLabel`, `oldExpression`, `at`, `isUnseen`, `entryLocalId`.
`sentence({String symbol})` gives the line to show:

```
Sri deleted −₹1,200.00 — Petrol (2209*3)
Ravi changed ₹900.00 → ₹400.00 — Petrol
Ravi restored −₹1,200.00 — Petrol
Ravi added −₹950.00 — Dinner
```

Where it comes from: the row's own `deleted_by`/`deleted_at` and `updated_by`/`updated_at` on
`shared_entries` — the schema you said is frozen, used read-only. No new columns, no migration on
the server.

Rules the tests pin (and why each exists):

| Rule | Why |
| --- | --- |
| Your own change is never reported to you | otherwise every push notifies you of yourself |
| The **first** pull of a folder produces no notices; after that one, pulls do | a join must not open onto 50 "added" notices |
| A delete for a row this device never held is not news | nothing disappeared from this screen |
| The same notice is never recorded twice | a 20 s poll must not repeat it |
| A delete then a re-add is still two notices | a cheat cannot be hidden by re-entering the same amount |
| A restore is reported as `restored`, not a second `deleted` | otherwise an honest undo looks like tampering |
| An edit blocked offline is not reported and not overwritten | the pull must not blame the other phone for your own change, or flip it back |
| Notices survive a restart, unseen, until read | a phone that was closed still learns what happened |

## APIs added in the sync layer (already wired; for reference)

- `SharedLedgerRepository.pushUndelete(groupId, entry)` — `SyncOutcome`; clears the tombstone on
  the server. `_undoDelete` in the store calls it, so **UNDO reaches the other phone**.
- `SharedEntrySink.recordNotice / hasSeenFolder / markFolderSeen` — all have defaults, so older
  sinks still compile.
- `toRestorePatchJson({actorName})`, `noticeForRow(...)`, `mergeLocalWhenDirty(...)`.

---

# PART 3 — what you still have to do

1. `_entryRow`: remove the `Dismissible`; long-press/row menu → `_startSelecting(e.id)`.
   `_deleteSelected` → `s.deleteEntries(...)` + one snackbar with UNDO. Clears all 4 warnings.
2. All-months view: hero shows the whole-ledger total; **no budget card** while `s.allMonths`.
3. A place to read the notices — a small count badge on the ledger header that opens the list,
   each row showing `notice.sentence(symbol: s.currencySymbol)`, and `markNoticesSeen` when it
   opens. Optional but it is the whole point of the feature on screen. `s.unseenNoticeCount` is
   the badge count.
4. Back button: `PopScope(canPop:false)` is in place; verify Calc/Insights/Settings each return to
   Ledger on one press, and select mode + search each consume one press. Widget tests for both.
5. Bump `pubspec.yaml` to `7.4.0+44`, fix the hardcoded version string in
   `settings_screen.dart` (~line 786), `flutter build apk --release`, verify three ABIs,
   versionCode 44 / versionName 7.4.0, signed `CN=Sri Aravindan`, `INTERNET` present, and attach
   the zipped APK.

## Fresh-install note

`Db.schemaVersion` is now **2** (adds the `sync_notice` table). `onUpgrade` creates it, so an
existing install upgrades in place — no uninstall, no data loss. The file name is still
`ledger_v1.db`.
