# SPEC v7.1 — LedgerCalc (Flutter tree): green gate, real release, honest README



## Goal in one sentence

Make `/home/ubuntu/projects/ledgercalc-flutter` pass its own test suite, produce a properly
signed release APK that installs over the existing LedgerCalc, and ship a README that tells the
truth about how to build it.

## This is the project

`/home/ubuntu/projects/ledgercalc-flutter` is the live tree. Its `CONTRACT.md` states it replaces
the Kotlin/Compose rebuild at `/home/ubuntu/projects/ledgercalc`, which is reference only.
Do not edit anything under `/home/ubuntu/projects/ledgercalc`, `ledgercalc-ui` or `ledgercalc-data`.

Application id must stay `com.aistudio.ledgercalc.xmkzpl` so the APK installs over v6.8/v7.0.

## Defect 1 — the gate is red (blocking)

`flutter test` today: **160 pass, 9 fail**, all in `test/ui/ledger_ui_test.dart`:

```
calculator tapping keys builds an expression and shows a live result
calculator an incomplete expression is an error, not a silent number
calculator commit writes exactly one entry and one tape row
calculator equals pushes the tape, writes no ledger entry, and continues from the result
calculator undo restores the previous expression and clears the error state
accessibility calculator keys expose semantic labels
entry sheet rejects an empty amount instead of writing a zero entry
entry sheet switching to Money in records income
ledger screen shows entries and the month totals
```

Root cause, confirmed by me on the unmodified tree:

```
A RenderFlex overflowed by 73 pixels on the right.
Row Row: lib/src/ui/components/buttons.dart:71:20
constraints: BoxConstraints(0.0<=w<=150.0, 0.0<=h<=44.0)
```

`Btn3` puts `icon + 8px gap + Text(label)` in a `Row(mainAxisSize: min)` inside a `Container` with
`EdgeInsets.symmetric(horizontal: 20)`, and callers wrap it in `Expanded`. With a long label
("Add as expense", "Add as income") at phone width (430 logical px, and worse at 320) the label
cannot shrink, so the Row overflows and every test that pumps one of those screens fails.

This is a real layout bug, not a test artifact: on a 5-inch phone those two buttons render
clipped. Fix the component, not the tests.

Required behaviour:
- No overflow at 320, 360, 393, 430 logical px wide, in both light and dark, with and without icon.
- Long labels either fit, ellipsize, or the button degrades to icon-only; pick one and apply it
  consistently. Do not introduce a second button widget.
- Tapping and semantics unchanged: `Semantics(button: true, label: ...)` must still expose the
  full label even when the visible text ellipsizes.

## Defect 2 — README is Flutter boilerplate

`README.md` still says "A new Flutter project." Replace it with: what the app is (offline ledger
with a calculator at its centre; money in integer paise; no account, no cloud), the features that
actually exist in `lib/src/ui/screens/`, exact build/test/run commands with the JDK 17 /
ANDROID_HOME / Flutter 3.50.2 requirements, the signing steps, the data model and schema version,
and a "not verified" line naming what has never run on a device.

Feature list must be derived from the code. If a screen exists but is a stub, say so or do not
list it.

## Defect 3 — release APK is signed with the debug key

`android/app/build.gradle.kts` has `signingConfig = signingConfigs.getByName("debug")` on the
release build. The real upload keystore for this application id is
`/home/ubuntu/projects/ledgercalc/my-upload-key.jks` (alias `upload`). Read the passwords from
environment variables and never commit them; copy the keystore into `android/` only if that is
git-ignored, otherwise leave it where it is and point `storeFile` at it.

Verified with `apksigner verify --print-certs`: the signer must be the upload key, not
`CN=Android Debug`.

## Acceptance — all must hold, with real output in your report

1. `flutter analyze` → `No issues found!`
2. `flutter test` → 0 failures. Total count stated as a number.
3. `flutter test` again with `TZ=Asia/Kolkata` → same count, 0 failures.
4. `flutter build apk --release` → exit 0; report the APK path and size.
5. `apksigner verify --verbose --print-certs` on that APK → v1/v2/v3 as configured, signer is the
   upload key, and `aapt2 dump badging` shows `com.aistudio.ledgercalc.xmkzpl` with
   versionName 7.0.0.
6. A test that would have caught Defect 1: add one that asserts no overflow at 320 logical px
   (fail the test on a `FlutterError` from the render tree, e.g. by registering a
   `FlutterError.onError` collector or `tester.takeException()` after pumping). Prove it by
   reverting your fix and watching it go red; paste the red output in your report.
7. README rewritten, every command in it executed by you at least once.
8. Screenshots: at least the calculator, ledger list, entry sheet and settings, rendered from the
   real widgets. If golden tests are the only way to produce a PNG on this box, add them under
   `test/ui/` guarded so they only write files when a flag is set. State plainly how each image
   was produced.

## Do not

- Do not change `pubspec.yaml`'s package name, `android/app/build.gradle.kts`'s applicationId,
  minSdk 24 or targetSdk 36.
- Do not touch `lib/src/domain/**`, `lib/src/data/**`, `lib/src/sync/**` or `lib/src/state/**`
  except where a test failure proves a code defect there — if that happens, stop and tell me
  instead of editing across the contract line.
- Do not reformat files you did not otherwise change.
- Do not add dependencies.
- Do not claim anything works on a phone. There is no device and no emulator (no /dev/kvm).

## Report

File by file what changed, the exact command for each gate and its real output, the revert proof
for Defect 1, the APK path and size, and anything in this spec that was wrong.
