## [3.3.1] - 2026-12-27

### Paylater Improvements & Bug Fixes
- **Smart month-end due summary**: when the current calendar month has `Rp 0` remaining, the Paylater hero card falls back to the next upcoming bill month (e.g., `Due Jan 2027`) instead of showing a misleading `Rp 0` days before a major bill.
- **Interactive Upcoming bills breakdown**: tapping any forecast month card opens a breakdown bottom sheet listing every scheduled installment in that month with a quick `Pay bill` button for next-payable items.
- **Per-provider quick `Pay bill` & credit headroom**: added a quick `Pay bill` button directly on each provider card, upgraded limit bars to `AnimatedProgressBar` with amber (`≥ 70%`) and red (`≥ 90%`) utilization thresholds, and surfaced available credit on both the hero card and provider cards.
- **Insufficient-balance guard & privacy masking**: the payer wallet picker now highlights wallets whose balance is below the payment amount (`Insufficient balance`) and asks for confirmation (`Pay anyway`) before pushing a wallet negative; payment confirmation snackbars now respect privacy mode masking.
- **Performance & stability fixes**: cached all 3 SQLite streams in `PaylaterDashboardScreen` state, replaced `Duration.zero` with `1ms` on reduced-motion `AnimatedSize`/`AnimatedSwitcher`, unified active plan card tap feedback with `GlassCard(onTap: ...)`, and disposed `TextEditingController`s cleanly after sheet dismiss animations finish.
