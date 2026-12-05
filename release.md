## [3.0.8] - 2026-12-05

### Fixed
- Online sync no longer stops after every 200 rows during a large upload (initial sync, manual "Sync now", or after Reset sync data) — it now uploads all chunks in a single run while still updating live progress and resuming cleanly if interrupted.
- Restoring from Online Sync during first-launch onboarding no longer halts partway through when the first account arrives — onboarding now stays pinned until 100% of tables finish downloading, retries transient network hiccups, resolves cross-page references, and displays live progress.
