## [3.3.2] - 2026-12-27

### Bug Fixes
- **Fixed false sync conflicts on self-pushed rows**: stripped the unified-pull routing key (`table_name`) before applying pulled rows and added `table_name` to `_ignoredKeys` in `SyncPullService`, stopping `pullAllKeyset` from flagging newly created or edited transactions and keywords as conflicts when echoed back on the same sync.

## [3.3.1] - 2026-12-27

### Paylater Improvements & Bug Fixes
- **Smart month-end due summary**: when the current calendar month has `Rp 0` remaining, the Paylater hero card falls back to the next upcoming bill month (e.g., `Due Jan 2027`) instead of showing a misleading `Rp 0` days before a major bill.
- **Interactive Upcoming bills breakdown**: tapping any forecast month card opens a breakdown bottom sheet listing every scheduled installment in that month with a quick `Pay bill` button for next-payable items.
- **Per-provider quick `Pay bill` & credit headroom**: added a quick `Pay bill` button directly on each provider card, upgraded limit bars to `AnimatedProgressBar` with amber (`≥ 70%`) and red (`≥ 90%`) utilization thresholds, and surfaced available credit on both the hero card and provider cards.
- **Insufficient-balance guard & privacy masking**: the payer wallet picker now highlights wallets whose balance is below the payment amount (`Insufficient balance`) and asks for confirmation (`Pay anyway`) before pushing a wallet negative; payment confirmation snackbars now respect privacy mode masking.
- **Performance & stability fixes**: cached all 3 SQLite streams in `PaylaterDashboardScreen` state, replaced `Duration.zero` with `1ms` on reduced-motion `AnimatedSize`/`AnimatedSwitcher`, unified active plan card tap feedback with `GlassCard(onTap: ...)`, and disposed `TextEditingController`s cleanly after sheet dismiss animations finish.

## [3.3.0] - 2026-12-27

### UI / UX & Performance
- **Stacked Wallets overhaul**: moved card shadows outside `ClipRRect` with subtle horizontal perspective insets for true layered Apple Wallet-style depth in both light and dark modes, tightened fanned card height (`136px`) to eliminate empty bottom space on the front card, bounded the left accent stripe cleanly within the header strip when fanned, computed focused card height dynamically from recent transaction count, made recent transaction rows inside focused cards tappable to open `TransactionDetailScreen`, respected privacy mode masking on focused transactions, and indexed incoming transfers (`toWalletId`) with signed `+`/`-` amounts.
- **Paylater summary card & Wallets performance**: added a color-coded utilization `AnimatedProgressBar` with clean header percentage and single-line `Next due` layout, cached all 4 SQLite streams by `(db, selectedAccount)`, and bumped bottom scroll padding to `112px`.
- **Smooth animated date pill**: wrapped `StatsPeriodSelector` and `MonthSelector` labels in `AnimatedSize` with `Positioned.fill` outgoing labels so the date pill expands and shrinks smoothly from the center across Stats, Structure, Transactions, and Calendar.
- **Seamless scroll header shadow**: removed the hard `1px` header hairline and replaced the linear shadow strip in `ScrollEdgeFade` with a 22px 4-stop eased shadow falloff (`easeOutCubic`) tuned for both light and dark modes.

## [3.2.9] - 2026-12-27

### UI / UX & Performance
- **Transparent scroll header**: kept `PinnedHeaderSurface` transparent on scroll so headers preserve their natural `AmbientGlow` background instead of turning white, while rendering the hairline and subtle downward shadow strictly below the header edge.
- **Rounded bottom navbar**: rounded the top-left and top-right corners (`24px`) of the docked `BottomAppBar` with a matching curved soft upward shadow.
- **Pinned date header shadow**: added a soft downward shadow to pinned date headers in `GroupedTransactionList` only while pinned and unobstructed (`state.isPinned && state.scrollPercentage == 0.0`) so adjacent dates never overlap shadows.
- **Smooth scrolling app-wide**: changed `GlassCard.blur` to `false` by default, removing per-card `BackdropFilter` GPU blur passes during scrolling on Stats, Budgets, Wallets, Paylater, and Home.

## [3.2.8] - 2026-12-27

### UI / UX & Performance
- **Pinned Home header & smooth scroll transitions**: pinned the Home header at the top like the other tabs, and added scroll-aware soft header shadows (`PinnedHeaderSurface`) plus a subtle 14px top scroll-edge fade (`ScrollEdgeFade`) across Home, Wallets, Stats, Budgets, and Settings.
- **Refined navbar, ringed FAB, & tactile date pills**: added a soft upward shadow to the docked bottom navigation bar, a surface ring with accent-tinted soft glow to the `+` FAB, a sleeker active tab pill, and rounded tactile pill containers around `< Dec 2026 >` on Stats, Calendar, and Transactions.
- **Compact Calendar cell notation**: formatted Calendar day-cell figures with compact notation (`10.8M` / `10,8jt`, `471k`, `10.5k`) for cleaner at-a-glance readability.
- **Smooth Settings scrolling**: added a `blur` flag to `GlassCard` and disabled per-card `BackdropFilter` blur inside Settings' scrollable list to eliminate GPU blur jank during scrolling.

## [3.2.7] - 2026-12-27

### UI / UX Polish
- **Bottom navigation & FAB**: replaced the boxy rectangular active highlight with a subtle rounded pill around the active icon, hid the `+` FAB (and its notch) on Settings so it never obscures settings rows, and increased bottom scroll padding on Home and Budgets (`112px`).
- **Calendar readability**: scaled day-cell figures with `FittedBox(BoxFit.scaleDown)` + tabular numerals so million-rupiah amounts never truncate with `...`, and omitted the redundant 3rd (net) line on days that only have income or only have expenses.
- **Settings layout**: added scroll-aware hairline separation and viewport clipping below the `"Settings."` header so scrolled rows never collide with the title, and grouped every Settings section into matching rounded `GlassCard` containers.
- **Budgets & Stats consistency**: hid the duplicate header `"Add"` link on Budgets when the empty state is shown, wrapped the Debts preview list in a rounded `GlassCard`, and color-coded Stats `Overview` `Total` (`+` green / `-` red) to match Calendar and Averages.

## [3.2.6] - 2026-12-27

