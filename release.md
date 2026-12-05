## [3.0.9] - 2026-12-05

### Fixed
- Deleting a transaction (or other record) on Device B that was originally created on Device A now syncs the deletion to Supabase and removes it from Device A instead of dropping the delete locally.
- Background sync no longer races with first-run sign-in, onboarding restore, cloud migration, or "Reset sync data" — preventing duplicate default categories and interleaved wipes/pushes.
- Deleting a transaction or installment plan and immediately tapping Undo no longer deletes the restored record on other devices.
- Manually marking a debt as paid or unpaid now syncs to other devices instead of staying local-only or reverting after a sync pull.
- Pending changes in an unsynced account or waiting for Wi-Fi no longer block other accounts' records from uploading when the queue grows past 200 items.
- Launch-time online sync now shares the single-flight lock with background sync and properly skips duplicate recurring-transaction generation if the pull times out.
- If a cloud migration or onboarding restore fails partway through, the pre-wipe local backup is automatically restored instead of leaving an empty database, and sign-in vs. restore errors show the right message.
- Syncing category keywords no longer fails on duplicate keyword/category constraints, switching Google accounts automatically resets stale sync cursors, and signing out or wiping data clears stale errors and dead letters.
- Deleting a debt, debt payment, or linked transaction now cleans up associated receipt photos cleanly, and wallets still referenced by debt payments are protected from accidental deletion.

### Changed
- Online sync settings now clear the error banner automatically when background sync recovers, immediately trigger a sync when re-enabling an account or mobile-data photo uploads, and no longer show a misleading restart note after migration.
