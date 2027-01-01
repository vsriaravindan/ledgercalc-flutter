# LedgerCalc 7.5.11

- **Join with code next to every share action.**
  - On a private ledger's share sheet, **Join with code** now sits beside
    **Share ledger**.
  - On a shared ledger's share sheet, **Join with code** sits beside
    **Pull entries** (Pull new entries now).
  - The ledger picker already has **Join with code** beside **New ledger**.
  - Joining from any share sheet opens the six-digit prompt; on success the
    joined ledger becomes the open one and the sheet closes onto its entries.
- Fixed the join prompt's text controller being disposed while the dialog was
  still animating closed (a real crash window on tapping Join).
- Settings → About reports 7.5.11 · build 56.