### Performance & Online Sync
- **Single-query unified incremental pull (14 → 1 HTTP calls)**: incremental sync now fetches all changed rows across all 14 tables from `sync_records` in a single keyset-paginated request backed by a new composite index `(owner_id, server_updated_at, table_name, sync_id)`, then applies them locally in parent-before-child order.
- **Eliminated N+1 `fetchRow` + decrypt round-trips on deletes**: `UPDATE`-based tombstones on `sync_records` no longer fetch and decrypt each deleted row before tombstoning.
- **Zero wasted SQLite scans on idle pulls**: `PullReferenceMaps` and `SyncReferenceMaps` are now lazy-loaded only when the server returns rows, and per-table cursors are read in a single query (`allPullCursors`).
- **Eliminated cold-launch double-pull**: when the startup `pullOnly()` finishes cleanly, `SyncTriggerService.start()` skips the redundant immediate pull while still pushing local/recurring changes, syncing prefs, and sending the heartbeat.
- **Parallel AES-256-GCM batching & in-memory photo uploads**: row encryption/decryption runs in bounded concurrent batches of 24 with a pre-resolved batch key, and encrypted receipt photos upload directly from memory via `uploadBinary` without writing a temp file to disk.
- **Push & StatsScreen polish**: batched outbox acks per chunk, replaced $O(n^2)$ upsert deduplication with an $O(1)$ map, cached `SyncOrchestrator.remote`, and separated account-scoped streams in `StatsScreen` so changing dates no longer re-scans categories, wallets, 12-month rollups, or the full-table yearly summary.

## [3.2.5] - 2026-12-27

### Changed
- **Year-scoped Averages card with basis note**: the **Averages** card on Stats now stays anchored to the full calendar year of the viewed date (e.g. viewing Jun 2026 shows 2026 averages; viewing Jul 2025 shows 2025 averages; viewing All transactions shows all-time averages), defaults consistently to `/ mo`, and displays a small note inside the card (`Based on 2026 (1 Jan – 27 Dec)` / `Berdasarkan 2026 (1 Jan – 27 Des)`) so the date basis is always clear.

## [3.2.4] - 2026-12-27

### Added
- **Averages & Savings Rate card on Stats**: added a 2×2 metrics card right below **Overview** with inline **`/ day` · `/ mo` · `/ yr`** toggle chips (auto-defaulting to `/ mo` for All & Yearly and `/ day` for shorter periods), showing **Avg. income**, **Avg. expense**, **Avg. net**, **Savings rate** (`(Income − Expense) / Income` with progress bar), and a per-transaction average + count footer calculated over the real tracked span.
- **Yearly Summary card on Stats**: added a year-by-year cash-basis summary card below **Net worth** showing each recorded year's income, expense, net, and transaction count plus a highlighted **Yearly average** footer row; tapping any year jumps Stats straight to that year's filter, with full English & Indonesian translations.

## [3.2.3] - 2026-12-26

### Fixed
- **Restored double-tap category drill-down**: single-tapping a category row on **Stats** or **Structure** again highlights/toggles its donut slice, while double-tapping opens `TransactionsScreen` pre-filtered to that category and active date range.
- **Structure donut slice highlighting**: wrapped callout and center-readout overlays in `IgnorePointer`, expanded tapped slices while dimming unselected segments/callouts, and highlighted the matching category row below.
- **Donut center text overlap**: constrained the center readout width inside the inner hole with `FittedBox(fit: BoxFit.scaleDown)` on both **Structure** (`106px` inside `128px`) and **Stats** (`98px` inside `116px`) so large totals never overlap the ring.

## [3.2.2] - 2026-12-26

### Added
- **Flexible 7-mode date filter across Stats, Structure, and Transactions**: added a circular calendar-badge filter button (`1` Daily, `7` Weekly, `31` Monthly, `90` Quarterly, `12` Yearly, `∞` All, and `Custom` date range picker) with a bottom-sheet selector, directional `< label >` period stepping, contextual date/month/range picker on label tap, and animated quick-jump pills (`Today`, `This week`, `This month`, `This quarter`, `This year`), with full English & Indonesian translations.
- **Category-filtered Transactions drill-down**: tapping any category row in **Stats → Spending by category** or **Structure** now opens `TransactionsScreen` already filtered by that category, kind, and active date range — complete with a tinted removable category filter chip (`×`) and cash-basis totals matching Stats.

### Changed
- **Streamlined Transactions header**: removed the redundant `Month | All` segmented toggle in favor of the unified 7-mode date filter, and enabled the fast `DateScrubber` automatically for multi-month ranges (`All`, `Yearly`, `Quarterly`, and `Custom` spans > 45 days).
- **Responsive ScreenHeader**: prevented narrow-screen overflow when combining the quick-jump pill and date-filter button in `ScreenHeader`.

## [3.2.1] - 2026-12-18

### Changed
- **Restored classic hero balance count-up & privacy toggle**: reverted `CountUpBalance` from per-digit odometer rolling back to the smooth count-up animation and count-down-to-zero dot-mask privacy toggle.

## [3.2.0] - 2026-12-18

### Security
- **Automatic End-to-End Encrypted Supabase Sync**: all 14 synced financial tables and receipt photos are now automatically encrypted client-side with **AES-256-GCM** (with per-write random 96-bit nonces and AAD bound to `owner_id`, table, and `sync_id` / Storage object key) before leaving the device, using hardware-accelerated `cryptography_flutter` on Android/iOS.
- **Zero-friction split-trust key management**: the 256-bit Data Encryption Key (DEK) is stored in Google Drive's hidden `appDataFolder` (`dmoney-sync-key.json`) — never in Supabase — and cached locally in OS secure storage (`flutter_secure_storage`) for silent offline/background syncs, with automatic race resolution across devices and local key cache cleanup on sign-out or account switch.

### Changed
- **Unified encrypted Supabase schema**: replaced the 4 legacy SQL migrations with a single hardened `supabase/migrations/0001_init.sql` containing `sync_records`, `devices`, `sync_prefs`, and the `receipts` Storage bucket restricted to `application/octet-stream` (10 MiB max).

## [3.1.8] - 2026-12-13

### Changed
- **Odometer hero balance & clean privacy flip**: upgraded `CountUpBalance` to per-digit vertical rolling (`tabularFigures`) so only changed digits animate, and toggling privacy mode flips straight to/from `••••••••` without flashing intermediate numbers.
- **Smooth navigation & directional month transitions**: non-adjacent tab jumps in `AppShell` now cross-fade/glide directly to the target tab without flashing intermediate pages or nav icons; `MonthSelector`, `MonthPicker`, and `StatsScreen` now slide directionally on month/year shifts; and modal bottom sheets share `AppMotion.sheetAnimationStyle`.
- **Tactile press physics & fluid form reflow**: interactive `GlassCard`s and the center `+` FAB now use `Pressable` spring feedback, and dynamic sections in `AddTransactionSheet` (autocomplete, Paylater tenor, custom tenor/monthly) and `PaylaterDashboardScreen` (`Active`/`Completed` tabs and provider filters) smoothly animate size and transitions while honoring reduced motion (`disableAnimations`).

