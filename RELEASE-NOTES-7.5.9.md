# LedgerCalc 7.5.9

- **Stop sharing works on the live server now.** The deployed Supabase project
  does not grant the app's key permission to update `shared_members`
  (`permission denied for table shared_members`), so 7.5.8's deactivate-members
  step was refused with "Not allowed — the share key was refused." — after it
  had already rotated the code. Stop sharing now uses only operations the
  server allows:
  - **Owner:** closing the share rotates the six-digit code on the folder
    (UPDATE on `shared_folders` is allowed), so the old code no longer opens
    the ledger. The owner's phone then detaches locally and the ledger becomes
    Private.
  - **Linked phones (7.5.9+):** on the next pull or push they compare the
    folder's current code with the one they joined with. A mismatch means the
    owner stopped sharing: they detach, stop syncing (no later writes reach
    the retired folder), keep their entries as a Private ledger, and the share
    chip turns Private. Phones still on an older version need the 7.5.9 update
    to detect it.
  - **A member who taps Stop sharing:** this phone detaches and stops sending
    and receiving immediately; the owner and other members keep sharing.
- **Owner phones pick up a rotated code.** If a previous stop-sharing attempt
  rotated the server code without detaching, the next sync updates the code
  shown in the share sheet (and the code local members compare against) so no
  retired code is ever displayed.
- Offline Stop sharing still fails safely and changes nothing.
- Settings → About reports 7.5.9 · build 54.
