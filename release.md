## [3.2.0] - 2026-12-18

### Security
- **Automatic End-to-End Encrypted Supabase Sync**: all 14 synced financial tables and receipt photos are now automatically encrypted client-side with **AES-256-GCM** (with per-write random 96-bit nonces and AAD bound to `owner_id`, table, and `sync_id` / Storage object key) before leaving the device, using hardware-accelerated `cryptography_flutter` on Android/iOS.
- **Zero-friction split-trust key management**: the 256-bit Data Encryption Key (DEK) is stored in Google Drive's hidden `appDataFolder` (`dmoney-sync-key.json`) — never in Supabase — and cached locally in OS secure storage (`flutter_secure_storage`) for silent offline/background syncs, with automatic race resolution across devices and local key cache cleanup on sign-out or account switch.

### Changed
- **Unified encrypted Supabase schema**: replaced the 4 legacy SQL migrations with a single hardened `supabase/migrations/0001_init.sql` containing `sync_records`, `devices`, `sync_prefs`, and the `receipts` Storage bucket restricted to `application/octet-stream` (10 MiB max).
