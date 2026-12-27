## [3.2.6] - 2026-12-27

### Performance & Online Sync
- **Single-query unified incremental pull (14 → 1 HTTP calls)**: incremental sync now fetches all changed rows across all 14 tables from `sync_records` in a single keyset-paginated request backed by a new composite index `(owner_id, server_updated_at, table_name, sync_id)`, then applies them locally in parent-before-child order.
- **Eliminated N+1 `fetchRow` + decrypt round-trips on deletes**: `UPDATE`-based tombstones on `sync_records` no longer fetch and decrypt each deleted row before tombstoning.
- **Zero wasted SQLite scans on idle pulls**: `PullReferenceMaps` and `SyncReferenceMaps` are now lazy-loaded only when the server returns rows, and per-table cursors are read in a single query (`allPullCursors`).
- **Eliminated cold-launch double-pull**: when the startup `pullOnly()` finishes cleanly, `SyncTriggerService.start()` skips the redundant immediate pull while still pushing local/recurring changes, syncing prefs, and sending the heartbeat.
- **Parallel AES-256-GCM batching & in-memory photo uploads**: row encryption/decryption runs in bounded concurrent batches of 24 with a pre-resolved batch key, and encrypted receipt photos upload directly from memory via `uploadBinary` without writing a temp file to disk.
- **Push & StatsScreen polish**: batched outbox acks per chunk, replaced $O(n^2)$ upsert deduplication with an $O(1)$ map, cached `SyncOrchestrator.remote`, and separated account-scoped streams in `StatsScreen` so changing dates no longer re-scans categories, wallets, 12-month rollups, or the full-table yearly summary.
