# LedgerCalc 7.5.5

- **Repeating entries no longer double-post their first period.** Setting
  **Every week / Every month / Every year** on a new or existing entry makes
  that row the occurrence for the period its date falls in. Before this fix
  the next app launch posted an extra one-time copy dated the same period, so
  a ₹1 weekly entry showed as two ₹1 entries in its first week. The scheduler
  now treats the template's own row as that period's occurrence and records
  it as covered, while every later period still posts exactly one copy.
- Settings → About reports 7.5.5 · build 50.
