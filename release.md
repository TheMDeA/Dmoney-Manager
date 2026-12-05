## [3.0.8] - 2026-12-05

### Fixed
- Online sync no longer stops after every 200 rows during a large upload (initial sync, manual "Sync now", or after Reset sync data) — it now uploads all chunks in a single run while still updating live progress and resuming cleanly if interrupted.
