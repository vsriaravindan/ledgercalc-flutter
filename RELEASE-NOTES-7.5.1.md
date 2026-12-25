# LedgerCalc 7.5.1

Three fixes on top of 7.5.0:

- **Alerts stay until you delete them.** The alert symbol in the ledger header
  no longer disappears when you open the list. Each alert has a delete control,
  and **Clear all** removes the rest; the symbol goes only when no alerts remain.
- **Rename a ledger from the picker.** Every ledger row in the picker now shows a
  pencil next to the delete icon. It opens a Rename dialog and refreshes the open
  ledger and the picker straight away.
- **No more doubled entries on a shared ledger.** Pushing an entry is idempotent
  and serialised per entry: re-sharing, sharing right after adding, restoring a
  backup and re-sharing, or joining the same code twice can no longer upload or
  create a second copy. Existing duplicates on the server pull as one row and the
  old extra local copy is cleaned up.

Verified: `flutter analyze` has no errors (one pre-existing info in
`tool/screens/golden_screens_test.dart`), `flutter test` passes 404 tests.
