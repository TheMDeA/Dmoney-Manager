## [3.1.6] - 2026-12-09

### Added
- Configurable **Auto-lock timeout** setting under **Settings → Security** (when Password protection is enabled), letting you choose a background grace period before the PIN lock engages (`Immediately`, `30 seconds`, `1 minute`, `5 minutes`, `15 minutes`, or `30 minutes`; defaults to `Immediately`).
- Background timeout handling in `AppLockLifecycle` using both a background timer and wall-clock elapsed check on resume (including deep sleep and backwards clock-jump protection), with English & Indonesian translations and device-local backup scrubbing (`lockTimeoutSeconds`).
