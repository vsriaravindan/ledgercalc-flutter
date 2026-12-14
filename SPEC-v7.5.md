# LedgerCalc 7.5 — spec

Two features, from the owner's own words:

1. *"add a new feature in ledger app where an option in the ledger page to add from messages option
   and our algo should be used to filter to avoid cc repayment and show actual trx from messages
   mainly upi (as most actual spending is upi)"*
2. *"when switch to another ledger there is no option to delete any ledger folder as a whole — bring
   like if user click delete it should ask for confirmation"*

Repo: `/home/ubuntu/projects/ledgercalc-flutter` — currently **7.4.0+44**, released 08:02 today.
Flutter 3.50.2. No git repository in this tree; do not try to commit.

---

## What exists today (measured, not assumed)

- **The app cannot read SMS at all.** `AndroidManifest.xml` declares INTERNET and the two storage
  permissions only — no `READ_SMS`, no `RECEIVE_SMS`. There is no `MethodChannel` outside
  `MainActivity.kt`, no SMS bridge in Dart, and no messages table.
- Entry point: `lib/src/ui/screens/ledger_screen.dart`. The ledger picker is the sheet at
  **~line 1848**: a `ListTile` per group, `onTap` → `selectGroup`, plus an add-name row.
  **It has no delete.** `store.deleteGroup(id)` and `repo.deleteGroup(id)` already exist and are
  working code — the only thing missing is the UI and the confirmation.
- Schema: `ledger_group`, `ledger_entry`, `budget`, `calc_tape`, `setting`. Entries carry
  `type` (income/expense), `amount_cents`, `category_id`, `note`, `expression`, `occurred_at`,
  `deleted_at` (soft delete), `sync_key`.

---

## Feature A — "Add from messages"

A button on the ledger screen that opens a review list of recent spending pulled from the phone's
SMS, pre-filtered by the algorithm so only real spending appears. The owner picks rows, and they
become entries in the active ledger.

### A1. Reading the phone's SMS (the data layer)

A thin Kotlin method channel, same shape as `MainActivity.kt` already uses:

- `READ_SMS` in the manifest, requested at runtime only when the owner taps the button. Never on
  launch. If declined, the sheet explains plainly and offers nothing else — do not route around it.
- Read the inbox via `Telephony.Sms.Inbox.CONTENT_URI`, newest first, bounded (a few hundred rows,
  a date window the caller passes). Columns: address, body, date.
- Return body + sender + timestamp. **No parsing in Kotlin** — Kotlin is transport only; the
  filtering lives in Dart so it is unit-testable without a device.
- Handle: permission not granted, no SMS provider on the device (tablets/emulators), and a
  read that returns nothing. Each is a distinct outcome string, not a silent empty list.

### A2. The filter — port SMSGrid's money rules (the data layer)

SMSGrid at `/home/ubuntu/projects/smsgrid-app` has the mature version of exactly this, already
tested against the owner's 3,265 real messages. **Port it; do not reinvent it.**

From `lib/src/core/money.dart` and `lib/src/core/rules.dart` there:

- **Sender identity**: only a bank/brand DLT header (`XX-BRAND-T`/`-S`) or a sender carrying a
  structural marker can be money. A personal number is never money.
- **A payment to a card is not spending.** This is the owner's explicit requirement — "avoid cc
  repayment". `cash_flow = 0` rows, card bill payments, and "Repayment of Rs X received for the
  ... credit card" must be excluded from the spending list.
- **A bill reminder is not a purchase**: payable phrase without a completed-movement verb.
- **Two currencies with no `|`** → refuse. **Amount above ₹10 crore** → refuse.
- **UPI is the main case.** The owner says most real spending is UPI, so the UPI shapes must work:
  `Sent Rs.X from A/c ... to <vpa/merchant>`, `Rs X debited ... to VPA x@y`,
  `INR X spent ... at <merchant>`, `Paid Rs X to <merchant>`. Merchant/beneficiary becomes the note;
  the UPI handle becomes the note when there is no name.
- Balance lines, limits, due amounts are **not** the amount moved — reuse the existing extraction.

Deliver this as a **pure Dart module** with its own tests, one test per real shape, drawn verbatim
from `/home/ubuntu/projects/smsgrid-data/payload.json`. Do not copy the file wholesale — SMSGrid's
module carries card-fold machinery this app does not need. Take the parsing rules and the sender
guard only.

### A3. The review sheet (the UI layer)

- A button on the ledger screen: **"Add from messages"**.
- Opens a sheet: date range (default last 30 days), and a list of candidate rows showing
  merchant/beneficiary, amount, date, and which account it came from.
- Each row selectable; a running total of what will be added; **nothing is written until the owner
  confirms**.
- Already-added rows must not appear again — dedupe on (sender, occurred_at, amount) against
  existing entries, and mark the SMS's message id on the entry (`source_message_id`) so a re-open
  never offers it twice.
- Empty state, permission-denied state, and a "nothing found in this range" state, each with one
  honest sentence.
- Entries land as `expense` by default; a row that is clearly income (a credit) lands as `income`.

---

## Feature B — Delete a ledger (the UI layer)

In the ledger picker sheet (`ledger_screen.dart` ~1848):

- A delete affordance per ledger — a trailing icon on each row, or long-press. Pick one and be
  consistent; do not do both.
- Tapping it opens a confirmation that **names the ledger and its entry count**, e.g.
  *"Delete 'Personal' and its 214 entries? This cannot be undone."*
- The destructive button is visually distinct (the existing danger styling) and is **not** the
  default-focused action.
- Cancel leaves everything untouched.
- Deleting the **active** ledger must fall back to another ledger, or to the all-ledgers view, and
  must not leave a screen pointing at a group that no longer exists.
- **The last remaining ledger cannot be deleted** — either disable the affordance with a one-line
  reason, or refuse with a clear message. An app with zero ledgers has no screen to show.
- `deleteGroup` already cascades in the repository; verify that it removes entries and budgets and
  does not orphan them. If it does not, that is the data layer's half.

---

## Hard rules

- **No device and no emulator on this machine.** Never claim anything runs on a phone. Prove with
  widget tests, unit tests and the built APK's merged manifest (`aapt2 dump badging` shows
  `READ_SMS`).
- `flutter analyze` clean, `flutter test` green, report the count.
- Any new test that could pass with its fix reverted is not a test. Prove the important ones by
  reverting.
- Do not bump the version or build a release; I do that after verification.
- Do not touch `lib/src/domain/money.dart`'s expression engine or the calculator.

## Ownership

**the data layer** — A1 (Kotlin channel + manifest), A2 (the pure Dart filter module and its tests),
and verifying `deleteGroup`'s cascade.
**the UI layer** — A3 (the review sheet and button) and B (delete UI in the picker).

Both write in the same tree. the data layer owns `lib/src/data/sms_*.dart`,
`lib/src/domain/sms_*.dart`, `android/`. the UI layer owns `lib/src/ui/screens/` and
`lib/src/state/`. Neither edits the other's files.
