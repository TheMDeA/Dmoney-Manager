## [3.1.5] - 2026-12-07

### Fixed
- Online sync push ordering: bulk outbox enqueues (`resetSyncAfterRestore`, `enqueueAllRowsForInitialPush`) now explicitly order parent rows before self-referencing children instead of following SQLite's `sync_id` index in alphabetical UUID order, and `SyncPushService.pushNow` globally sorts parent transfers and parent categories ahead of transfer-fee rows and subcategories across all 100-row batches and chunked cycles — eliminating intermittent `transactions_transfer_id_fkey` (`23503`) push failures and slow per-row fallback loops.

### Security
- Hardened Supabase SQL migrations (`0001`–`0004`): updated `public.set_server_updated_at()` with a fixed `search_path = ''` and no-op update guard, scoped all 16 table RLS policies and the `receipts` Storage policy `TO authenticated` using `(select auth.uid())`, revoked unused `anon` table privileges and direct `EXECUTE` on `public.rls_auto_enable()`, and configured a 10 MiB size cap + image MIME allowlist on the private `receipts` bucket.
