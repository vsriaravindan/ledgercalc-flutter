# LedgerCalc 7.5.10

An offline ledger with a calculator at its centre, for Android. Entries are
typed — money in or money out — and the calculator writes straight into the
ledger, so a sum you work out becomes a row you can find again.

No account, no cloud, no sign-in. Everything lives in one SQLite file on the
phone. The only network feature is opt-in ledger sharing over an existing
Supabase project, which this app does not require to run.

## What is in it

Four screens, all real (no stubs):

- **Ledger** — the month's net saved, money in and out with a split bar, a
  month strip with an **All months** total, repeating entries, budgets with
  progress rings, and the activity list with search and type/category filters.
  Add and edit; delete by selecting (see below).
- **Calc** — a keypad, a live result, an honest error state, and a tape. Two
  commit buttons turn the current result into an expense or an income.
- **Insights** — six-month in/out bars with a selected-month readout, spend by
  category with percentages that add to 100%, average and largest expense.
- **Settings** — theme (dark/light/auto), currency, sharing name and
  share/join a ledger by six-digit code, CSV and PDF export, **back up now /
  restore a backup**, and a one-time import from the previous version's
  database.

### Deleting entries

There is no swipe-to-delete. A sideways drag on a list that also scrolls
vertically deleted rows by accident, so deleting is deliberate now:

- **Long-press** a row (or use its `⋮` menu → **Select entries**) to enter
  select mode. Rows grow a tick; tap any row to tick or untick it. **Select
  all** / **Clear all** covers the whole filtered list.
- **Delete** asks first and names the count — *"Delete 2 entries?"* — and
  nothing is written until you confirm.
- The whole batch is one action with **one UNDO**, so eleven rows come back
  together rather than one at a time.

The `⋮` menu also has **Edit this entry** and **Delete this entry** for a single
row, both of which still ask.

### All months

The **All months** chip at the left of the month strip totals every entry the
ledger holds, not just one month. The hero states the whole-ledger net and the
list shows every row. The budget card is hidden in that view on purpose: a
monthly limit measured against a multi-month total would read as 500% and mean
nothing. Picking a month returns to the normal view.

### Back button

The Android back button never exits on the first press. From Calc, Insights or
Settings one press returns to the Ledger; inside the Ledger it first closes a
selection, then the search box, then any filter. Only a second press within two
seconds at the root closes the app.

### Backup and restore

**Back up now** writes one JSON file — every ledger, entry (deleted rows
included, so undo history survives), budget, the calculator tape and your own
display choices — into the same `Download/ledgercalc` folder the statements go
to, and then tells you where it went with **Share now** / **Done**. Money is
written as whole-cent integers, so a restore is exact.

**Restore a backup** asks you to pick a file (the system picker on Android,
the folder on desktop), shows what is inside it — how many ledgers and entries,
and when it was made — and only then writes:

- **Merge** adds what is missing and updates rows that match. Entries you made
  after the backup stay.
- **Replace everything** clears the phone first. It says so, and it cannot be
  undone.

A file from a newer app version, another app's file, or junk is refused with a
sentence before anything is written; the ledger is untouched.

### Sharing a ledger: who changed what

Two phones linked by a six-digit code share one ledger. The rules, and why:

**It refreshes itself while you are looking at it.** The app pulls every 20
seconds, and once immediately when you open it, so the other phone's entries
arrive without pressing anything. Nothing polls in the background — the timer
stops when the app leaves the screen and starts again when you come back.

**Nothing the other phone does is silent.** A change made there is recorded on
this phone as a notice, shown from the alert symbol in the ledger header. Opening
the list marks the rows read but keeps the symbol; an alert disappears only when
you delete it (one at a time) or press **Clear all**. The list reads:

```
Sri deleted −₹1,200.00 — Petrol (2209*3)
Ravi changed ₹900.00 → ₹400.00 — Petrol
Ravi restored −₹1,200.00 — Petrol
Ravi added −₹950.00 — Dinner
```

The proof comes from the server's own row — `deleted_by` / `deleted_at` and
`updated_by` / `updated_at` on `shared_entries` — not from the other phone
telling us afterwards, so a phone cannot make a deletion look like nothing. No
schema change was needed; the tables are read exactly as they already are.

The rules behind it, each of which exists because of a way the ledger could
otherwise be gamed or misread:

- Your own changes never notify you.
- A join opens clean — the first pull of a folder is the ledger arriving, not
  forty "added" notices. Every pull after that reports what changed.
- A notice is recorded once, however often the 20-second pull runs.
- Deleting a row and re-adding the same amount is still a delete plus an add.
  Wiping a payment and typing it back smaller leaves a trail.
- Notices survive a restart and stay until read, so a phone that was closed at
  the time still learns what happened.
- Notices are per-ledger.
- **UNDO reaches the other phone.** Restoring a deleted row clears the tombstone
  on the server too; otherwise the next pull would delete it again here and the
  other phone would be told it had been deleted a second time by someone who
  visibly put it back.
