# LedgerCalc 7.5.2

Layout fixes from the 360×760 phone inspection:

- **Entry sheet clears the system navigation bar.** The Add expense / Add income
  footer now adds the bottom safe area, so the button is fully visible and
  tappable with the keyboard closed.
- **Ledger picker clears the system navigation bar.** The New ledger button is
  no longer cut in half on a 360×760 phone.
- **Calc commit row fits without scrolling.** The keypad uses 52 dp keys and
  tighter row gaps, bringing Add as expense / Add as income above the dock on a
  360×760 screen. The commit labels use a 13 dp visible size so "Add as expense"
  no longer truncates to "Add as expe…"; accessibility labels are unchanged.
- Regression tests added in `test/ui/layout_fixes_test.dart`.

Builds on 7.5.1's alert persistence, rename-in-picker and duplicate-entry fixes.
