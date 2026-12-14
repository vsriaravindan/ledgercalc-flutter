# LedgerCalc 7.5.0

Version `7.5.0+45` · package `com.aistudio.ledgercalc.xmkzpl` · minSdk 24, target 36

## What's new

**Add from messages.** A new SMS button beside **+ Add** on the ledger screen opens
a sheet listing real spending found in your messages. Pick a date range
(7 days / 30 days / 90 days / 1 year), tick the rows you want, watch the running
total, and nothing is written until you press **Add to ledger**.

The filter is built to leave out what is not spending:

- credit-card repayments — both "Repayment of Rs 1,000 received for the slice
  credit card" and "Rs 36,973 sent ... to CheQ Credit Card Repayment"
- statement summaries — "Statement is sent to vx***@gmail.com. Total of Rs
  50,326.55 or minimum of Rs 2,520 is due"
- bill reminders, OTPs, promotions, personal numbers, anything without a rupee
  amount, anything in two currencies

Every dead end says which it is: permission refused, no SMS provider on the
device, nothing in the range, or everything in range already in the ledger.

**Delete a ledger.** Each row in the ledger picker now has a delete icon. It asks
first — "Delete 'Trip'?" with the real entry count — and **Cancel** is the
focused button. Your only ledger cannot be deleted, and the row says why.

**Deleting a shared ledger takes its change notices with it.** Before this they
survived the delete and stayed in the unseen count, so the badge advertised
changes to a ledger that no longer existed and tapping one opened nothing.

## Verified against your real messages

The filter was run over all **3,265 messages** from the decoded backup, not over
test fixtures alone.

| Check | Result |
| --- | --- |
| Messages read | 3,265 |
| Spending/income candidates offered | 826 (570 out, 256 in) |
| Statement summaries offered as spending | **0** (was 9, ₹1,34,152.08) |
| Credit-card repayments offered as spending | **0** (was ₹36,973) |
| Genuine refund preserved as income | yes (₹762.41) |

Three defects were found and fixed in this pass, each with a test that was
watched failing when the fix was reverted:

1. Nine statement summaries were offered as purchases. The rule meant for
   "spent at Flipkart — pay now to avoid late fee" also rescued "Statement **is
   sent** to your email", because `sent` counted as proof money moved.
2. A ₹36,973 UPI transfer to "CheQ Credit Card Repayment" was offered as a
   purchase: every repayment pattern expected the word *before* the card name.
3. The first version of the statement guard also killed a genuine ₹762.41 Amazon
   refund. It is now scoped so a credit word keeps the message.

## Building and installing

```bash
flutter build apk --release     # signs with the upload key from android/key.properties
```

## Verification performed

- `flutter analyze` — clean (one pre-existing `info` in `tool/screens/golden_screens_test.dart`, not this release's code)
- `flutter test` — **396 passed**
- APK badging — `versionName='7.5.0'`, `versionCode='45'`, arm64-v8a + armeabi-v7a + x86_64
- `apksigner verify` — v2 and v3 true, one signer, `CN=Sri Aravindan, OU=Studio, O=LedgerCalc`
- New UI strings confirmed present inside `libapp.so` of the built APK
- Screenshots rendered from this code and read: SMS button in the header, the
  sheet with two rows ticked at −₹3,340.00, the picker with a delete per row,
  the confirmation, and the last-ledger state

## Not verified

**No device or emulator on the build machine.** Nothing here claims the app was
observed running on a phone. Every claim above is a test, a binary inspection or
a rendered screenshot.

Adding from messages needs the SMS permission on the phone. The sheet only
offers what it can parse: a real spend it does not recognise should be reported
with the message text so the pattern can be added.
