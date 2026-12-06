## [3.1.0] - 2026-12-05

### Added
- Pull-to-refresh on the Home screen and Transactions screen (including empty states) that runs an Online Sync cycle when signed in and reports synced counts or actionable error messages.
- Faster daily transaction logging: 3-way Expense / Income / Transfer switcher in the Add Transaction sheet, `Save & add` for rapid multi-entry, optional descriptions, remembered last-used wallet, and frequently used categories surfaced first (up to 7 quick picks).
- Full transfer editing (reversing old balances and reconciling transfer fees) plus Date & Time pickers and a one-tap "Pay full" chip for PayLater repayments.
- Calculator `%` and `000` keypad buttons, postfix percentage math (tax/discount/multiplication), scrollable expressions, first-`=` in-place evaluation, tappable preview apply, and shake feedback on invalid or negative totals.
- Active account filter banner on Transactions, Calendar, and Search with one-tap switching or clearing back to All accounts.
- Search upgrades: type filter chips (All / Expense / Income / Transfer) that work even with an empty query, digit-normalized amount search, result count and total/net summary strip, transaction dates on rows, drag-to-dismiss keyboard, and persistent recent searches.
- Sync visibility across the app: attention dot on the Settings tab, reactive sync status indicators, a highlighted pending-conflicts banner in Online Sync settings, side-by-side Current vs. Overwritten/Deleted conflict comparison, and Undo when dismissing a conflict.
- FAB long-press quick actions menu and active-tab tap to scroll to top (Home & Settings) or jump to today (Calendar).

### Changed
- Bottom navigation tabs now keep state alive without accidental horizontal swipes and ellipsize cleanly on narrow widths.
- Home header consolidates the account switcher into a higher-contrast pill, opens the Debt form sheet directly, and switches to Settings when tapping Lock before a passcode is enabled.
- Improved light-mode WCAG contrast across fixed accents, semantic income/expense/warning colors, budget progress labels, and forced dark-theme styling on the onboarding flow.

### Fixed
- Calendar day-cell amounts now respect Balance Privacy mode and no longer overflow on compact viewports during 6-week months.
- Opening the transaction date picker on a future initial date no longer triggers a Flutter assertion error.
- Dismissing the language picker dialog in Settings no longer resets the selected language back to System.
- Debt swiping now matches paid/unpaid direction properly with Undo support, and empty person names no longer crash avatars.
- Modal form sheets now reserve space cleanly above the software keyboard, and `ScreenHeader` no longer throws on active tab initialization.
- Saving transactions uses a one-shot budget alert query instead of leaving behind orphaned database streams, and save success overlays can be dismissed with a tap.