### Fixed
- **Stats Opening & Ending balance alignment**: `StatsScreen`'s top **Balance** card now uses cash-basis non-Paylater wallets (`combinedBalance` + `watchCashKindTotals`) so **Ending balance** matches **Total balance** on Home and **Combined balance** on Wallets and `Opening + Overview Total == Ending` always holds, while the **Net worth** chart continues to show true net worth including Paylater debt.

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

## [3.1.6] - 2026-12-09

### Added
- Configurable **Auto-lock timeout** setting under **Settings → Security** (when Password protection is enabled), letting you choose a background grace period before the PIN lock engages (`Immediately`, `30 seconds`, `1 minute`, `5 minutes`, `15 minutes`, or `30 minutes`; defaults to `Immediately`).
- Background timeout handling in `AppLockLifecycle` using both a background timer and wall-clock elapsed check on resume (including deep sleep and backwards clock-jump protection), with English & Indonesian translations and device-local backup scrubbing (`lockTimeoutSeconds`).

## [3.1.5] - 2026-12-07

### Fixed
- Online sync push ordering: bulk outbox enqueues (`resetSyncAfterRestore`, `enqueueAllRowsForInitialPush`) now explicitly order parent rows before self-referencing children instead of following SQLite's `sync_id` index in alphabetical UUID order, and `SyncPushService.pushNow` globally sorts parent transfers and parent categories ahead of transfer-fee rows and subcategories across all 100-row batches and chunked cycles — eliminating intermittent `transactions_transfer_id_fkey` (`23503`) push failures and slow per-row fallback loops.

### Security
- Hardened Supabase SQL migrations (`0001`–`0004`): updated `public.set_server_updated_at()` with a fixed `search_path = ''` and no-op update guard, scoped all 16 table RLS policies and the `receipts` Storage policy `TO authenticated` using `(select auth.uid())`, revoked unused `anon` table privileges and direct `EXECUTE` on `public.rls_auto_enable()`, and configured a 10 MiB size cap + image MIME allowlist on the private `receipts` bucket.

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

## [3.1.2] - 2026-12-05

### Changed
- Removed the "Save & add" button from the Add Transaction sheet, restoring a single full-width Save button.

### Fixed
- The segmented pill in the Add Transaction sheet now slides smoothly when switching to and from the Transfer tab, and the header height stays aligned across Expense, Income, and Transfer.

## [3.1.1] - 2026-12-05

### Changed
- Restored the Category quick-pick grid to its default 3 picks in standard category order (reverted frequent-category sorting and 7-pick expansion).
- Restored the Templates row in the Add Transaction sheet so it always displays `+ Save current` even when no templates exist yet, and kept the Receipt section focused on receipt attachment.
- Opening the Add Transaction or Transfer sheet no longer auto-focuses the Amount field and pops up the keyboard immediately.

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

## [3.0.9] - 2026-12-05

### Fixed
- Deleting a transaction (or other record) on Device B that was originally created on Device A now syncs the deletion to Supabase and removes it from Device A instead of dropping the delete locally.
- Background sync no longer races with first-run sign-in, onboarding restore, cloud migration, or "Reset sync data" — preventing duplicate default categories and interleaved wipes/pushes.
- Deleting a transaction or installment plan and immediately tapping Undo no longer deletes the restored record on other devices.
- Manually marking a debt as paid or unpaid now syncs to other devices instead of staying local-only or reverting after a sync pull.
- Pending changes in an unsynced account or waiting for Wi-Fi no longer block other accounts' records from uploading when the queue grows past 200 items.
- Launch-time online sync now shares the single-flight lock with background sync and properly skips duplicate recurring-transaction generation if the pull times out.
- If a cloud migration or onboarding restore fails partway through, the pre-wipe local backup is automatically restored instead of leaving an empty database, and sign-in vs. restore errors show the right message.
- Syncing category keywords no longer fails on duplicate keyword/category constraints, switching Google accounts automatically resets stale sync cursors, and signing out or wiping data clears stale errors and dead letters.
- Deleting a debt, debt payment, or linked transaction now cleans up associated receipt photos cleanly, and wallets still referenced by debt payments are protected from accidental deletion.

### Changed
- Online sync settings now clear the error banner automatically when background sync recovers, immediately trigger a sync when re-enabling an account or mobile-data photo uploads, and no longer show a misleading restart note after migration.

## [3.0.8] - 2026-12-05

### Fixed
- Online sync no longer stops after every 200 rows during a large upload (initial sync, manual "Sync now", or after Reset sync data) — it now uploads all chunks in a single run while still updating live progress and resuming cleanly if interrupted.
- Restoring from Online Sync during first-launch onboarding no longer halts partway through when the first account arrives — onboarding now stays pinned until 100% of tables finish downloading, retries transient network hiccups, resolves cross-page references, and displays live progress.

## [3.0.7] - 2026-12-05

### Added
- Restore from Online Sync or Google Drive backup directly from the onboarding "Restore data" sheet on a new device.
- Optional toggle in Settings → Online sync to allow uploading receipt photos on mobile data (off by default, Wi-Fi only).

### Changed
- Online sync pulls all 14 tables concurrently for the first page, batch-loads pushed hashes per chunk, runs prefs + device heartbeat in parallel, counts pending outbox entries via SQL `COUNT(*)`, and fetches first-run previews in parallel — making idle and incremental syncs significantly faster.
- Online sync sign-in now shows the actual error detail if sign-in fails instead of a generic message, and guards against duplicate Supabase initialization on retry.
- Supabase's `set_server_updated_at()` trigger now skips bumping timestamps on no-op updates, avoiding unnecessary re-pulls on other devices.

