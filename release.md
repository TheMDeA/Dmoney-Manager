## [3.1.7] - 2026-12-12

### Added
- **Paylater Active / Completed tabs & provider filters**: installment plans are now split into `Active (N)` and `Completed (M)` tabs (sorted soonest-due first / newest-first), with provider filter chips when 2+ Paylater wallets exist and compact completed cards showing total paid instead of `Rp 0 left`.
- **Upcoming bills forecast & urgency badges**: added a horizontal monthly **Upcoming bills** forecast strip (with a leading `Overdue` bucket), `Overdue` / `Due today` / `Due soon` pill badges on cards, and next-bill amounts on Paylater provider cards.
- **Early payoff & multi-installment payments**: tapping **Pay installment** on plans with 2+ remaining installments opens a bottom sheet supporting `Pay 1 installment`, `Pay off all (N left)`, or a custom installment count stepper.
- **Per-plan flexible terms**: added `0% promo` and `Custom monthly` installment overrides in Add Plan, Edit Plan, and Add Transaction sheets, plus a backdated **Start date** picker in Add Plan, with full English & Indonesian translations.

### Fixed
- **Overdue & cycle due accuracy**: `nextPaylaterDue` and `dueThisCycle` now use active installment plans' actual due dates so overdue installments surface ahead of future cycles on both the Paylater dashboard and Wallets summary card, and **Due this cycle** sums only overdue + current-month installments instead of full multi-month debt.
- **Accurate Paylater reminders**: `syncPaylaterReminder` now resolves the next schedulable installment group via `paylaterReminderTarget` so notifications quote the upcoming cycle's bill rather than the wallet's entire remaining balance.
- **No more phantom "Overpaid" balances on rated plans**: paying installments on rated/fee-bearing plans now splits principal (transferred to the Paylater wallet so full payoff settles to exact `Rp 0`) from interest/fees (booked as a `transferId`-linked `Paylater fee` expense on the payer wallet), while **Paid this month** (`paylaterRepayments`) includes those linked fees.
