## [3.1.8] - 2026-12-13

### Changed
- **Odometer hero balance & clean privacy flip**: upgraded `CountUpBalance` to per-digit vertical rolling (`tabularFigures`) so only changed digits animate, and toggling privacy mode flips straight to/from `••••••••` without flashing intermediate numbers.
- **Smooth navigation & directional month transitions**: non-adjacent tab jumps in `AppShell` now cross-fade/glide directly to the target tab without flashing intermediate pages or nav icons; `MonthSelector`, `MonthPicker`, and `StatsScreen` now slide directionally on month/year shifts; and modal bottom sheets share `AppMotion.sheetAnimationStyle`.
- **Tactile press physics & fluid form reflow**: interactive `GlassCard`s and the center `+` FAB now use `Pressable` spring feedback, and dynamic sections in `AddTransactionSheet` (autocomplete, Paylater tenor, custom tenor/monthly) and `PaylaterDashboardScreen` (`Active`/`Completed` tabs and provider filters) smoothly animate size and transitions while honoring reduced motion (`disableAnimations`).

### Fixed
- **Stats Opening & Ending balance alignment**: `StatsScreen`'s top **Balance** card now uses cash-basis non-Paylater wallets (`combinedBalance` + `watchCashKindTotals`) so **Ending balance** matches **Total balance** on Home and **Combined balance** on Wallets and `Opening + Overview Total == Ending` always holds, while the **Net worth** chart continues to show true net worth including Paylater debt.
