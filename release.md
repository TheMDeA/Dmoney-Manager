## [3.1.4] - 2026-12-07

### Security
- Upgraded PIN hashing to salted 60,000-iteration PBKDF2-HMAC-SHA256 with constant-time verification and automatic upgrade for legacy SHA-256 hashes.
- App lock now re-locks automatically when backgrounded (`AppLifecycleState.paused`) and renders as a non-dismissible overlay so navigation state is preserved.
- Hardened local backup/restore: scrubbed device-local preferences from exported backups, streamed ZIP encode/extract in background isolates with zip-slip, symlink, and 512 MB cap protections, and parameterized restore SQL statements.

### Changed
- Stats screen "This month" quick-jump button now uses the shared header pill (`HeaderPillButton`) matching Calendar's "Today" pill, and the month selector now uses `MonthSelector` with month/year picker support.
- Completed light-mode adaptive color migration across all feature screens and widgets (`context.income`, `context.expense`, `context.warning`, `context.accent`, and adaptive violet), keeping the dark-styled onboarding screen intact.
- Split `app_database.dart` into modular Drift `part` files and added 6 non-unique SQLite indexes plus WAL journaling on open (no table/column schema changes; `schemaVersion` remains 20).

### Fixed
- Sync reliability: cursor-based keyset pagination (`pullKeyset`), strictly serialized `SyncOrchestrator.runExclusive`, atomic receipt photo downloads (`.tmp` + rename), and accurate offline/online startup detection.
- Backup, Drive & Update reliability: guaranteed temp SQLite snapshot cleanup, streamed Google Drive resumable uploads, preserved active `.apk.part` downloads during cache cleanup, and deferred update-check timestamps until checks succeed.
- Data & domain accuracy: transactional `deleteWallet` checks, per-month budget merging on category deletion, orphan receipt file cleanup, dead-letter cleanup on transaction delete, subcategory-to-parent suggestion rollup, shared OCR recognizer + dotted-date filtering + merchant name fixes, subscription staleness cutoff, anchor-day preservation for monthly recurring dates, full-month budget alert checks with old key pruning, and dynamic currency headers in CSV/Excel exports.
- Reduced UI flicker by memoizing inline database streams across AppShell, AI Insight Card, Transactions, Photo Viewer, Structure, and Calendar, and narrowed startup date-locale initialization to supported locales.
