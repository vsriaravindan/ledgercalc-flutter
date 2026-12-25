# LedgerCalc 7.5.3

- **Ledger picker handles many ledgers.** The picker sheet now opens full-height
  (`isScrollControlled`), caps itself to 86% of the screen, scrolls the ledger
  list inside that cap, and keeps **New ledger** pinned above the system
  navigation bar. With six or more ledgers the button used to be pushed
  completely off the bottom of the sheet and disappear.
- Added a 360×760 regression test with 12 ledgers that checks the New ledger
  button stays fully on screen while the list scrolls.
