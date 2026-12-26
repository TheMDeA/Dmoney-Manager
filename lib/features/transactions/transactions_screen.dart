import 'package:flutter/material.dart';
import 'package:dmoney_manager/core/widgets/form_sheet.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import '../../core/services/paylater_reminder_sync.dart';
import '../../core/services/sync_refresh.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/app_page_route.dart';
import '../../core/widgets/date_scrubber.dart';
import '../../core/widgets/coin_refresh_indicator.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/screen_header.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/utils/cash_basis.dart';
import '../../core/utils/category_icons.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/stats_period.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../accounts/active_account_banner.dart';
import '../categories/select_category_screen.dart';
import '../stats/widgets/stats_period_picker.dart';
import 'add_transaction_sheet.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import 'widgets/grouped_transaction_list.dart';
import 'widgets/month_overview.dart';
import 'widgets/month_selector.dart';

/// Transaction history: 7-mode date filter (Daily, Weekly, Monthly, Quarterly,
/// Yearly, All, Custom), optional category filter, income/expense overview,
/// and transactions grouped by date with daily totals.
///
/// The fast date scrubber appears for multi-month views (All, Yearly,
/// Quarterly, or Custom spans > 45 days).
class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({
    super.key,
    this.initialMonth,
    this.initialPeriod,
    this.initialCategoryId,
    this.initialCategoryName,
    this.initialCategoryColorHex,
    this.initialCategoryIconKey,
    this.initialKind,
  });

  /// Month the pager opens on when [initialPeriod] is omitted.
  final DateTime? initialMonth;

  /// Explicit starting period (e.g. forwarded from StatsScreen).
  final StatsPeriod? initialPeriod;

  /// Optional starting category filter (e.g. tapped from Stats / Structure).
  final int? initialCategoryId;
  final String? initialCategoryName;
  final String? initialCategoryColorHex;
  final String? initialCategoryIconKey;

  /// Optional transaction kind filter ('income' | 'expense') paired with
  /// [initialCategoryId].
  final String? initialKind;

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  late StatsPeriod _period =
      widget.initialPeriod ??
      StatsPeriod.monthly(
        widget.initialMonth ??
            DateTime(DateTime.now().year, DateTime.now().month),
      );
  late int? _categoryId = widget.initialCategoryId;
  late String? _categoryName = widget.initialCategoryName;
  late String? _categoryColorHex = widget.initialCategoryColorHex;
  late String? _categoryIconKey = widget.initialCategoryIconKey;
  late String? _kindFilter = widget.initialKind;
  final _scrollController = ScrollController();

  /// Bulk selection: ids of selected transactions. Non-empty = selection
  /// mode (checkbox rows, tap toggles, swipes off). Entered via long-press.
  final Set<int> _selected = {};

  /// Latest items from the stream, so bulk actions can resolve ids.
  List<TransactionWithDetails> _latestItems = const [];

  AppDatabase? _streamDb;
  int? _streamAccountId;
  StatsPeriod? _streamPeriod;
  int? _streamCategoryId;
  String? _streamKindFilter;
  late Stream<List<Wallet>> _walletsStream;
  late Stream<List<TransactionWithDetails>> _txStream;

  void _syncStreams(
    AppDatabase db,
    int? accountId,
    StatsPeriod period,
    int? categoryId,
    String? kindFilter,
  ) {
    if (!identical(_streamDb, db)) {
      _walletsStream = db.watchWallets();
    }
    if (!identical(_streamDb, db) ||
        _streamAccountId != accountId ||
        _streamPeriod != period ||
        _streamCategoryId != categoryId ||
        _streamKindFilter != kindFilter) {
      _streamDb = db;
      _streamAccountId = accountId;
      _streamPeriod = period;
      _streamCategoryId = categoryId;
      _streamKindFilter = kindFilter;
      if (categoryId != null) {
        _txStream = db.watchCashTransactionsForCategory(
          categoryId,
          period.from,
          period.to,
          kind: kindFilter,
          accountId: accountId,
        );
      } else {
        _txStream = period.kind == StatsPeriodKind.all
            ? db.watchTransactions(accountId: accountId)
            : db.watchTransactionsInRange(
                period.from,
                period.to,
                accountId: accountId,
              );
      }
    }
  }

  void _clearCategoryFilter() {
    Haptics.select();
    setState(() {
      _categoryId = null;
      _categoryName = null;
      _categoryColorHex = null;
      _categoryIconKey = null;
      _kindFilter = null;
      _selected.clear();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _applyPeriod(StatsPeriod next) {
    if (next == _period) return;
    setState(() {
      _period = next;
      _selected.clear();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _shift(int delta) {
    if (!_period.canShift) return;
    _applyPeriod(_period.shift(delta));
  }

  void _goToCurrentPeriod() {
    _applyPeriod(StatsPeriod.forKind(_period.kind));
  }

  Future<void> _openPeriodSheet() async {
    final picked = await showStatsPeriodSheet(context, current: _period);
    if (picked == null || !mounted) return;
    _applyPeriod(picked);
  }

  Future<void> _pickPeriodDate() async {
    switch (_period.kind) {
      case StatsPeriodKind.monthly:
        final picked = await showMonthYearPicker(context, _period.anchor);
        if (picked == null || !mounted) return;
        _applyPeriod(StatsPeriod.monthly(picked));
      case StatsPeriodKind.daily:
      case StatsPeriodKind.weekly:
        final now = DateTime.now();
        final picked = await showDatePicker(
          context: context,
          initialDate: _period.anchor,
          firstDate: DateTime(2000, 1, 1),
          lastDate: DateTime(now.year + 5, 12, 31),
        );
        if (picked == null || !mounted) return;
        _applyPeriod(
          _period.kind == StatsPeriodKind.daily
              ? StatsPeriod.daily(picked)
              : StatsPeriod.weekly(picked),
        );
      case StatsPeriodKind.custom:
        final picked = await showStatsCustomRangePicker(
          context,
          current: _period,
        );
        if (picked == null || !mounted) return;
        _applyPeriod(picked);
      case StatsPeriodKind.quarterly:
      case StatsPeriodKind.yearly:
      case StatsPeriodKind.all:
        await _openPeriodSheet();
    }
  }

  void _toggleSelect(int id) {
    Haptics.select();
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _clearSelection() => setState(() => _selected.clear());

  void _selectAll() {
    Haptics.select();
    setState(() => _selected.addAll(_latestItems.map((d) => d.transaction.id)));
  }

  List<TransactionWithDetails> get _targets =>
      _latestItems.where((d) => _selected.contains(d.transaction.id)).toList();

  /// Bulk delete with a single undo that restores everything.
  /// Debt-linked entries can't be deleted here — they're skipped.
  Future<void> _bulkDelete() async {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    final targets = _targets;
    if (targets.isEmpty) return;
    final deletable = <TransactionWithDetails>[];
    var skippedPlans = 0;
    for (final d in targets) {
      final t = d.transaction;
      if (t.debtId != null) continue;
      // Like debt rows, a plan purchase with payments is never
      // bulk-deletable: the plan card is the designed path.
      if (t.kind == 'expense' && t.planId != null) {
        final plan = await db.getInstallmentPlan(t.planId!);
        if (plan != null && plan.paidCount > 0) {
          skippedPlans++;
          continue;
        }
      }
      deletable.add(d);
    }
    final skipped = targets.length - deletable.length;
    if (deletable.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            skippedPlans > 0 && skippedPlans == skipped
                ? l10n.txPlanPurchaseHasPayments
                : l10n.txDebtDeleteHere,
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(l10n.txDeleteRecordsTitle(deletable.length)),
        content: Text(l10n.txUndoDeleteHint),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () {
              Haptics.medium();
              Navigator.pop(context, true);
            },
            style: FilledButton.styleFrom(backgroundColor: context.expense),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    // Snapshot everything first so undo can restore it all.
    final backup = <({Transaction t, List<TransactionPhoto> photos})>[];
    for (final d in deletable) {
      backup.add((
        t: d.transaction,
        photos: await db.watchPhotos(d.transaction.id).first,
      ));
      // Transfers take their fee rows with them on delete; snapshot
      // those too (right after the transfer, so undo restores the
      // transfer before the rows that reference it).
      if (d.transaction.kind == 'transfer') {
        for (final f in await db.transferFeeRows(d.transaction.id)) {
          backup.add((t: f, photos: await db.watchPhotos(f.id).first));
        }
      }
    }
    // Unpaid plans removed alongside their purchases are collected
    // so undo can restore them before the transactions that link them.
    final deletedPlans = <InstallmentPlan>[];
    for (final b in backup) {
      final plan = await db.deleteTransaction(b.t.id);
      if (plan != null) deletedPlans.add(plan);
    }
    // Deleting records on paylater wallets changes what they owe.
    final affectedWallets = <int>{
      for (final b in backup) b.t.walletId,
      for (final b in backup)
        if (b.t.toWalletId != null) b.t.toWalletId!,
    };
    for (final id in affectedWallets) {
      await syncPaylaterReminder(db, id);
    }
    _clearSelection();
    // Don't let rapid deletes queue up a seemingly endless snackbar.
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          skipped > 0
              ? l10n.txDeletedWithSkipped(deletable.length, skipped)
              : l10n.txRecordsDeleted(deletable.length),
        ),
        duration: const Duration(seconds: 5),
        // Action snackbars persist by default; time out as intended.
        persist: false,
        action: SnackBarAction(
          label: l10n.txUndo,
          onPressed: () async {
            Haptics.light();
            for (final p in deletedPlans) {
              await db.restoreInstallmentPlan(p);
            }
            for (final b in backup) {
              await db.restoreTransaction(b.t, b.photos);
            }
            for (final id in affectedWallets) {
              await syncPaylaterReminder(db, id);
            }
            messenger.clearSnackBars();
            messenger.showSnackBar(
              SnackBar(
                content: Text(l10n.txRecordsRestored),
                duration: Duration(seconds: 2),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Moves every selected record to one picked category. Only offered for
  /// a uniform selection (all income or all expense, no transfers/debt).
  Future<void> _bulkRecategorize() async {
    final l10n = AppLocalizations.of(context)!;
    final targets = _targets;
    final kinds = {for (final d in targets) d.transaction.kind};
    final uniform =
        targets.isNotEmpty &&
        kinds.length == 1 &&
        (kinds.first == 'income' || kinds.first == 'expense') &&
        targets.every((d) => d.transaction.debtId == null);
    if (!uniform) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.txSelectOneType)));
      return;
    }
    final picked = await Navigator.of(context).push<Category>(
      AppPageRoute(
        builder: (_) =>
            SelectCategoryScreen(initialKind: kinds.first, lockKind: true),
      ),
    );
    if (picked == null || !mounted) return;
    final db = ref.read(databaseProvider);
    Haptics.medium();
    for (final d in targets) {
      final t = d.transaction;
      await db.updateTransaction(
        id: t.id,
        walletId: t.walletId,
        categoryId: picked.id,
        kind: t.kind,
        amount: t.amount,
        note: t.note,
        memo: t.memo,
        date: t.date,
      );
    }
    final count = targets.length;
    _clearSelection();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      // gen-l10n orders params alphabetically: category, count.
      SnackBar(content: Text(l10n.txRecordsMoved(picked.name, count))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final accountId = ref.watch(selectedAccountProvider);
    _syncStreams(db, accountId, _period, _categoryId, _kindFilter);
    final all = _period.kind == StatsPeriodKind.all;
    final isCurrent = _period.isCurrent();
    final useScrubber =
        all ||
        _period.kind == StatsPeriodKind.yearly ||
        _period.kind == StatsPeriodKind.quarterly ||
        (_period.kind == StatsPeriodKind.custom && _period.totalDays > 45);
    final selecting = _selected.isNotEmpty;
    // Back exits selection mode first; the route only pops when idle.
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selected.isNotEmpty) _clearSelection();
      },
      child: Scaffold(
        appBar: selecting
            ? AppBar(
                leading: IconButton(
                  tooltip: l10n.txClearSelection,
                  icon: const Icon(Icons.close),
                  onPressed: _clearSelection,
                ),
                title: Text(l10n.txSelected(_selected.length)),
                actions: [
                  IconButton(
                    tooltip: l10n.txSelectAll,
                    icon: const Icon(Icons.select_all),
                    onPressed: _selectAll,
                  ),
                  IconButton(
                    tooltip: l10n.commonDelete,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _bulkDelete,
                  ),
                  IconButton(
                    tooltip: l10n.txChangeCategory,
                    icon: const Icon(Icons.category_outlined),
                    onPressed: _bulkRecategorize,
                  ),
                ],
              )
            : AppBar(
                title: Text(l10n.txTransactions),
                actions: [
                  AnimatedSwitcher(
                    duration: AppMotion.normal,
                    child: isCurrent
                        ? const SizedBox.shrink(key: ValueKey('no-jump'))
                        : Padding(
                            key: ValueKey('jump-${_period.kind}'),
                            padding: const EdgeInsets.only(right: 8),
                            child: HeaderPillButton(
                              label: _period.jumpToCurrentLabel(l10n),
                              onTap: _goToCurrentPeriod,
                            ),
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: StatsPeriodFilterButton(
                      kind: _period.kind,
                      onTap: _openPeriodSheet,
                    ),
                  ),
                ],
              ),
        body: StreamBuilder<List<Wallet>>(
          stream: _walletsStream,
          builder: (context, wSnap) {
            // Wallet-kind lookup for the cash-basis rule: a transfer
            // counts as an expense only when its destination is a
            // paylater wallet.
            final walletKinds = {
              for (final w in (wSnap.data ?? const <Wallet>[])) w.id: w.kind,
            };
            return StreamBuilder<List<TransactionWithDetails>>(
              stream: _txStream,
              builder: (context, snap) {
                final items = snap.data ?? const <TransactionWithDetails>[];
                _latestItems = items;
                var income = 0;
                var expense = 0;
                for (final d in items) {
                  final t = d.transaction;
                  // Cash basis: paylater purchases don't count, but a
                  // transfer into a paylater wallet counts as an expense.
                  final destKind = t.toWalletId == null
                      ? null
                      : walletKinds[t.toWalletId];
                  income += cashIncomeOf(
                    kind: t.kind,
                    sourceWalletKind: d.wallet.kind,
                    destWalletKind: destKind,
                    amount: t.amount,
                  );
                  expense += cashExpenseOf(
                    kind: t.kind,
                    sourceWalletKind: d.wallet.kind,
                    destWalletKind: destKind,
                    amount: t.amount,
                  );
                }
                final chipColor = _categoryColorHex != null
                    ? colorFromHex(_categoryColorHex!)
                    : context.accent;
                return Column(
                  children: [
                    const ActiveAccountBanner(),
                    StatsPeriodSelector(
                      period: _period,
                      onShift: _shift,
                      onPick: _pickPeriodDate,
                    ),
                    if (_categoryId != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Material(
                            color: chipColor.withValues(alpha: 0.14),
                            shape: StadiumBorder(
                              side: BorderSide(
                                color: chipColor.withValues(alpha: 0.4),
                              ),
                            ),
                            child: InkWell(
                              customBorder: const StadiumBorder(),
                              onTap: _clearCategoryFilter,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  6,
                                  8,
                                  6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _categoryIconKey != null
                                          ? iconForKey(_categoryIconKey!)
                                          : Icons.category_outlined,
                                      size: 15,
                                      color: chipColor,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _categoryName ?? l10n.statsUnknown,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurface,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      Icons.close,
                                      size: 15,
                                      color: context.textMuted,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    MonthOverview(income: income, expense: expense),
                    Expanded(
                      child: !snap.hasData
                          ? const SkeletonTransactionList()
                          : items.isEmpty
                          ? CoinRefreshIndicator(
                              onRefresh: () =>
                                  runPullToRefreshSync(context, ref),
                              child: LayoutBuilder(
                                builder: (context, constraints) =>
                                    SingleChildScrollView(
                                      physics:
                                          const AlwaysScrollableScrollPhysics(),
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          minHeight: constraints.maxHeight,
                                        ),
                                        child: EmptyState(
                                          icon: Icons.receipt_long_outlined,
                                          title: l10n.txNoTransactions,
                                          message: all
                                              ? l10n.txNothingYet
                                              : l10n.txNothingThisMonth,
                                          actionLabel: l10n.txAddTransaction,
                                          onAction: () => showSnackSheet(
                                            context,
                                            (_) => const AddTransactionSheet(),
                                          ),
                                        ),
                                      ),
                                    ),
                              ),
                            )
                          : CoinRefreshIndicator(
                              onRefresh: () =>
                                  runPullToRefreshSync(context, ref),
                              child: useScrubber
                                  ? DateScrubber(
                                      controller: _scrollController,
                                      itemDates: [
                                        for (final d in items)
                                          d.transaction.date,
                                      ],
                                      child: GroupedTransactionList(
                                        items: items,
                                        controller: _scrollController,
                                        selectedIds: _selected,
                                        onToggleSelected: _toggleSelect,
                                      ),
                                    )
                                  : GroupedTransactionList(
                                      items: items,
                                      selectedIds: _selected,
                                      onToggleSelected: _toggleSelect,
                                    ),
                            ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