### Fixed
- Google Drive automatic backups now properly update the existing cloud backup file instead of failing silently after the first run.
- Adding a new debt on the Debts screen no longer crashes while outstanding totals refresh.
- Online sync no longer spins every 2 seconds during a large initial upload when offline, paused, or waiting for Wi-Fi.
- Resetting online sync data now re-uploads receipt photos cleanly instead of leaving broken photo links on other devices.
- Editing the same record multiple times before syncing no longer triggers batch upload conflicts on Supabase.
- Balance privacy masking now hides amounts for currencies whose symbol comes after the number (such as EUR and VND).
- Restoring a backup onto another device no longer copies device-specific sync settings or leaves stale sync conflicts behind.
- PayLater repayment totals, credit-limit utilisation, and unrated installment rounding now match actual wallet balances, and toggling debt transaction recording no longer skews wallet balances after sync.
- Recurring rules that pass their end date now deactivate cleanly instead of re-syncing on every launch, and rules whose wallet was deleted are skipped.
- App update downloads now time out on stalled connections, verify full file size before caching, and avoid double-downloading when resume is ignored.
- Material You now falls back to the Lime accent instead of Flutter's default purple on devices without dynamic color.

## [3.0.6] - 2026-12-05

### Fixed
- Receipt photos now upload, download, and delete properly during online sync instead of being rejected by Supabase Storage permissions.
- Deleting records now reliably syncs to Supabase and other devices instead of failing on required columns and getting dropped.
- Resetting online sync data from Settings no longer fails when clearing the server copy.
- Setting up a new device from an existing cloud account no longer re-uploads the entire library on the next sync.
- Large restores and initial syncs now always upload parent records (accounts, wallets, categories, debts) before transactions, preventing foreign-key errors.
- Expired sessions and permission errors from Supabase are now recognised immediately so the app prompts you to sign in again instead of retrying every row.
- A transient Supabase startup failure no longer blocks signing in later without restarting the app.

## [3.0.5] - 2026-11-24

### Fixed
- Deleting a transaction no longer gets stuck syncing when the server copy of it disappears while the delete is in flight — the delete is dropped instead of retrying forever.

## [3.0.4] - 2026-11-24

### Fixed
- Deleting a transaction no longer fails to sync when the server copy of it is already gone — the delete is dropped instead of retrying forever.

## [3.0.3] - 2026-11-23

### Added
- Online sync can now be reset from Settings — it clears the server copy and re-uploads this device's data, for when the server copy gets out of step.

### Fixed
- Sync no longer stops partway through on a slow connection — it picks up where it left off by itself instead of waiting for a manual resync.

## [3.0.2] - 2026-11-23

### Fixed
- A failed sync now says which change couldn't sync instead of showing an empty error, and the sync history shows what went wrong.
- A receipt photo whose file is missing no longer blocks sync — it's set aside with a Retry option in Settings instead of failing every sync.

## [3.0.1] - 2026-11-23

### Fixed
- Signing in no longer leaves sync stuck on "Syncing..." — the online sync now actually starts, and a failed step reports its reason instead of spinning forever.

## [3.0.0] - 2026-11-23

### Added
- Your books now sync across your own devices — add a transaction on one device and it appears on the others, receipt photos included.

### Fixed
- Opening the app no longer gets stuck on the splash screen while your books are prepared for sync.
- The first sync no longer stalls forever on a slow connection — it now reports the problem and lets you retry.

## [2.8.5] - 2026-11-16

### Fixed
- Opening a deleted transaction no longer spins forever — it now says the record is gone and lets you go back.
- Recurring income can no longer be set on a PayLater wallet, where it would have posted money as if nothing were owed. An existing rule like that is skipped when it comes due.
- The calendar day view now updates right after you edit a transaction, and days outside the shown weeks no longer come up empty.
- Restoring a backup no longer leaves the app looking empty when the backup was made with a different account selected.
- Large Drive backups no longer fail on slow connections — uploads now pick up where they left off instead of timing out.
- A restore no longer reports failure after your data was already restored — a bad backup setting can't make a good restore look failed.

## [2.8.4] - 2026-11-15

### Changed
- PayLater purchases no longer count as spending on the day they're made — income and expense totals now count a PayLater purchase only when an installment is actually paid, so a month with a big PayLater purchase no longer looks overspent.

### Fixed
- Restoring a backup no longer turns the app lock on — the lock setting now stays as it is on this device.

## [2.8.3] - 2026-11-13

### Fixed
- Restoring a backup no longer changes your app-lock PIN — the PIN now stays as the one on this device.
- Paylater and debt reminders can now actually appear: the app was missing the system registration that lets scheduled reminders show, and reminder times were calculated in the wrong timezone, so a 9 AM reminder would have fired in the evening.
- There is now a paylater reminders switch in Settings → Notifications, so you can turn those reminders off.
- Deleting a wallet is now refused when it still has installment plans, recurring rules, templates, or debts attached — deleting one before could leave rules posting transactions no screen could show.
- Changing a paylater wallet's type is now blocked while it still has installment plans, so plans can't be stranded.
- The Wallets screen's "Next due" line now shows the installments actually due next, matching the Paylater screen — it previously showed the full outstanding amount.
- Budget detail now respects the selected account, so its list matches the Budgets screen.
- The Debts screen now shows what's actually left to pay after partial payments, instead of the full amount.
- Home insights no longer miscalculate around the 29th–31st of the month.
- Restoring a backup now refreshes paylater and debt reminders to match the restored data, and a backup, a restore, and an automatic backup can no longer run over each other.
- Deleting a paylater purchase now removes its unpaid installment plan as well — it previously left a plan behind that still claimed to be owed. A purchase that already has payments can't be deleted on its own; delete the plan instead.
- Editing a paylater purchase now keeps its installment plan in sync — the amount, wallet, and date all follow the edit.
- Duplicating a transaction now copies its receipt photos, memo, transfer fee, and paylater plan.
- Editing an installment plan no longer gets stuck when the payments already add up to more than the original total — for example a plan with interest, where the monthly amounts include a fee. Lowering the total below what's already paid is still blocked.
- Raising a paylater purchase's amount while paylater is frozen now asks to unfreeze first, like adding a new paylater expense does.
- Restoring a backup made before version 2.7.2 now reconnects installment plans to their purchases and payments — they previously came back unlinked, with empty plan history and purchases left behind when a plan was deleted.
- If a restore is interrupted while swapping receipt photos, your existing photos are now kept instead of lost.
- Drive backups now give up after 30 seconds on a stalled connection instead of silently disabling automatic backup until restart.

## [2.8.2] - 2026-11-06

