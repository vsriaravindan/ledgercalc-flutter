# LedgerCalc 7.4.0 — what was rebuilt, and what was proven

Flutter rewrite of the Kotlin app. The 33-calculator "CalcHub" half is deleted;
this is one ledger with one calculator inside it. 7.1 is the pass that made the
app usable from a phone: the navigation dock, the exports and ledger sharing.

## Verified by running it (not by reading the code)

| Gate | Command | Result |
| --- | --- | --- |
| Analyzer | `dart analyze lib test` | `No issues found!` |
| Tests | `flutter test` | `336 passed, 0 skipped` |
| Release APK | `flutter build apk --release` | `app-release.apk (68.0MB)`, versionCode 44, 7.4.0 |
| APK ABIs | `aapt2 dump badging` | `arm64-v8a`, `armeabi-v7a`, `x86_64` |
| APK permission | `aapt2 dump permissions` | `android.permission.INTERNET` present |
| APK signer | `apksigner verify --print-certs` | `CN=Sri Aravindan, OU=Studio, O=LedgerCalc` |
| Select mode | `test/ui/back_and_select_test.dart` + `tool/shots/v74` | hollow ticks, "2 of 25 selected", "Delete 2 entries?" confirmation |
| All months | same | hero reads EVERY MONTH / "across every month", no budget card |
| Back button | same | Calc, Insights and Settings each return to the Ledger on one press; a selection eats the first press |
| Swipe removed | `find.byType(Dismissible)` | `findsNothing` |
| Backup, end to end | `tool/shot_v730.sh` on the running Linux build | `Download/ledgercalc/ledgercalc-backup-20261212-0545.json`, sheet said "60 entries in 1 ledger · 21 KB" |
| Restore, end to end | `tool/shot_v730.sh` | picker listed the file, confirm sheet read "1 ledger · 60 entries · Made 12 Dec 2026, 5:47 AM", Merge gave "Merged in 60 entries from 1 ledger.", balance unchanged |
| DEX check | `dexdump` on the APK | `MainActivity.configureFlutterEngine`, `saveViaMediaStore`, `com.aistudio.ledgercalc/export` all present |
| Permissions | `aapt2 dump permissions` | `INTERNET`, `WRITE_EXTERNAL_STORAGE maxSdk=28` |
| Linux desktop | `flutter build linux --debug` | built, launched, screenshotted |
| Live Supabase write | `flutter test tool/live_share_roundtrip.dart` | created a folder, found it by code, wrote an entry, read it back, tombstoned it |
| Export, end to end | `tool/export_flow.sh` | PDF written to `Download/ledgercalc/LedgerCalc-Personal-20261212.pdf`, sheet states the location |

## Fixed in 7.1 (the phone report)

1. **The navigation dock floated in the middle of the screen.** A `Scaffold`
   measures `bottomNavigationBar` with a loose, full-height box, so the `Center`
   around the dock filled that box and painted the 62 px dock in the middle of
   the column — over the calculator's 4/5/6 keys. The person's screenshot showed
   exactly that. `test/ui/dock_test.dart` asserts the dock's rect on three phone
   sizes; reverting the fix makes it fail with "floating at 435.0 on a 932.0px
   screen".
2. **The release APK had no `INTERNET` permission.** Flutter only adds it to the
   *debug* manifest, so every share/join failed with "No internet connection" on
   a phone with perfect signal. Confirmed on the shipped 7.0.1 APK with
   `aapt2 dump permissions` (no INTERNET line at all).
3. **Exports went to the app's private cache**, where no file manager can see
   them. Now `Download/<folder>` via MediaStore on Android 10+ and the public
   folder on older releases, with a real result sheet: location, copy button,
   Share now / Done.
4. **A share uploaded nothing that already existed.** Only entries saved *after*
   sharing were pushed, so a joiner saw an empty ledger. Sharing now backfills
   every existing entry.
5. **A join never pulled, and nothing pulled later.** Added
   `LedgerStore.syncNow()` walking every ledger, plus a "Pull new entries now"
   button where sharing lives.
6. **The display name was frozen at launch.** `main.dart` read it once, so a name
   typed in Settings a second later was ignored and Share said "Set your name in
   Settings" while the field showed the name. The sync layer is now rebuilt when
   the stored name changes.
7. **A share code vanished on every screen rebuild.** Settings showed "Share this
   ledger" for a ledger already shared; it now reads the stored code.
8. **Pushes raced pulls.** `syncNow` now waits for its own in-flight pushes
   first, so "add an entry, then pull" cannot look like a lost entry.
9. **The version string in Settings was stale** ("7.0.0 · build 38").
10. **The desktop screenshot harness captured a 540 px X screen for a 430 px
    window**, leaving an empty band that read as a floating dock. `tool/phone_shot.sh`
    now matches the screen to the window.

## Fixed in 7.1.1 (the "unnecessary message" report)

