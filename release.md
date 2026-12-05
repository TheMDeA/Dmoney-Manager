## [3.0.7] - 2026-12-05

### Added
- Restore from Online Sync or Google Drive backup directly from the onboarding "Restore data" sheet on a new device.
- Optional toggle in Settings → Online sync to allow uploading receipt photos on mobile data (off by default, Wi-Fi only).

### Changed
- Online sync pulls all 14 tables concurrently for the first page, batch-loads pushed hashes per chunk, runs prefs + device heartbeat in parallel, counts pending outbox entries via SQL `COUNT(*)`, and fetches first-run previews in parallel — making idle and incremental syncs significantly faster.
- Online sync sign-in now shows the actual error detail if sign-in fails instead of a generic message, and guards against duplicate Supabase initialization on retry.
- Supabase's `set_server_updated_at()` trigger now skips bumping timestamps on no-op updates, avoiding unnecessary re-pulls on other devices.

### Fixed
- Google Drive automatic backups now properly update the existing cloud backup file instead of failing silently after the first run.
- Adding a new debt on the Debts screen no longer crashes while outstanding totals refresh.
- Online sync no longer spins every 2 seconds during a large initial upload when offline, paused, or waiting for Wi-Fi.
- Resetting online sync data now re-uploads receipt photos cleanly instead of leaving broken photo links on other devices.
- Editing the same record multiple times before syncing no longer triggers batch upload conflicts on Supabase.
- Balance privacy masking now hides amounts for currencies whose symbol comes after the number (such as EUR and VND).
- Restoring a backup onto another device no longer copies device-specific sync settings or leaves stale sync conflicts behind.
- PayLater repayment totals, credit-limit utilisation, and unrated installment rounding now match actual wallet balances, and toggling debt transaction recording no longer skews wallet balances after sync.
- Recurring rules that pass their end date now deactivate cleanly instead of re-syncing on every launch, and rules whose wallet was deleted are skipped.
- App update downloads now time out on stalled connections, verify full file size before caching, and avoid double-downloading when resume is ignored.
- Material You now falls back to the Lime accent instead of Flutter's default purple on devices without dynamic color.