### Fixed
- The Paylater Next due card now adds up the installments that actually fall due on the next due date when a wallet has several plans, and paying it settles exactly those — it previously showed the full outstanding amount as due and paid all of it.
- Installment plans on paylater wallets with a monthly fee now run to completion — they previously stalled before the last payments, leaving the Pay button dead. Small rounding leftovers (like Rp 1) no longer linger after the final installment either.
- Paylater due reminders now stay in sync: they refresh after installment payments, plan changes, new purchases, transfers, and balance adjustments, and they are cancelled when a wallet is deleted or paid off — no more reminders quoting old amounts. Each provider card on the Paylater screen also shows the same due date as the rest of the screen.
- A paylater purchase recorded late (with its date set back) now schedules its installments from the purchase date, and raising a plan's total now respects the paylater freeze.
- Restoring a backup now brings back installment plans, recurring transactions, templates, and learned categories — these were silently lost before. Damaged, empty, or foreign backup files are now rejected instead of wiping your data, receipt photos survive a failed restore, and a backup from a newer app version asks you to update first.
- CSV exports containing accented or emoji text no longer come out corrupted in Excel.

## [2.8.1] - 2026-11-05

### Fixed
- The add transaction sheet no longer opens stretched to the full screen height — it is back to its normal sheet size, and its confirmation messages (such as filled from receipt) still show.

## [2.8.0] - 2026-11-05

### Added

- Paylater due dates now follow real billing cycles. Set a statement day on a paylater wallet and purchases bill the way the providers do it (GoPay Later, SPayLater): bought after the statement day, they land on next month's bill — so installment first payments, the next-due card, and payment reminders show the true due date instead of one a month early. Wallets without a statement day are unchanged.
- Installment plans can now be edited — tap the pencil on a plan to change its name, total, installment count, or start date. Changing the total also corrects the linked purchase and the wallet balance, and fixing a wrong start date re-anchors the whole payment schedule. If a plan's paid counter ever disagrees with its recorded payments, the edit screen offers to sync it.

### Fixed

- Stats net worth: the change pill (e.g. "-Rp 1.389.067 (-1.5%) · vs Jun") no longer runs off the edge of the card when the amounts are large — it moves below the total instead.
- Section titles with a button next to them (like "Spending by category" / "Show more") can no longer overflow on narrow screens — the title shortens instead of pushing the button off-screen. This also affected the longer Indonesian labels.
- Paylater installments now work the same in both places: adding a transaction and adding a plan from the Paylater menu both offer 1x / 3x / 6x / 12x buttons — or a Custom count — with the monthly quote shown as you type. The Paylater menu previously made you type the number of months blind and demanded at least 2, so one-month plans are possible there now too.
- Popup messages inside the add-transaction sheet now actually appear — "Filled from receipt", template confirmations, and photo pick errors were silently never shown before.
- The "Record deleted" message no longer stays on screen until swiped away — it now disappears on its own when its undo window ends, as it was supposed to. Same fix for the delete-multiple and update-available messages.

## [2.7.8] - 2026-11-03

### Changed

- Transfers now count in a wallet's transaction totals: a transfer in adds to income and a transfer out adds to expenses for that wallet, in both the overview and the daily totals. The combined all-wallets history is unchanged.

### Fixed

- Some English texts showed doubled apostrophes (like "You''re"); they now display correctly.
- Adjust Balance now works correctly on paylater wallets: it asks for the amount you owe and updates the wallet to match, instead of using the signed balance.
- Stats net worth chart: the month labels are no longer duplicated or cut off, the top value label is no longer sliced, and the change pill now names the month it compares against (e.g. "vs Jun").
- Percentages now use the decimal separator of the app language — 12.5% in English, 12,5% in Bahasa Indonesia — including the budget pace figures and the weekend-spending insight.

## [2.7.7] - 2026-10-29

### Added

- App language setting: switch the whole app between English and Bahasa Indonesia from Settings.

## [2.7.6] - 2026-10-28

### Added

- Adding a transaction now reopens on the last saved transaction's date for the rest of the app session, with a Today button to jump back — closing the app resets it to today.
- The Last 6 months bars and the net worth chart now show compact value labels on their vertical axis, matching the trend chart.

### Fixed

- The spending donut's center total now shrinks to fit inside the ring instead of spilling over it on large amounts.
- The net worth chart's first and last month labels are no longer cut off at the card edges.

## [2.7.5] - 2026-10-27

### Added

- Growth projection chart is now tappable — tapping the curve shows that month's projected balance.
- Interest earned is now tracked: record bank interest under the new Interest income category and the wallet detail shows what you earned this year and in total, next to the projection.
- Hide-balance mode now covers every menu: wallet balances, Stats totals, paylater amounts, budgets, goals, debts, and calendar totals all show as dots, while individual transaction amounts stay visible.

## [2.7.4] - 2026-10-27

### Added

- Installment plans now show the due date of their next installment, following the paylater wallet's due day month by month — and the Next due card shows the plan's next installment date when the wallet has a single plan.

## [2.7.3] - 2026-10-27

### Fixed

- Mark as paid on the paylater Next due card now pays a single installment instead of the whole bill when the wallet has one installment plan, so the plan advances and the payment stays linked to it.

## [2.7.2] - 2026-10-26

### Added

- Paylater dashboard now shows how much you've repaid this month, next to what you spent.
- Tap an installment plan to see its full history: the purchase and every payment.

### Fixed

- Paylater plans now record their purchase, so the amount owed, limit used and provider totals stay in sync with your plans instead of staying at zero.
- Home total now matches the Wallets screen — paylater balances are no longer counted in it, so paying an installment visibly lowers the total.
- Deleting an installment plan now removes its purchase and payments too, and restores wallet balances.

## [2.7.1] - 2026-10-26

### Fixed

- Paying a paylater installment now records a real payment instead of only advancing the plan counter.
- Paylater wallets no longer accept income or top-ups, and they no longer appear in the Wallets list — they live in the paylater dashboard, where paying more than you owe now asks for confirmation first.

### Added

- Paylater purchases now automatically become installment plans: a purchase paid in full next month becomes a 1-of-1 plan, and longer splits become matching multi-month plans you can pay off from the dashboard.

## [2.7.0] - 2026-10-26

### Added

- Paylater wallets: add a paylater account to track what you owe, when it's due, and how much of your limit you've used, with due-date reminders and installment plans, all from a new dashboard on the Wallets screen.
- Splitting a paylater purchase across 1, 3, 6, or 12 months now shows the monthly amount and total interest before you save it.
- A freeze switch blocks new paylater spending until you turn it back off.
- Bank and e-wallet accounts can now carry an annual interest rate, and the wallet detail shows a growth projection — estimated balance in 6 and 12 months plus a 12-month curve.

