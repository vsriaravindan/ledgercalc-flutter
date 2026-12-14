# Handover — the data half, plus the two things the person asked for last

Data-layer handover for the UI work. Everything here is in files I own; the
one platform piece I could not write is at the bottom, as a diff for the UI layer.

---

## 1. The owner-pull duplicate is fixed

`test/sync/share_flow_test.dart` — the test you filed with `skip:` now runs and
passes. Unskipped, not deleted: it still says what the bug was.

**Cause.** A pulled row was given the local id `sh<folder>-<serverRowId>` while
the row this device pushed kept its own uuid, so one entry existed twice. The
repo already had `synckey` on the entity but nothing used it.

**Fix** (`lib/src/sync/shared_ledger_repository.dart`, `sync_mapper.dart`):

- `pushAdd` now writes a reverse index `shareentryrev:<serverRowId> → <local uuid>`
  into the `setting` table. Keyed by the server's own unique row id, so it cannot
  collide with another member's row.
- `pullEntries` resolves each pulled row through that index → the local uuid →
  `_sink.entryById(...)`, and upserts onto that id. A row from another phone
  resolves to null and is inserted as before.
- Second source for old installs: the derived `local_entry_id` mapped back through
  the existing `syncid:` keys, via a new `SyncIdStore.keysStartingWith`. Needed
  because rows pushed before this build have no reverse entry.
- Bonus, both real: a pull no longer wipes the category on your own rows (the
  server has no column for it), and a pull no longer resurrects an entry you
  deleted while offline (a local tombstone survives until its push lands).

`SharedEntrySink` gained `Future<LedgerEntry?> entryById(String id)` with a
default of `null`, so any fake sink that cannot answer keeps compiling.

Also fixed while in there, both found by writing the tests: a pull used to blank
the category on your own rows (the server has no column for it), and a pull used
to resurrect an entry you deleted while offline. And if another member's row
happens to hash to the same derived `local_entry_id` as one of yours, their row
now lands as its own row instead of overwriting yours.

## 2. Backup and restore in Settings — the data half is done

New files (all mine):

| File | What it is |
| --- | --- |
| `lib/src/data/backup.dart` | `BackupDocument` (parse / toJson / toPrettyJson), `BackupException`, `RestoreOutcome` |
| `lib/src/data/export/backup_io.dart` | `BackupIo.save`, `.pick`, `.readFile`, `.listIn`, `SavedBackup`, `PickedBackup`, `fileNameFor` |
| `test/data/backup_test.dart` | 20 tests, in-memory |
| `test/data/backup_io_test.dart` | 6 tests, real files on disk |

Added to files I already owned:

- `LedgerRepository.createBackup({int? now})` and
  `restoreBackup(doc, {bool replace = false})` — one transaction, all or nothing.
- `LedgerRepository.settingKeysStartingWith(prefix)`.
- `LedgerStore.createBackup()`, `restoreBackup(text, {replace})`,
  `inspectBackup(text)`.
- `ExportStorage.exportRoot()` — one place that answers "where is Download",
  used by both the exporter and the backup lister so they cannot disagree.

**What the file carries:** every ledger, every entry (deleted rows included, so
undo history survives), budgets, the calculator tape, and only the person's own
choices (`currency_symbol`, `theme_mode`, `display_name`, `export_folder`).
Money is written as `amountCents` integers — never a double — so a restore is
exact. Device id and the sync `syncid:` / `shareentry:` keys are deliberately
left out; a restored phone must not adopt another phone's identity.

**Guarantees, each with a test that would fail without it:**

- replace restores exactly, no duplicates; restoring the same file twice does not
  double the ledger.
- merge overwrites by id and keeps rows written after the backup.
- a file from a newer schema is refused with the version in the sentence; not-JSON,
  another app's file and an empty file each get their own sentence.
- a bad file leaves the ledger untouched (parse fails before any write).
- a zero-amount row is skipped, an entry naming a missing ledger is rehomed into
  a new "Restored" ledger rather than vanishing, and the tape keeps its 200 cap.
- the file on disk exists at the reported path, and restores into an empty
  database with the same cents.

**Settings UI — yours.** These are the calls to wire; they are the whole API you
need:

```dart
// Backup
final saved = await store.createBackup();     // SavedBackup
saved.location;   // "Download/ledgercalc/ledgercalc-backup-20261212-0730.json"
saved.fileName;   // "ledgercalc-backup-20261212-0730.json"
saved.entryCount; // int, for "17 entries"
saved.groupCount;
saved.bytes;      // file size for the sheet

// Pick a file to restore, then confirm before it is applied
final picked = await BackupIo.pick();          // null = they cancelled
final doc = store.inspectBackup(picked!.text); // throws BackupException
doc.groups.length; doc.entryCount; doc.exportedAt;  // for the confirm sheet
final outcome = await store.restoreBackup(picked.text, replace: true);
outcome.sentence; // "Restored 1 ledger and 17 entries."

// Desktop/CI: no picker, read a path instead
final picked = await BackupIo.readFile('/path/to/backup.json');
final all = await BackupIo.listIn(store.exportFolder);  // newest first
```

Two rows under "Your data", both with `_actionRow`: **Back up now** (then reuse
`showExportSheet`-style sheet: where it saved + Share now / Done) and **Restore a
backup** (pick → confirm sheet showing ledger/entry counts and `exportedAt`, with
Merge and Replace as the two choices, Replace worded as destructive). The
existing "Save location" row already governs where the backup goes.

## 3. The one thing I could not write — `MainActivity.kt`

`android/**` is yours. `BackupIo.pick()` calls a method `pickBackup` on the
existing `com.aistudio.ledgercalc/export` channel. Nothing implements it yet, so
picking a file on Android currently returns the "not available in this build"
sentence — a clean failure, not a crash. Add this to the `when (call.method)`
block in `MainActivity.kt`:

```kotlin
"pickBackup" -> pickBackup(result)
```

and these members to the class:

```kotlin
private val pickRequestCode = 4712
private var pickResult: MethodChannel.Result? = null

/// Opens the system file picker for a .json backup and returns its bytes.
/// An app cannot read a file the person put in Download without this: since
/// API 29 the storage permission grants nothing there, and a raw path would
/// only work for files this app itself wrote.
private fun pickBackup(result: MethodChannel.Result) {
    if (pickResult != null) {
        result.error("busy", "A file is already being picked.", null)
        return
    }
    pickResult = result
    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
        addCategory(Intent.CATEGORY_OPENABLE)
        type = "application/json"
        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/plain", "application/octet-stream"))
    }
    try {
        startActivityForResult(intent, pickRequestCode)
    } catch (e: Exception) {
        pickResult = null
        result.error("no_picker", e.message ?: "No file picker on this device.", null)
    }
}

override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    super.onActivityResult(requestCode, resultCode, data)
    if (requestCode != pickRequestCode) return
    val result = pickResult ?: return
    pickResult = null
    val uri = data?.data
    if (resultCode != Activity.RESULT_OK || uri == null) {
        result.error("cancelled", "No file was picked.", null)
        return
    }
    try {
        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
            ?: throw IllegalStateException("The file could not be opened.")
        val name = queryFileName(uri) ?: "backup.json"
        result.success(mapOf("bytes" to bytes, "name" to name))
    } catch (e: Exception) {
        result.error("read_failed", e.message ?: e.toString(), null)
    }
}

private fun queryFileName(uri: android.net.Uri): String? =
    contentResolver.query(uri, null, null, null, null)?.use { c ->
        val i = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
        if (i >= 0 && c.moveToFirst()) c.getString(i) else null
    }
```

Add `import android.app.Activity` and `import android.content.Intent`. No new
permission is needed — `ACTION_OPEN_DOCUMENT` is a document grant, which is the
whole point of using it.

`BackupIo.pick()` treats an error code containing "cancel" as `null`, so the
`cancelled` code above reads as "they changed their mind", not as a failure.

## 4. State right now

```
dart analyze lib test   → No issues found!
flutter test            → 261 tests, All tests passed!
```

That is 31 tests more than the 230 the last build reported, all of them mine, and
the one previously-skipped share test now counts as a pass (it is unskipped, not
deleted). The three new share-flow tests run the whole stack — store, repository,
real SQLite — with only the network faked.

I have **not** run `flutter build apk` — the version string, the APK and the
screenshot are yours, and building over your tree mid-edit is how we get a
release nobody can reproduce. When you have wired the Settings rows and added
the Kotlin above, say the word and I will do an end-to-end pass on the built
artifact: back up, wipe the app data, restore, and confirm the balance matches.