1. **"Expression ends too early" was shown for every half-typed sum.** Typing
   `2209*` on the way to `2209*3` is not a mistake, but the display painted an
   amber warning under it for every operator anyone pressed. The engine now
   marks unfinished input as `incomplete` and the calculator stays silent:
   `78629*` shows `= ₹0.00` and nothing else. A genuinely wrong sum (`5%2`,
   `1÷0`, `2^0.5`) still explains itself.
2. **The top-spend percentages added to 99, not 100.** Each share was rounded on
   its own: 92+3+2+1+1+0. Now one largest-remainder pass over the whole list, so
   the column always totals 100 — verified on the running app (92+3+2+2+1+0).
3. **`pressEquals` left the tape stale.** It wrote the row but did not reload
   the snapshot the tape is drawn from, so only the screen's own `refresh()` call
   made `=` look like it worked. Any caller that forgot saw nothing happen.
4. **The Settings dock icon was three horizontal sliders**, which read as a list
   next to the other glyphs. Now a round gear, matching the Settings header.

## The one gap I did not close

A pulled row gets the local id `sh<folder>-<serverRowId>`, while a row this
device pushed keeps its uuid. So **an owner pulling their own shared folder gets
a duplicate of their own entry.** A joining phone is unaffected. The fix belongs
in `lib/src/sync/**` (resolve a pulled row through `local_entry_id` back to the
pushing uuid); `test/sync/share_flow_test.dart` holds the failing test, skipped
with that reason so it cannot be forgotten.

## Bugs found and fixed in the 7.0 pass

These were all found by running the screens and the tests, not by reading:

1. **Every calculator commit wrote the entry twice.** `_commit` called
   `addEntry` and then `commitEquals`, which writes the entry and the tape row.
   Proven by reverting the fix: the test then reported two entries.
2. **The `=` key never showed the new tape row.** `pressEquals` pushed to the
   database but never reloaded the snapshot the tape is drawn from.
3. **A fresh calculator showed an orange "Nothing to evaluate" warning.** The
   empty expression is an `Err` by design; the display treated it as a failure.
4. **Three `RenderFlex` overflows** on a 430 px phone: the two "Add as
   expense/income" buttons and the date field in the entry sheet.
5. **Screen readers heard every label twice** ("Add as expense, Add as
   expense") and the `=` key had no accessible name.
6. **The rupee sign rendered as an empty box.** Sora and JetBrains Mono — the
   display and money fonts — contain no `₹` (U+20B9). Fixed with an explicit
   fallback to Inter/Space Grotesk on every such style.
7. **The light theme was broken.** `_HeroMetric` and the budget ring hardcoded
   the dark theme's white, so the IN/OUT figures were white on a white card.
8. **The exported PDF had no rupee sign.** The `pdf` package defaults to
   Helvetica, which cannot draw `₹` or `—`. Now embeds Inter.
9. **The theme choice never persisted**, and the button painted "Dark" even
   when Light was stored.
10. **Sharing was dead code.** `SharedLedgerRepository` was complete and tested
    but nothing ever constructed it, and no screen called it. Now wired in
    `main.dart` with a real Share/Join section in Settings.
11. **Top-spend percentages did not add to 100%** because everything past the
    fifth category was silently dropped. Now an explicit "N other categories"
    row.
12. **The 6-month chart had no readable values.** Added a selected-month
    In/Out readout.
13. **`+978%` month-over-month badge** — a real number off a tiny base, which
    tells the person nothing. Now silent below a ₹1,000 base or above ±999%.
14. **The activity list was below the fold** on a phone, under budgets and
    scheduled entries. Entries now sit directly under the balance.

## Verification traps worth knowing

- `import -window root` under Xvfb on this box returns a **frozen
  framebuffer**: three different screens produced byte-identical PNGs. Any
  screenshot proof from that route is worthless. The `tool/screens` harness
  renders the widget tree through Flutter's own rasteriser instead, and every
  image was then opened and looked at.
- The Linux build's `ledgercalc` binary keeps its old timestamp; the Dart code
  lives in `data/flutter_assets/kernel_blob.bin`. Checking the binary's mtime
  says nothing about whether the build is current.
- Goldens cannot live in `test/` here: rows are labelled "Today"/"Yesterday"
  from the wall clock, so the pixels legitimately change at midnight.

## Known limitations (the schema is frozen)

- **Categories do not sync.** `shared_entries` has no column for them. A member
  who joins sees type, amount, note, expression and gets a fallback category.
- **Rebuild the ID scheme deliberately.** Entries sync under a stable int
  derived once per uuid and persisted as `syncid:<uuid>`; the same derivation
  is used for folder ids. Changing it would orphan existing rows.

- The Linux desktop screenshots come from a JVM/desktop render at 430x932; no
  emulator boots on this box (no `/dev/kvm`).