## [2.6.8] - 2026-10-25

### Fixed

- Focusing a wallet card no longer shows its name and balance doubled mid-animation.

## [2.6.7] - 2026-10-24

### Changed

- The Stats month selector stays pinned at the top while scrolling, so the month can be changed from anywhere on the screen.

- Hiding the Home balance now stays hidden when switching tabs, and across app restarts.

- Recent transactions on Home now show the date next to the wallet name.

### Fixed

- Deleting a category no longer hides its transactions: they are moved to Uncategorized instead, so they stay visible in every list.

## [2.6.6] - 2026-10-24

### Changed
- The Structure donut card no longer animates in — it appears instantly; the category rows still cascade in as before.
- On the Stats screen, Spending by category now comes before Insights.
- Stats and Home are lighter on the database: the Stats screen no longer re-runs all of its queries on every tap or change, and the Home insight card now only looks at the last two months instead of your entire history.

### Fixed
- A single broken recurring rule could stop all recurring transactions from posting, silently. Rules are now processed independently, and failures are logged instead of swallowed.

## [2.6.5] - 2026-10-23

### Changed
- Home's Day / Week / Month totals now use real calendar periods — today, this week (Sunday–Saturday), and this calendar month — matching Stats and Budgets, instead of rolling 7- and 30-day windows.

## [2.6.4] - 2026-10-23

### Added
- Transfers can include a fee, charged to the source wallet as an expense.

### Fixed
- Biometric unlock on the lock screen now works — it previously always failed. It is also offered automatically when the lock screen appears.

## [2.6.3] - 2026-10-22

### Fixed
- The Google Drive sign-in prompt no longer appears when the app opens, and the Drive session now stays signed in between launches.

## [2.6.2] - 2026-10-22

### Added
- Automatically backup: optionally back up to Google Drive when entering and exiting the app, overwriting a single auto backup file.

### Changed
- Google Drive: you now stay signed in when the app is closed and reopened; the sign-in prompt only appears when you tap the sign-in button.
- Google Drive backups now keep only the 3 most recent backups.

## [2.6.1] - 2026-10-22

### Fixed
- Google Drive sign-in failed before the account picker could appear.

## [2.6.0] - 2026-10-22

### Added
- Google Drive backup: sign in with Google to back up and restore from a private Drive folder; the 5 most recent backups are kept.

## [2.5.9] - 2026-10-19

### Fixed
- Structure: tapping a category now shows its transactions for the month.
- The keyboard no longer pops back up after closing the date/time picker or the full category list.
- Editing a debt or recurring rule no longer loses or silently changes its wallet.
- Monthly and yearly recurring rules on the 29th–31st no longer drift to the wrong date.

## [2.5.8] - 2026-10-19

### Fixed
- Calendar: tapping any day now shows its transactions with an Add button that prefills the date, plus arrows to flip through days.
- "Show in transaction history" is now disabled while "Don't use wallet" is on, since no transaction can be recorded without a wallet.
- The selected category now stays visible at the front of the quick-pick grid, even when it isn't one of the first three.
- The Transfer button on wallet cards now opens the transfer sheet (with the wallet preselected) instead of the add-expense form.
- Tapping Top up on a wallet card now preselects that wallet instead of resetting to the first one.
- Add debt: tapping a wallet chip now switches "Don't use wallet" off, so the selected wallet is actually used.

## [2.5.7] - 2026-10-19

### Fixed
- Description autocomplete now only suggests past descriptions that start with what you type.

## [2.5.6] - 2026-10-19

### Added
- Description autocomplete: typing in the description field now suggests matching past descriptions; tapping one fills the field.

## [2.5.5] - 2026-10-10

### Added
- Arrange Wallets rows now have a delete button for removing empty wallets directly.

### Fixed
- Arrange Wallets now shows each wallet's name clearly instead of hiding it behind the brand badge.
- Delete dialogs now all use the same red Delete button.
- Percentages now consistently use the Indonesian comma decimal (12,5%) everywhere.
- Delete confirmations in Debts, Recurring, and Goals now buzz like the other delete flows.
- Export screen section headers now match the shared style.

### Changed
- Wallet card content crossfade now exits with the spec curve.

## [2.5.4] - 2026-10-10

### Added
- Arrange Wallets: reorder your wallets with drag and drop from the new arrange button in the Wallets header — the card stack follows your custom order.

## [2.5.3] - 2026-10-10

### Added
- Receipt scanning now also fills in the transaction time when the receipt shows it (e.g. "08/10/2026 14:30").
- New installs start with a full set of default categories (9 income, 14 expense) with matching icons, like popular money manager apps.
- The app now checks for updates automatically once a day on start (toggle in Settings); new versions show a dismissible banner instead of needing a manual check.

### Changed
- Wallet card stack now cascades when focusing: the tapped card leads and neighbors follow rippling outward, and the card content crossfades instead of popping.

### Fixed
- Receipt scanning no longer mistakes a SUBTOTAL line for the total when a receipt prints both — the grand total wins.
- Fixed the selected pill in segmented controls (Day/Week/Month) having its corners clipped on the last option.

## [2.5.2] - 2026-10-08

### Fixed
- Fixed receipt scanning crashing on release builds (the text recognizer was being stripped by the code shrinker).

## [2.5.1] - 2026-10-08

### Added
- Receipt scanning can now use a photo from your gallery, not just the camera.

### Fixed
- The Wallets card stack now animates smoothly when you tap a card, and every card shows a clean header instead of cut-off text.
- Receipt scanning now tells you when text recognition fails instead of silently opening an empty form.
- Receipt scanning no longer mistakes the cash tendered (TUNAI) or change (KEMBALI) for the total — those lines are now ignored when finding the total.
- Receipt scanning recognizes more total labels (tagihan, jumlah, total belanja) and cleans up merchant names using a list of common Indonesian stores.
- When the scanned amount looks wrong, the receipt section now offers other amounts found on the receipt to pick from, plus a "what I read" view of the raw text.

## [2.5.0] - 2026-10-08

### Added
- Scanning a receipt now reads it with on-device text recognition and pre-fills the amount, merchant, and date — just verify and save.
- The Wallets page is now a card stack: tap a wallet to bring it forward with quick actions (Transfer, Top up, History) and its recent transactions.
- Wallets can now have a logo: pick from Indonesian bank and e-wallet templates (BCA, BRI, Mandiri, GoPay, DANA, OVO, ShopeePay, and more) — picking one also applies its brand color, which you can still change.