- An edit made offline is not flipped back by the next pull, and is not blamed
  on the other phone.
- Amounts on a delete, restore or add carry a sign (−₹1,200.00) because they say
  which way the money moved. An edit shows two magnitudes (₹900.00 → ₹400.00):
  the server keeps no type for the old value, so signing one side only would
  imply the entry changed from expense to income when it merely shrank.

**Categories do not sync.** The server tables have no column for them and they
are frozen, so a joining phone gets type, amount, note and a fallback category.

## Requirements

| Thing | Version used here |
| --- | --- |
| Flutter | 3.50.2 (stable), Dart 3.14.2 |
| JDK | 17 (`/usr/lib/jvm/java-17-openjdk-amd64`) |
| Android SDK | `compileSdk` 36, build-tools 36.1.0, `ANDROID_HOME=/home/ubuntu/android-sdk` |
| Node | not used by this app |

`flutter doctor` will complain that it cannot find the Android SDK until
`ANDROID_HOME` is exported (or `flutter config --android-sdk` is set).

## Run it

```bash
export PATH=/home/ubuntu/flutter/bin:$PATH
export ANDROID_HOME=/home/ubuntu/android-sdk

flutter pub get
flutter run -d linux        # desktop, for looking at the layout
flutter run -d <device-id>  # a phone, if one is attached
```

## Test

```bash
flutter analyze     # -> No issues found!
flutter test        # -> 428 tests, all passing
TZ=Asia/Kolkata flutter test   # same results, no failures
```

The UI tests drive real widgets against a real SQLite database
(`sqflite_common_ffi`) rather than mocks: they tap keys, type into the entry
sheet, and assert on the store.

`test/ui/overflow_test.dart` is a layout guard: it pumps every screen at 320,
360, 393 and 430 logical px in both themes with the app's real fonts loaded,
and fails if the render tree reports a `RenderFlex` overflow. It also asserts
the calculator's commit buttons keep their full accessibility labels when the
visible text is squeezed.

## Build the release APK

The release build is signed with the real upload key, not the debug key. The
keystore lives **outside** this repository at
`/home/ubuntu/projects/ledgercalc/my-upload-key.jks` (alias `upload`,
`CN=Sri Aravindan`); neither it nor its passwords are committed.

Pass the passwords in the environment — `android/app/build.gradle.kts` reads
`STORE_PASSWORD`, `KEY_PASSWORD`, `KEY_ALIAS` and `KEYSTORE_PATH`, and falls
back to `android/key.properties` (git-ignored) if those are unset:

```bash
export ANDROID_HOME=/home/ubuntu/android-sdk
export ANDROID_SDK_ROOT=/home/ubuntu/android-sdk
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64

STORE_PASSWORD=... KEY_PASSWORD=... KEY_ALIAS=upload \
KEYSTORE_PATH=/home/ubuntu/projects/ledgercalc/my-upload-key.jks \
flutter build apk --release
# -> build/app/outputs/flutter-apk/app-release.apk
```

Prove the signer is the upload key and not the debug key:

```bash
$ANDROID_HOME/build-tools/36.1.0/apksigner verify --verbose --print-certs \
  build/app/outputs/flutter-apk/app-release.apk
# Signer #1 certificate DN: CN=Sri Aravindan, OU=Studio, O=LedgerCalc, ...
# Verified using v1/v2/v3 scheme: true (v1 when checked with --min-sdk-version 23)
```

Prove the identity the installer checks:

```bash
$ANDROID_HOME/build-tools/36.1.0/aapt2 dump badging \
  build/app/outputs/flutter-apk/app-release.apk | head -3
# package: name='com.aistudio.ledgercalc.xmkzpl' versionCode='43' versionName='7.3.0'
# minSdkVersion:'24'  targetSdkVersion:'36'
```

`applicationId`, `minSdk` 24 and `targetSdk` 36 are fixed so the APK installs
over the 6.8/7.0 builds already on the owner's phone.

A Linux desktop bundle is also possible, and is what the screenshots below
were rendered from:

```bash
flutter build linux --release
```

## Screenshots

`tool/screens/goldens/` holds renders of every screen at 430x932, dark and
light, produced by Flutter's own rasteriser with the app's real fonts **and
the MaterialIcons font from the SDK**:

```bash
flutter test tool/screens/golden_screens_test.dart --update-goldens
```

They live outside `test/` on purpose: the ledger labels rows "Today" and
"Yesterday" from the wall clock, so the pixels legitimately change at midnight
and a golden assertion would fail daily for no reason. These are
proof-of-layout images, not assertions.

## Data model

SQLite, schema version **1** (`Db.schemaVersion`), created in
`lib/src/data/db.dart`. Five tables:

| Table | Holds |
| --- | --- |
| `ledger_group` | a named ledger (`id`, `name`, `color_hex`, `share_code`, `sort_order`) |
| `ledger_entry` | one typed entry: `type` (`income`/`expense`), `amount_cents > 0`, `category_id`, `note`, `expression`, `occurred_at`, `recurrence`, soft-delete via `deleted_at`, `sync_key` |
| `budget` | a per-category limit for a month (`limit_cents`, `month_key`) |
| `calc_tape` | calculator history (`expression`, `result_cents`, `at`) |
| `setting` | key/value app settings |

Money is an `int` of paise everywhere; no `double` holds a balance or a tape
result. The expression engine uses `BigDecimal` internally and rounds half-up
at the boundary, so `0.1 + 0.2` is exactly `0.30`.

## Sharing (optional)

Sharing uses the existing Supabase schema (`shared_folders`, `shared_members`,
`shared_entries`, `sync_events`). That schema is frozen, so:

- **Categories do not sync.** There is no column for them; a member who joins
  sees type, amount, note, expression and a fallback category.
- **Sync never blocks a write.** With no network the entry still saves
  locally.
- **Existing entries upload when you share.** Sharing pushes everything already
  in the ledger, not just entries written afterwards — otherwise a folder looked
  empty on the joining phone.
- **Pulling is explicit.** Settings → Sharing → **Pull new entries now** brings
  in what the other phone added. It is a button rather than a background
  service so the app never wakes up to a network call it did not ask for.

### Duplicate entries — fixed in 7.5.1

Sharing is now idempotent. Pressing **Share this ledger** again, renaming
yourself and re-sharing, adding an entry at the same moment as sharing, or
restoring a backup (which drops the per-entry server ids) adopts the existing
server row instead of uploading the entry again. Joining the same code twice
reopens the ledger already on the phone instead of adding a second copy. A pull
also collapses duplicate server rows left by earlier builds (same stable
`local_entry_id` and creator) into one row and removes the extra local copy.

### Owner duplicates — fixed in 7.3.0

A row pulled from the server used to get the local id `sh<folder>-<serverRowId>`,
while a row this device pushed kept its own uuid, so pulling a folder this device
owns brought its own entries back as a second copy. A pull now records which
local entry every server row belongs to (and the reverse), so an owner's pull
updates their own rows instead of duplicating them, and an edit or delete of a
pulled entry reaches the server row it came from. The test that was skipped with
that reason now runs and passes. Two faults fell out with it: a pull no longer
blanks the category on your own rows, and a pull no longer resurrects an entry
you deleted while offline.

### A backup keeps a shared ledger shared

The backup carries the link to each shared ledger's server folder (never the anon
key), so restoring onto a new phone brings the ledger back **still joined**:
"Pull new entries now" works and Share re-shows the same six-digit code instead
of creating a second folder. A backup made before 7.3.0 restores fine — as a
private ledger, which is what it was.

The URL and anon key are read from `--dart-define` and fall back to the public,
RLS-protected values the previous app shipped:

```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL=... \
  --dart-define=SUPABASE_ANON_KEY=...
```

Sharing needs the `INTERNET` permission, which `android/app/src/main/AndroidManifest.xml`
now declares. It is easy to lose: Flutter only adds it to the *debug* manifest by
default, so the 7.0.1 APK shipped with no network permission at all and every
share failed with "No internet connection" on a phone with perfect signal. Check
it after any manifest change:

```bash
aapt2 dump permissions build/app/outputs/flutter-apk/app-release.apk | grep INTERNET
```

## Exports

Settings → Your data, or the share icon in any ledger's header, writes a PDF
statement or a CSV. Files go to **Download/<folder>** (`ledgercalc` unless
renamed): the folder is created on first use, and its name is shown in Settings
and in the confirmation sheet, where it can be copied. On Android 10+ the save
goes through MediaStore, which is the supported route from API 29; on older
releases it uses the public Download folder behind the storage permission.

The confirmation sheet offers **Share now** (the system share sheet) or
**Done**, and always states the exact location. Exporting the same ledger twice
replaces the earlier file instead of leaving `statement (1).pdf` behind.

`test/data/export_test.dart` checks the folder, the file name, the RFC 4180
quoting and the exact decimal in the CSV; `tool/live_share_roundtrip.dart`
checks sharing against the real Supabase project by hand (it needs a network).

## Migrating from the previous version

Settings → **Import from old version** reads (never modifies) the old
database, once, guarded by a `legacy_import_v1` flag. Signed legacy amounts
become typed entries; the old "Not saved" / "Not completed" history rows are
counted as skipped rather than imported.

## Not verified

There is no Android device and no emulator on the machine this was built on
(no `/dev/kvm`), so:

- **Nothing here has run on a phone.** The APK builds, is correctly signed and
  correctly identified, but it has never been installed or launched on real
  hardware or an emulator.
- Screenshots come from Flutter's test rasteriser at 430x932, not from a
  device framebuffer.
- Behaviour under a real touch screen — gestures, haptics, the soft keyboard
  covering fields — is unverified.
- The Linux desktop build is the only target that has actually been launched.
