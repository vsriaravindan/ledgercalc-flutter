# Handover — sync defects 1–4 closed

Data-layer handover for the UI work. Every change is in files I own
(`lib/src/sync/**`, `lib/src/state/**`). Nothing in `lib/src/ui/**`, `main.dart`,
`pubspec.yaml`, `android/**` or `linux/**` was touched.

## Public signatures you may want to wire

**Nothing you already call has changed shape.** `main.dart` compiles untouched.
The constructor keeps `displayName:` as an *optional* named parameter, so the
call you have now still works — it is now a fallback rather than the answer.

```dart
SharedLedgerRepository({
  required SyncTransport transport,
  required SyncIdStore ids,
  required SharedEntrySink sink,
  required String deviceId,
  String displayName = '',                          // fallback only
  Future<String> Function()? displayNameProvider,   // new, optional
});

/// The name other members see, read fresh on every use.
Future<String> get displayName;

/// Pulls every shared ledger this device has ever shared or joined.
Future<PullResult> pullAll();

/// On LedgerStore: unchanged signature, new behaviour.
Future<int> syncNow();
String? get lastSyncError;   // new: null when the last pull was clean
```

`main.dart` can lose its name-watcher entirely if you want:

```dart
store.attachSync(SharedLedgerRepository(
  transport: SupabaseTransport(),
  ids: SettingSyncIdStore(repo),
  sink: LedgerRepositorySink(repo),
  deviceId: deviceId,
));
```

The repository now asks the `setting` table for `display_name` at the moment it
shares, joins or pushes, so a rename needs no rebuild. I left the existing
watcher in place — it is harmless — and kept the constructor compatible so this
is your call, not a forced edit.

## The four defects

**1. The display name was frozen at launch.** `displayName` was a `final String`
set from `_attachSync`. It is now `Future<String> get displayName`, resolved in
this order: an injected `displayNameProvider`, then the `display_name` setting
read at call time, then the constructor value. Every use — share, join, pushAdd,
pushEdit, pushDelete, the audit events — reads it fresh.

**2. A join pulled nothing, and nothing ever pulled again.** Two causes:
* `joinByCode` wrote the folder mapping and then pulled, but the mapping write
  came *after* the lookup in the old order and only worked by accident. It now
  writes the mapping first, then pulls, so a first join delivers the rows.
* `syncNow` walked `_snapshot.groups` — only the ledgers open in this session. A
  ledger joined in an earlier launch was never in that list, so it never
  refreshed. `syncNow` now calls `SharedLedgerRepository.pullAll()`, which reads
  every `sharefolder:<group>` key from the id store (that is `SyncIdStore.groupIds()`,
  implemented over the `setting` table with `LIKE 'sharefolder:%'`).

`pullAll` reports the first error and keeps going, so one unreachable ledger does
not hide the rows that did arrive.

**3. A pulled row and its pushes disagreed on identity.** `fromSharedRow` named a
pulled row `sh<folder>-<rowid>` while `pushAdd` stored the server id under
`shareentry:<uuid>` — so editing or deleting a pulled entry found no server row
and silently did nothing. Now:
* a pull writes `shareentry:<local id>` **and** the reverse index, so the next
  edit or delete is a plain lookup;
* `pushEdit`/`pushDelete` go through `_serverRowFor`, which tries the mapping and
  then falls back to matching the derived `local_entry_id` over the folder's
  rows, so a row pushed by an older build is still editable;
* a second pull of the same row updates the one local row — there is a test that
  pulls twice and asserts exactly one row.

**4. A pull could land in the wrong ledger.** The reverse index is now scoped by
folder (`shareentryrev:<folderId>:<serverRowId>`), and a resolved id is only used
when the row it names is in *this* group. If the derived id is already taken by a
row in another ledger, the incoming row gets a ledger-scoped id instead of
stealing it. Tested with two folders using the identical server row id 5, and
with a row already sitting in the other group.

**Also fixed: `shareGroup` could create a second server folder.** It re-queried by
code and, on an empty answer (server unreachable, or that query refused), fell
through and created another folder — two codes, and whoever joined with the older
one silently stopped seeing new entries. The stored folder id is now the truth: if
it is present, the stored code is re-shown with no network call at all.

## Tests

New file `test/sync/defects_test.dart`, 20 tests, one group per defect. Three of
them were checked by reverting the fix and watching them fail:

| Reverted | Failure it produced |
| --- | --- |
| name read once at construction | `Expected: true, Actual: false` — share refused with an empty name |
| join pulls a group with no mapping | `Expected: <1>, Actual: <0>` — the first join delivered nothing |
| share re-queries by code | `Expected: empty, Actual: [Instance of 'SharedFolderRow']` — a second folder was created |

```
dart analyze lib test   → No issues found!
flutter test            → 281 tests, All tests passed!
```

261 before this round; 20 are the new defect tests.

One analyzer note outside my files: `lib/src/ui/screens/settings_screen.dart:931`
has an `unnecessary_underscores` info. It is yours, and it is an info, not an
error — I left it alone.

## What stays unverified

I have not built or run the APK — no emulator on this box, and the build is
yours. The hand check against the live Supabase project (create a folder, join
from a second install, edit, delete, pull) still needs doing on a device; I have
only exercised the frozen schema through the fake transport. If you want that
check, the real transport is `SupabaseTransport` and the live project has rows, so
run it by hand rather than from a test.

One UI note, your call: `syncNow` can now fail while returning 0, so "Already up
to date." can be a lie. `store.lastSyncError` is set when a pull hit a problem —
worth showing that sentence instead when it is non-null.