### Fixed
- Fixed the app slowing down or crashing when opening All Transactions with a large history: the list now only builds visible rows, and only newly added transactions animate.

## [2.4.8] - 2026-10-07

### Changed
- Hiding the home balance now also hides the income and expense totals.

## [2.4.7] - 2026-10-07

### Changed
- Home income/expense totals now count up/down instead of jumping when they change.
- After a transfer, a coin now flies from the From wallet to the To wallet before the success checkmark.

## [2.4.6] - 2026-10-07

### Changed
- Removed the sparkline graphs next to the home income/expense totals.
- Stats line charts are easier to touch: tapping anywhere near a month selects it, and the value shows in a fixed label instead of under your finger.
- Pull-to-refresh coin now shows the selected currency's symbol.

### Fixed
- The selected option pill (Day/Week/Month, Expense/Income) is now fully rounded.
- The net worth chart line no longer gets cut off at the top.
- Net worth chart now shows month labels; net savings trend shows a break-even line.

## [2.4.5] - 2026-10-07

### Added
- Pull-to-refresh now shows a coin dropping in.

### Changed
- Option pills (Expense/Income, Day/Week/Month, etc.) now slide instead of jumping.
- Budget and debt progress bars now animate smoothly.

### Fixed
- Account messages (created, moved, deleted) now appear above the account sheet instead of hiding behind it.
- Validation messages in the budget, goal, wallet, and transfer forms now appear correctly.
- Bottom sheets (edit goal, accounts, transfer, etc.) now size to their content instead of filling the screen.
- Invalid form fields now shake when you try to save.
- Search results now cascade in like the other lists.
- Editing your profile name no longer leaks a text controller.

## [2.4.4] - 2026-10-06

### Changed
- Record payment, goal deposit/withdraw, adjust balance, new account, and move wallets now use the same bottom-sheet style as the other forms, with inline validation.

### Fixed
- Transfers no longer trigger a double haptic buzz.

## [2.4.3] - 2026-10-06

### Changed
- The debt edit form now uses the same bottom-sheet style as the add-debt form, with inline validation errors.

### Fixed
- Chart tooltips in Stats no longer get cut off at the card edges, and the trend chart's value labels no longer wrap onto two lines.
- The "create another account first" message when moving wallets now appears immediately instead of hiding behind the account sheet.

## [2.4.2] - 2026-10-06

### Changed
- The bar chart in Stats now labels months with three letters (Jun, Jul) instead of single letters.
- The net savings trend in Stats now shows month labels and min/max values so the chart is readable.

### Fixed
- Debts listed on the Budgets tab can now be tapped to open their details.
- The transaction detail screen no longer repeats the description below the title.

## [2.4.1] - 2026-10-05

### Changed
- Tab headers now animate in letter by letter each time you switch tabs, with the lime dot popping in at the end.
- The "Today" button in the calendar header now hides itself while you're already viewing the current month.
- Light mode now uses a deeper shade of the theme color for text, icons, and highlights so they stay readable on white. Dark mode is unchanged.
- If an update download is interrupted (e.g. the update window is closed), it now resumes from where it stopped instead of starting over.
- The update downloader now shows the current download speed (KB/s or MB/s) next to the progress.

## [2.4.0] - 2026-10-05

### Changed
- Main tab headers redesigned: a bold title with a lime full stop, and a "Today" shortcut pill on the Calendar header.
- Tapping the month label in the calendar now opens the month/year picker, like in the transaction history.
- The month/year picker gained a "Current month" shortcut for one-tap jumps back to today, and stepping through months now gives subtle haptic feedback.
- Haptic feedback pass across the app: quick actions, the calculator keypad, photo handling, save buttons, and delete confirmations now respond with subtle taps.
- Calculator polish: thousand separators now appear live in the expression as you type, long-press backspace clears everything, long-press 0 types "00", keys press with a subtle scale, and tapping = with nothing to calculate wiggles the display instead of silently doing nothing.
- The home insight card now draws from 13 insight types (top merchant, spending vs last month, no-spend streaks, weekend habits, savings rate, and more), showing 3 fresh ones each session, refreshed periodically. The auto-cycle pauses while you read, and the dots are tappable.

### Fixed
- The balance card sparkline no longer sits glued to the edge of its box when a flow has no data yet.

## [2.3.3] - 2026-10-05

### Fixed
- Bottom nav icons now track the page continuously while swiping or switching tabs, instead of popping with a delayed bounce after the page settled.
- The add/edit transaction sheet now shows a red hint under each missing field (amount, category, wallet) instead of a single popup message.

### Changed
- Home screen polish: a soft accent glow behind the content and on the balance card, calmer sparklines that stay readable when one day spikes, and the insight card now follows your theme color.
- The soft accent background glow now extends to the Wallets, Calendar, Stats, Budgets, and Settings pages.
- The debt form is now a bottom sheet like the other forms, with the same sections and inline validation, instead of a separate full-screen page.
- Form sheets now cap at three-quarters of the screen height instead of covering the whole display.

## [2.3.2] - 2026-10-05

### Added
- Feature tour: new users now get a short guided tour of the app's headline features right after setup (with Skip always available), and it can be replayed anytime from Settings → Feature tour.

### Fixed
- The in-app updater no longer re-downloads the APK when the Android install prompt is dismissed — the downloaded file is kept in the cache and the update sheet offers "Install update" directly.
- Validation messages in the add, transfer, wallet, budget, and savings goal sheets now appear inside the sheet itself — they used to render behind it and only became visible after closing the sheet.

## [2.3.1] - 2026-10-05

