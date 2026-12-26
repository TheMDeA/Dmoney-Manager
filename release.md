## [3.2.2] - 2026-12-26

### Added
- **Flexible 7-mode date filter across Stats, Structure, and Transactions**: added a circular calendar-badge filter button (`1` Daily, `7` Weekly, `31` Monthly, `90` Quarterly, `12` Yearly, `∞` All, and `Custom` date range picker) with a bottom-sheet selector, directional `< label >` period stepping, contextual date/month/range picker on label tap, and animated quick-jump pills (`Today`, `This week`, `This month`, `This quarter`, `This year`), with full English & Indonesian translations.
- **Category-filtered Transactions drill-down**: tapping any category row in **Stats → Spending by category** or **Structure** now opens `TransactionsScreen` already filtered by that category, kind, and active date range — complete with a tinted removable category filter chip (`×`) and cash-basis totals matching Stats.

### Changed
- **Streamlined Transactions header**: removed the redundant `Month | All` segmented toggle in favor of the unified 7-mode date filter, and enabled the fast `DateScrubber` automatically for multi-month ranges (`All`, `Yearly`, `Quarterly`, and `Custom` spans > 45 days).
- **Responsive ScreenHeader**: prevented narrow-screen overflow when combining the quick-jump pill and date-filter button in `ScreenHeader`.
