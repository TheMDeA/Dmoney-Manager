## [3.1.3] - 2026-12-06

### Added
- Interactive Stats: one-tap "This month" quick-jump chip when viewing other months, and double-tap on spending breakdown rows to jump straight to that category's transactions (or Structure breakdown for "Other").
- Transfer detail view now displays the transfer Fee row whenever a fee was recorded on the transfer.
- Active account filter banner (`ActiveAccountBanner`) now appears on Stats, Structure, Budgets, and Budget Detail screens whenever an account filter is active.
- Tapping the active bottom navigation tab now scrolls to the top on all 6 tabs (added Wallets, Stats, and Budgets).

### Changed
- Wallets pull-to-refresh now runs a real Online Sync cycle when signed in instead of a local delay.
- Wallets hides the account filter chip row when only a single account exists, keeping the layout cleaner.

### Fixed
- Glass cards (`GlassCard`) now wrap their contents in a transparent `Material` with `InkWell`, restoring touch ripples on tappable glass cards and fixing hidden ink splashes for nested `ListTile` / `SwitchListTile` rows.
