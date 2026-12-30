# LedgerCalc 7.5.8

- **Stop sharing is now a real action.** Open a shared ledger's **Shared** chip
  → **Stop sharing** → confirm. The ledger becomes **Private** on this phone
  and keeps all its entries; sharing it again later starts a fresh folder and
  code.
  - **If you own the share** (you created the code): the six-digit code is
    retired so nobody new can join, every member is deactivated, and their
    phones notice on the next sync, detach, and keep their own copies.
  - **If you joined someone's ledger:** only you leave — the owner and other
    members keep sharing, and your entries stay here as a private copy.
- **Clean detach, no hidden re-uploads.** Stopping removes the folder/code
  mapping and this ledger's per-entry server mappings, so later writes never
  reach the retired folder, and re-sharing uploads everything into the new one.
- Stopping while offline fails safely and changes nothing, so you can retry.
- Settings → About reports 7.5.8 · build 53.