### Added
- Calendar month transitions: the grid now slides in the direction you tap, and the Income / Expense / Total summary counts up to the new month's values instead of jumping.
- Count-up animations on the Wallets page (combined balance and each wallet's balance) and the Budgets page (spent amounts, remaining/over-budget amounts, and savings goal progress), so balances roll to their new values instead of jumping when transactions change.

## [2.3.0] - 2026-10-05

### Added
- Bulk select in transaction history: long-press a record to select multiple, then delete them together (with undo) or move them to another category at once.

### Changed
- Search now waits until you stop typing before filtering, so it stays smooth with large histories.
- Receipt photos are downscaled at capture, so they take far less storage.
- The "More" tab is now called "Settings" (bottom nav, home shortcut, and screen title).
- Transaction history is now titled "Transactions".
- The home balance card label now reads "Expense", matching the history overview.
- The fourth home quick action is now Debt (opens the add-debt form) instead of duplicating the Settings tab.
- Tapping the total balance on the home card jumps to the Stats tab.
- "See all" on the home screen now reads "View all", matching the wallet and budget screens.

### Fixed
- The date scrubber bubble is more compact so it hides less of the row amounts while scrubbing.
- The fastest-rising insight now says "Debt repayments are …" instead of "Debt spending is …" for the debt category.
- Delete snackbars no longer pile up when deleting several records quickly — any existing snackbar is cleared first, so the 5-second undo timer is always predictable.

## [2.2.2] - 2026-10-05

### Fixed
- Date scrubber thumb now follows the list as you scroll (it used to stay stuck in the middle), and the date bubble rides on the thumb while scrubbing.

## [2.2.1] - 2026-10-05

### Added
- Transaction memos: every transaction now has a required Description (just below the amount) plus an optional Memo for extra context. Both show in the detail view, search results, and CSV/Excel exports.
- Double-press back to exit: on the Home tab, a single back press no longer closes the app — press again within 2 seconds to exit.

### Fixed
- Check for updates works again (the app was missing the internet permission, and GitHub requires a request header the app wasn't sending).

## [2.2.0] - 2026-10-05

### Added
- Subscription detector: the Recurring screen can scan your history for repeating charges and turn each into a recurring rule with one tap.
- Launcher shortcuts + Quick Settings tile: long-press the app icon or use the QS tile to jump straight to adding an expense or income.
- Smart category suggestions: the app learns from your past transactions and suggests a category as you type the description.
- Check for updates: the More tab can check for a new version, download the APK inside the app, and hand it to the installer — no browser needed.
- Smoother touch feedback: cards now press down slightly when tapped.

### Changed
- Settings is now grouped into sections instead of one long list.
- Nicer charts: gradient fills on the net-worth line, sparklines, and income/expense bars.
- Category picking in the form sheets is now a compact grid.

### Fixed
- All animations now follow one consistent timing spec.
- The + button opens the same add-transaction sheet as everywhere else, with swipe-to-dismiss working properly.
- Home income/expense amounts no longer wrap onto two lines.

## [2.1.1] - 2026-10-04

### Added
- Haptic tick when typing the passcode.
- Goal date picker in the Add savings goal dialog.
- Transaction history: Month / All view toggle, with a fast date scrubber in the All view.

### Changed
- The home goal spotlight now only shows goals you haven't reached yet.
- Home income/expense cards moved into the balance card with mini sparkline graphs.
- Unified design for all add/edit forms (wallets, budgets, goals, transactions, transfers).
- Color pickers for wallets and savings goals.

## [2.1.0] - 2026-10-04

### Added
- Goal celebration when a savings goal reaches 100%.
- Wallet peek: long-press a wallet card for a quick balance preview.
- Date scrubber for fast scrolling through history.
- Haptic feedback toggle in Settings.
- Multiple accounts: create accounts, switch between them, and the whole app follows the active one.

### Changed
- Single Adjust Balance dialog for wallet balance corrections.
- Two-step swipe actions on transactions (swipe reveals, tap confirms) to prevent accidents.
- More polish animations: count-up balances, spinning transfer swap, auto-cycling insights, pull-to-refresh, sticky date headers.
- Theme accent now applies consistently everywhere.

## [2.0.0] - 2026-10-04

### Added
- Swipe actions on transaction rows (edit / delete with undo).
- Loading placeholders, haptic feedback, and helpful empty states throughout.
- Smooth transitions when drilling into wallets and categories.
- Adjust balance action on the wallet detail screen.

### Changed
- Consistent animation timing across the app; balances and stats animate instead of jumping.

## [1.1.7] - 2026-10-04

### Added
- Wallet detail: tap a category to see its transactions.

### Fixed
- Balance hide/show animation no longer jumps sideways.

## [1.1.6] - 2026-10-04

### Added
- Stats Overview and Structure screens: balance summary and income/expense by category with a donut chart.
- Receipt photos on transactions.
- Wallet transactions screen with month navigation.

### Fixed
- Home sparklines now match the selected Day/Week/Month range.
- Goal screens follow the theme accent.

## [1.1.5] - 2026-10-04

### Added
- Calendar view with per-day income/expense totals.
- Redesigned transaction history with month navigation and daily totals.
- Custom launcher icon.

### Fixed
- Faster transaction detail loading and lighter receipt thumbnails.

## [1.1.4] - 2026-10-04

### Added
- Wallet-to-wallet transfers with a swap button.
- Calculator built into amount fields.
- Undo after deleting a transaction.
- Monthly insights comparing against the previous month.
- Recurring transactions (subscriptions, salary, rent).
- One-tap transaction templates.
- Net worth chart.

## [1.1.3] - 2026-10-04

### Added
- App-wide animations: swipe between tabs, springy nav icons, smooth screen transitions, staggered lists.
- Time picker in the transaction form.

### Fixed
- Receipt photo viewer no longer closes instantly.
- Picking a date no longer resets the time.

## [1.1.2] - 2026-10-04

### Added
- 6 theme colors, including Material You.

### Fixed
- Light mode readability pass across the whole app.

## [1.1.1] - 2026-10-03

### Added
- Change currency after setup (amounts are not converted).
- Backup & restore via a single zip file.
- Debts can appear in the transaction history.
- New full-screen add-debt form.
- Redesigned category management with drag-to-reorder.

### Fixed
- Currency symbol always visible in amount fields.
- More reliable restore and receipt photo storage.

## [1.1.0] - 2026-10-03

### Added
- Release signing for CI builds.

### Fixed
- Database writes are now crash-safe.

### Changed
- Faster stats and lists with database-side aggregation.

## [1.0.1] - 2026-10-03

### Added
- First-launch onboarding (welcome, account, currency, initial balance).
- Interactive stats charts, receipt photo viewer, and detail screens for budgets, debts, wallets, and goals.

### Fixed
- Black screen on launch.
- Live thousand separators while typing amounts.

## [1.0.0] - 2026-10-03

First release: home dashboard, quick expense/income entry, transaction records with receipt photos, wallet transfers, multiple wallets, stats charts, budgets, savings goals, debt tracking, categories, search, CSV/Excel export, passcode + biometric lock, notifications, and a dark-first design with a light theme.

### Fixed
- Wallet balances now update when recording transactions.
