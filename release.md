## [3.0.6] - 2026-12-05

### Fixed
- Receipt photos now upload, download, and delete properly during online sync instead of being rejected by Supabase Storage permissions.
- Deleting records now reliably syncs to Supabase and other devices instead of failing on required columns and getting dropped.
- Resetting online sync data from Settings no longer fails when clearing the server copy.
- Setting up a new device from an existing cloud account no longer re-uploads the entire library on the next sync.
- Large restores and initial syncs now always upload parent records (accounts, wallets, categories, debts) before transactions, preventing foreign-key errors.
- Expired sessions and permission errors from Supabase are now recognised immediately so the app prompts you to sign in again instead of retrying every row.
- A transient Supabase startup failure no longer blocks signing in later without restarting the app.
