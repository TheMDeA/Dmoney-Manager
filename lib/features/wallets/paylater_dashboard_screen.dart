import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/app_prefs.dart';
import '../../core/services/paylater_reminder_sync.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/paylater.dart';
import '../../core/widgets/animated_progress_bar.dart';
import '../../core/widgets/app_page_route.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/form_sheet.dart';
import '../../core/widgets/glass_card.dart';
import '../../core/widgets/sliding_segmented.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import '../categories/category_picker_section.dart';
import '../transactions/widgets/transaction_tile.dart';
import 'wallet_detail_screen.dart';

/// Full Paylater dashboard, opened from the Paylater summary card on the
/// Wallets screen. Shows what is owed across all paylater wallets, what
/// comes due next, installment plans, this month's paylater spending,
/// and the freeze toggle.
///
/// Interest and fees on rated plans are split out at payment time as
/// linked `'Paylater fee'` expense rows on the payer wallet (via
/// `transferId`), keeping the paylater wallet balance equal to principal
/// alone so full payoff settles cleanly to zero instead of overpaying.
class PaylaterDashboardScreen extends ConsumerStatefulWidget {
  const PaylaterDashboardScreen({super.key});

  static void open(BuildContext context) {
    Navigator.push(
      context,
      AppPageRoute(builder: (_) => const PaylaterDashboardScreen()),
    );
  }

  @override
  ConsumerState<PaylaterDashboardScreen> createState() =>
      _PaylaterDashboardScreenState();
}

class _PaylaterDashboardScreenState
    extends ConsumerState<PaylaterDashboardScreen> {
  String _planTab = 'active';
  int? _selectedProviderWalletId;

  AppDatabase? _cachedDb;
  DateTime? _cachedMonthKey;
  Stream<List<Wallet>>? _walletsStream;
  Stream<List<InstallmentPlan>>? _plansStream;
  Stream<List<TransactionWithDetails>>? _monthTxsStream;

  void _ensureStreams(AppDatabase db, DateTime now) {
    final monthKey = DateTime(now.year, now.month);
    if (!identical(_cachedDb, db)) {
      _cachedDb = db;
      _walletsStream = db.watchWallets();
      _plansStream = db.watchInstallmentPlans();
      _cachedMonthKey = null;
    }
    if (_cachedMonthKey != monthKey) {
      _cachedMonthKey = monthKey;
      final monthStart = DateTime(now.year, now.month, 1);
      final monthEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
      _monthTxsStream = db.watchTransactionsInRange(monthStart, monthEnd);
    }
  }

  String _formatForSnack(int amount) {
    final text = formatMoney(amount);
    return ref.read(balanceHiddenProvider) ? maskMoneyText(text) : text;
  }

  void _snack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    final now = DateTime.now();
    _ensureStreams(db, now);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.paylaterTitle)),
      body: StreamBuilder<List<Wallet>>(
        stream: _walletsStream,
        builder: (context, walSnap) {
          final wallets = walSnap.data ?? const <Wallet>[];
          final paylater = paylaterWallets(wallets);
          if (paylater.isEmpty) {
            return EmptyState(
              icon: Icons.credit_card_outlined,
              title: l10n.paylaterNoWallets,
              message: l10n.paylaterNoWalletsMessage,
            );
          }
          final outstanding = totalPaylaterOutstanding(wallets);
          final ratio = paylaterLimitUsedRatio(wallets);
          final availableCredit = totalPaylaterAvailableCredit(wallets);
          return StreamBuilder<List<InstallmentPlan>>(
            stream: _plansStream,
            builder: (context, planSnap) {
              final plans = planSnap.data ?? const <InstallmentPlan>[];
              final next = nextPaylaterDue(wallets, now, plans: plans);
              final walletsById = {for (final w in paylater) w.id: w};
              final forecast = buildUpcomingBillsForecast(
                plans,
                walletsById,
                now,
              );
              final dueSummary = heroDueSummary(
                wallets,
                now,
                plans: plans,
                forecast: forecast,
              );
              return StreamBuilder<List<TransactionWithDetails>>(
                stream: _monthTxsStream,
                builder: (context, txSnap) {
                  final monthTxs =
                      txSnap.data ?? const <TransactionWithDetails>[];
                  final paylaterIds = paylater.map((w) => w.id).toSet();
                  final monthSpending = monthTxs
                      .where(
                        (d) =>
                            paylaterIds.contains(d.transaction.walletId) &&
                            d.transaction.kind == 'expense',
                      )
                      .fold(0, (s, d) => s + d.transaction.amount);
                  // Repayments are transfers, so they never appear in
                  // spending above — surface them as their own line
                  // instead of reclassifying them as expenses (which
                  // would stop the debt from going down).
                  final monthRepayments = paylaterRepayments(
                    monthTxs.map((d) => d.transaction),
                    paylaterIds,
                  );
                  return ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      _heroCard(
                        outstanding,
                        dueSummary,
                        ratio,
                        availableCredit,
                        hidden,
                      ),
                      const SizedBox(height: 12),
                      if (next != null) ...[
                        _nextDueCard(
                          next.wallet,
                          next.dueDate,
                          wallets,
                          plans,
                          now,
                          hidden,
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (forecast.isNotEmpty) ...[
                        _upcomingBillsSection(
                          forecast,
                          plans,
                          walletsById,
                          wallets,
                          now,
                          hidden,
                        ),
                        const SizedBox(height: 12),
                      ],
                      _SectionLabel(l10n.paylaterProviders),
                      const SizedBox(height: 8),
                      for (final w in paylater) ...[
                        _providerCard(w, plans, wallets, now, hidden),
                        const SizedBox(height: 8),
                      ],
                      const SizedBox(height: 12),
                      _plansSection(plans, paylater, wallets, now, hidden),
                      const SizedBox(height: 12),
                      _costsCard(monthSpending, monthRepayments, hidden),
                      const SizedBox(height: 12),
                      _freezeCard(),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget? _dueBadge(DueUrgency? urgency) {
    if (urgency == null || urgency == DueUrgency.upcoming) return null;
    final l10n = AppLocalizations.of(context)!;
    final (Color color, IconData icon, String label, double bgAlpha) =
        switch (urgency) {
      DueUrgency.overdue => (
        context.expense,
        Icons.error_outline_rounded,
        l10n.paylaterOverdue,
        0.14,
      ),
      DueUrgency.dueToday => (
        context.warning,
        Icons.schedule_rounded,
        l10n.paylaterDueToday,
        0.16,
      ),
      DueUrgency.dueSoon => (
        context.warning,
        Icons.schedule_rounded,
        l10n.paylaterDueSoon,
        0.16,
      ),
      DueUrgency.upcoming => (
        context.textMuted,
        Icons.schedule_rounded,
        '',
        0.0,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: bgAlpha),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroCard(
    int outstanding,
    ({int amount, DateTime? fallbackMonth}) dueSummary,
    double? ratio,
    int? availableCredit,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    final dueLabel = dueSummary.fallbackMonth == null
        ? l10n.paylaterDueThisCycle
        : l10n.paylaterDueInMonth(formatMonthYear(dueSummary.fallbackMonth!));
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.paylaterTotalOutstanding,
            style: TextStyle(color: context.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 4),
          Text(
            m(outstanding),
            style: AppTextStyles.displayBalance.copyWith(
              fontSize: 32,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _heroStat(dueLabel, m(dueSummary.amount))),
              Expanded(
                child: _heroStat(
                  l10n.paylaterLimitUsedLabel,
                  ratio == null
                      ? l10n.paylaterNoLimitSet
                      : '${(ratio * 100).round()}%',
                  subtitle: availableCredit == null
                      ? null
                      : l10n.paylaterAvailableCredit(m(availableCredit)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroStat(String label, String value, {String? subtitle}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: context.textMuted, fontSize: 12)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: context.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(color: context.textMuted, fontSize: 11),
          ),
        ],
      ],
    );
  }

  Widget _nextDueCard(
    Wallet wallet,
    DateTime dueDate,
    List<Wallet> wallets,
    List<InstallmentPlan> plans,
    DateTime now,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    // The button pays what this card shows: the installments that
    // fall due together on the next due date (one plan or several),
    // or the full outstanding for a wallet with no payable plan.
    final group = dueInstallmentGroup(plans, wallet);
    final amount = group?.amount ?? paylaterOutstanding(wallet);
    final shownDue = group?.dueDate ?? dueDate;
    final badge = _dueBadge(classifyDueDate(shownDue, now));
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    return GlassCard(
      glowColor: context.accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.paylaterNextDue,
                  style: TextStyle(color: context.textMuted, fontSize: 13),
                ),
              ),
              ?badge,
            ],
          ),
          const SizedBox(height: 4),
          Text(
            wallet.name,
            style: TextStyle(
              color: context.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            l10n.paylaterNextDueDetail(m(amount), formatDate(shownDue)),
            style: TextStyle(color: context.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => _payDue(wallet, wallets),
              child: Text(
                group == null
                    ? l10n.paylaterMarkAsPaid
                    : group.plans.length == 1
                    ? l10n.paylaterPayInstallment
                    : l10n.paylaterPayInstallments,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _upcomingBillsSection(
    List<UpcomingBillBucket> buckets,
    List<InstallmentPlan> plans,
    Map<int, Wallet> walletsById,
    List<Wallet> allWallets,
    DateTime now,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(l10n.paylaterUpcomingBills),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < buckets.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 136),
                  child: GlassCard(
                    onTap: () {
                      Haptics.select();
                      _showUpcomingBucketSheet(
                        buckets[i],
                        plans,
                        walletsById,
                        allWallets,
                        now,
                        hidden,
                      );
                    },
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    borderRadius: 16,
                    glowColor: buckets[i].isOverdue ? context.expense : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              buckets[i].isOverdue
                                  ? l10n.paylaterOverdue
                                  : formatMonthYear(buckets[i].month),
                              style: TextStyle(
                                color: buckets[i].isOverdue
                                    ? context.expense
                                    : context.textMuted,
                                fontSize: 12,
                                fontWeight: buckets[i].isOverdue
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 14,
                              color: buckets[i].isOverdue
                                  ? context.expense
                                  : context.textMuted,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          m(buckets[i].amount),
                          style: TextStyle(
                            color: context.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.paylaterBillCount(buckets[i].installmentCount),
                          style: TextStyle(
                            color: context.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showUpcomingBucketSheet(
    UpcomingBillBucket bucket,
    List<InstallmentPlan> plans,
    Map<int, Wallet> walletsById,
    List<Wallet> allWallets,
    DateTime now,
    bool hidden,
  ) async {
    final entries = upcomingBillEntriesForBucket(
      bucket,
      plans,
      walletsById,
      now,
    );
    if (entries.isEmpty) return;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    final selectedToPay = await showModalBottomSheet<UpcomingBillEntry>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final l10n = AppLocalizations.of(ctx)!;
        final title = bucket.isOverdue
            ? l10n.paylaterOverdue
            : formatMonthYear(bucket.month);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.55,
          minChildSize: 0.35,
          maxChildSize: 0.85,
          builder: (ctx, scrollController) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              color: bucket.isOverdue
                                  ? ctx.expense
                                  : ctx.textPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${m(bucket.amount)} · ${l10n.paylaterBillCount(bucket.installmentCount)}',
                            style: TextStyle(
                              color: ctx.textMuted,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final e = entries[i];
                    final subtitleParts = <String>[
                      if (e.wallet != null) e.wallet!.name,
                      l10n.paylaterInstallmentOf(
                        e.installmentIndex + 1,
                        e.plan.totalCount,
                      ),
                      formatDate(e.dueDate),
                    ];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.plan.name,
                                  style: TextStyle(
                                    color: ctx.textPrimary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  subtitleParts.join(' · '),
                                  style: TextStyle(
                                    color: ctx.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                m(e.amount),
                                style: TextStyle(
                                  color: ctx.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (e.isNextPayable)
                                TextButton(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => Navigator.of(ctx).pop(e),
                                  child: Text(l10n.paylaterPayBill),
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
    if (selectedToPay != null && mounted) {
      await _payInstallments(
        selectedToPay.plan,
        selectedToPay.wallet,
        allWallets,
        count: 1,
      );
    }
  }

  /// The payer picker shared by every payment flow on this screen.
  /// Shows the no-payer snack and returns null when there is no
  /// non-paylater wallet to pay from. Warns and asks for confirmation when the
  /// chosen wallet's balance is below [requiredAmount].
  Future<Wallet?> _pickPayer(
    List<Wallet> allWallets, {
    int? requiredAmount,
  }) async {
    final payers = allWallets.where((w) => w.kind != 'paylater').toList();
    if (payers.isEmpty) {
      _snack(AppLocalizations.of(context)!.paylaterNeedPayer);
      return null;
    }
    final picked = await showDialog<Wallet>(
      context: context,
      builder: (ctx) {
        final l10n = AppLocalizations.of(ctx)!;
        final hidden = ref.read(balanceHiddenProvider);
        return AlertDialog(
          title: Text(l10n.paylaterPayFrom),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final p in payers) ...[
                  Builder(
                    builder: (tileCtx) {
                      final insufficient =
                          requiredAmount != null && p.balance < requiredAmount;
                      return ListTile(
                        title: Text(p.name),
                        subtitle: insufficient
                            ? Text(
                                l10n.paylaterInsufficientBalance,
                                style: TextStyle(
                                  color: tileCtx.warning,
                                  fontSize: 12,
                                ),
                              )
                            : null,
                        trailing: Text(
                          hidden
                              ? maskMoneyText(formatMoney(p.balance))
                              : formatMoney(p.balance),
                          style: insufficient
                              ? TextStyle(color: tileCtx.warning)
                              : null,
                        ),
                        onTap: () => Navigator.of(ctx).pop(p),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) return null;
    if (requiredAmount != null && picked.balance < requiredAmount) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final l10n = AppLocalizations.of(ctx)!;
          return AlertDialog(
            title: Text(l10n.paylaterInsufficientBalanceTitle),
            content: Text(l10n.paylaterInsufficientBalanceConfirm(picked.name)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l10n.commonCancel),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l10n.paylaterPayAnyway),
              ),
            ],
          );
        },
      );
      if (confirmed != true) return null;
    }
    return picked;
  }

  /// Pays what the Next due card shows: the installments falling due
  /// together on the next due date (one plan or several), or — for a
  /// wallet with no payable plan — the full outstanding amount.
  /// A single plan's payment goes through the installment flow, so it is
  /// linked to the plan and advances its counter; the reminder is then
  /// refreshed with the new outstanding amount (or cancelled when
  /// nothing is owed anymore).
  Future<void> _payDue(Wallet wallet, List<Wallet> allWallets) async {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    final group = dueInstallmentGroup(
      await db.plansForWallet(wallet.id),
      wallet,
    );
    if (!mounted) return;
    if (group != null && group.plans.length == 1) {
      await _payInstallments(group.plans.single, wallet, allWallets, count: 1);
      await _refreshDueReminder(wallet.id);
      return;
    }
    if (group != null) {
      final payer = await _pickPayer(allWallets, requiredAmount: group.amount);
      if (payer == null || !mounted) return;
      Haptics.medium();
      // One transaction for the whole group: every installment due
      // that day is paid and advanced together, or none of them are.
      await db.transaction(() async {
        int? feeCat;
        for (final p in group.plans) {
          final split = installmentPaymentSplit(p, p.paidCount);
          if (split.principal + split.fee <= 0) continue;
          if (split.fee > 0) feeCat ??= await db.paylaterFeeCategoryId;
          await db.addTransfer(
            fromWalletId: payer.id,
            toWalletId: wallet.id,
            amount: split.principal,
            fee: split.fee,
            feeCategory: split.fee > 0 ? feeCat : null,
            feeNote: 'Installment fee: ${p.name}',
            note: 'Installment payment: ${p.name}',
            planId: p.id,
          );
          await db.markInstallmentPaid(p.id);
        }
      });
      await _refreshDueReminder(wallet.id);
      if (!mounted) return;
      _snack(l10n.paylaterPaidTo(_formatForSnack(group.amount), wallet.name));
      return;
    }
    final amount = paylaterOutstanding(wallet);
    if (amount <= 0) return;
    final payer = await _pickPayer(allWallets, requiredAmount: amount);
    if (payer == null || !mounted) return;
    Haptics.medium();
    await db.addTransfer(
      fromWalletId: payer.id,
      toWalletId: wallet.id,
      amount: amount,
      note: 'Paylater payment',
    );
    await _refreshDueReminder(wallet.id);
    if (!mounted) return;
    _snack(l10n.paylaterPaidTo(_formatForSnack(amount), wallet.name));
  }

  /// Reschedules the wallet's due reminder with its current outstanding
  /// amount, or cancels it when nothing is owed anymore.
  Future<void> _refreshDueReminder(int walletId) =>
      syncPaylaterReminder(ref.read(databaseProvider), walletId);

  Future<void> _onTapPayPlan(
    InstallmentPlan p,
    Wallet? planWallet,
    List<Wallet> allWallets,
    bool hidden,
  ) async {
    final remainingCount = p.totalCount - p.paidCount;
    if (remainingCount <= 0) return;
    if (remainingCount == 1) {
      await _payInstallments(p, planWallet, allWallets, count: 1);
      return;
    }
    final picked = await _pickInstallmentPaymentCount(p, hidden);
    if (picked == null || !mounted) return;
    await _payInstallments(p, planWallet, allWallets, count: picked);
  }

  Future<int?> _pickInstallmentPaymentCount(
    InstallmentPlan p,
    bool hidden,
  ) {
    final remainingCount = p.totalCount - p.paidCount;
    var customCount = remainingCount >= 3 ? 2 : remainingCount;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    return showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final l10n = AppLocalizations.of(ctx)!;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.paylaterPaySheetTitle(p.name),
                    style: TextStyle(
                      color: ctx.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.paylaterRemainingLeft(m(planRemaining(p))),
                    style: TextStyle(color: ctx.textMuted, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.looks_one_outlined),
                    title: Text(l10n.paylaterPayOneInstallment),
                    trailing: Text(
                      m(installmentDueAmount(p)),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onTap: () => Navigator.of(ctx).pop(1),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.done_all_rounded),
                    title: Text(l10n.paylaterPayOffRemaining(remainingCount)),
                    trailing: Text(
                      m(planRemaining(p)),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onTap: () => Navigator.of(ctx).pop(remainingCount),
                  ),
                  if (remainingCount >= 3) ...[
                    const Divider(height: 20),
                    Text(
                      l10n.paylaterPayCustomCountLabel,
                      style: TextStyle(
                        color: ctx.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        IconButton(
                          onPressed: customCount > 1
                              ? () => setSheetState(() => customCount--)
                              : null,
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        Expanded(
                          child: Center(
                            child: Text(
                              '$customCount / $remainingCount',
                              style: TextStyle(
                                color: ctx.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: customCount < remainingCount
                              ? () => setSheetState(() => customCount++)
                              : null,
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(customCount),
                      child: Text(
                        l10n.paylaterPayCountAction(
                          customCount,
                          m(multiInstallmentAmount(p, customCount)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Pays [count] installments of [p] as real transfers — same pattern as
  /// [_payDue]: pick a payer wallet, record one linked transfer + advance per
  /// installment so derived reconciliation stays exact.
  Future<void> _payInstallments(
    InstallmentPlan p,
    Wallet? planWallet,
    List<Wallet> allWallets, {
    int count = 1,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    if (planWallet == null) {
      _snack(l10n.paylaterWalletNotFound);
      return;
    }
    final db = ref.read(databaseProvider);
    final remainingCount = p.totalCount - p.paidCount;
    final steps = count.clamp(0, remainingCount < 0 ? 0 : remainingCount);
    if (steps <= 0) return;
    final totalToPay = multiInstallmentAmount(p, steps);
    if (totalToPay <= 0) return;
    final payer = await _pickPayer(allWallets, requiredAmount: totalToPay);
    if (payer == null || !mounted) return;
    Haptics.medium();
    // One transaction: the money moves and the counter advances
    // together or not at all — one transfer per paid installment keeps
    // reconcileDerivedState() and paidCount aligned.
    await db.transaction(() async {
      int? feeCat;
      for (var i = 0; i < steps; i++) {
        final split = installmentPaymentSplit(p, p.paidCount + i);
        if (split.principal + split.fee <= 0) continue;
        if (split.fee > 0) feeCat ??= await db.paylaterFeeCategoryId;
        await db.addTransfer(
          fromWalletId: payer.id,
          toWalletId: planWallet.id,
          amount: split.principal,
          fee: split.fee,
          feeCategory: split.fee > 0 ? feeCat : null,
          feeNote: 'Installment fee: ${p.name}',
          note: 'Installment payment: ${p.name}',
          planId: p.id,
        );
        await db.markInstallmentPaid(p.id);
      }
    });
    await _refreshDueReminder(planWallet.id);
    if (!mounted) return;
    final formatted = _formatForSnack(totalToPay);
    if (steps == 1) {
      _snack(l10n.paylaterPaidInstallment(formatted, p.name));
    } else if (steps == remainingCount) {
      _snack(l10n.paylaterPaidOffPlan(formatted, p.name));
    } else {
      _snack(l10n.paylaterPaidMultipleInstallments(formatted, steps, p.name));
    }
  }

  Widget _providerCard(
    Wallet w,
    List<InstallmentPlan> plans,
    List<Wallet> allWallets,
    DateTime now,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    final outstanding = paylaterOutstanding(w);
    final hasLimit = w.creditLimit != null && w.creditLimit! > 0;
    final ratio = hasLimit
        ? (outstanding / w.creditLimit!).clamp(0.0, 1.0)
        : null;
    final available = hasLimit
        ? (w.creditLimit! - outstanding).clamp(0, w.creditLimit!)
        : null;
    final group = dueInstallmentGroup(plans, w);
    final due = group?.dueDate ?? walletNextDueDate(w, now);
    final nextAmount = group?.amount;
    final hasDue = group != null || outstanding > 0;
    final canPay = (nextAmount ?? outstanding) > 0;
    final badge = (!hasDue || due == null)
        ? null
        : _dueBadge(classifyDueDate(due, now));
    return GlassCard(
      onTap: () {
        Haptics.select();
        Navigator.push(
          context,
          AppPageRoute(builder: (_) => WalletDetailScreen(walletId: w.id)),
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  w.name,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                m(outstanding),
                style: TextStyle(
                  color: context.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (ratio != null) ...[
            _LimitBar(ratio: ratio, colorByUtilization: true),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.paylaterOfLimitUsed(m(w.creditLimit!), m(outstanding)),
                    style: TextStyle(color: context.textMuted, fontSize: 12),
                  ),
                ),
                if (available != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    l10n.paylaterAvailableCredit(m(available)),
                    style: TextStyle(color: context.textMuted, fontSize: 11),
                  ),
                ],
              ],
            ),
          ] else
            Text(
              l10n.paylaterNoLimitSet,
              style: TextStyle(color: context.textMuted, fontSize: 12),
            ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  due == null
                      ? l10n.paylaterNoDueDate
                      : nextAmount != null && nextAmount > 0
                      ? l10n.paylaterProviderNextBill(
                          formatDate(due),
                          m(nextAmount),
                        )
                      : l10n.paylaterDueDate(formatDate(due)),
                  style: TextStyle(color: context.textMuted, fontSize: 12),
                ),
              ),
              if (badge != null) ...[const SizedBox(width: 8), badge],
              if (canPay) ...[
                const SizedBox(width: 4),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => _payDue(w, allWallets),
                  child: Text(l10n.paylaterPayBill),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _plansSection(
    List<InstallmentPlan> plans,
    List<Wallet> paylater,
    List<Wallet> allWallets,
    DateTime now,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final walletsById = {for (final w in paylater) w.id: w};
    final selectedWalletId =
        paylater.length >= 2 &&
            _selectedProviderWalletId != null &&
            walletsById.containsKey(_selectedProviderWalletId)
        ? _selectedProviderWalletId
        : null;
    final filteredPlans = selectedWalletId == null
        ? plans
        : plans.where((p) => p.walletId == selectedWalletId).toList();
    final activePlans = sortActivePlans(
      filteredPlans.where((p) => !isPlanComplete(p)).toList(),
      walletsById,
    );
    final completedPlans = sortCompletedPlans(
      filteredPlans.where(isPlanComplete).toList(),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _SectionLabel(l10n.paylaterPlans)),
            TextButton.icon(
              onPressed: () => _addPlanSheet(paylater),
              icon: const Icon(Icons.add, size: 18),
              label: Text(l10n.paylaterAddPlan),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (plans.isEmpty)
          Text(
            l10n.paylaterNoPlans,
            style: TextStyle(color: context.textMuted, fontSize: 13),
          )
        else ...[
          SlidingSegmented<String>(
            values: const ['active', 'completed'],
            labels: [
              l10n.paylaterTabActive(activePlans.length),
              l10n.paylaterTabCompleted(completedPlans.length),
            ],
            selected: _planTab,
            onChanged: (v) {
              Haptics.select();
              setState(() => _planTab = v);
            },
          ),
          if (paylater.length >= 2) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _providerFilterChip(
                    null,
                    l10n.commonAll,
                    selectedWalletId == null,
                  ),
                  for (final w in paylater)
                    _providerFilterChip(
                      w.id,
                      w.name,
                      selectedWalletId == w.id,
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? const Duration(milliseconds: 1)
                : AppMotion.normal,
            curve: AppMotion.enter,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? const Duration(milliseconds: 1)
                  : AppMotion.normal,
              switchInCurve: AppMotion.enter,
              switchOutCurve: AppMotion.exit,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.03),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: Column(
                key: ValueKey('plans-$_planTab-$selectedWalletId'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_planTab == 'active')
                    if (activePlans.isEmpty)
                      _plansEmptyBanner(
                        icon: completedPlans.isNotEmpty
                            ? Icons.check_circle_outline
                            : Icons.receipt_long_outlined,
                        message: completedPlans.isNotEmpty
                            ? l10n.paylaterAllPaidOff
                            : l10n.paylaterNoActivePlans,
                      )
                    else
                      for (final p in activePlans) ...[
                        _planCard(
                          p,
                          walletsById[p.walletId],
                          allWallets,
                          now,
                          hidden,
                        ),
                        const SizedBox(height: 8),
                      ]
                  else if (completedPlans.isEmpty)
                    _plansEmptyBanner(
                      icon: Icons.history_rounded,
                      message: l10n.paylaterNoCompletedPlans,
                    )
                  else
                    for (final p in completedPlans) ...[
                      _completedPlanCard(p, walletsById[p.walletId], hidden),
                      const SizedBox(height: 8),
                    ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _providerFilterChip(int? walletId, String label, bool selected) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        selectedColor: context.accent,
        labelStyle: TextStyle(
          color: selected
              ? onAccent(context.accent)
              : Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        onSelected: (_) {
          Haptics.select();
          setState(() => _selectedProviderWalletId = walletId);
        },
      ),
    );
  }

  Widget _plansEmptyBanner({
    required IconData icon,
    required String message,
  }) {
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Row(
        children: [
          Icon(icon, size: 20, color: context.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: context.textMuted, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _planCard(
    InstallmentPlan p,
    Wallet? wallet,
    List<Wallet> allWallets,
    DateTime now,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    final complete = isPlanComplete(p);
    final due = nextInstallmentDueDate(
      p,
      wallet?.dueDay,
      walletStatementDay: wallet?.statementDay,
    );
    final badge = due == null ? null : _dueBadge(classifyDueDate(due, now));
    // Tapping the card opens the plan's history: its purchase plus
    // every installment payment. The buttons inside still win their
    // own taps.
    return GlassCard(
      onTap: () {
        Haptics.select();
        _showPlanHistory(p);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  p.name,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                l10n.paylaterRemainingLeft(m(planRemaining(p))),
                style: TextStyle(color: context.textMuted, fontSize: 12),
              ),
            ],
          ),
          if (wallet != null || badge != null) ...[
            const SizedBox(height: 2),
            Row(
              children: [
                if (wallet != null)
                  Expanded(
                    child: Text(
                      wallet.name,
                      style: TextStyle(color: context.textMuted, fontSize: 12),
                    ),
                  )
                else
                  const Spacer(),
                ?badge,
              ],
            ),
          ],
          const SizedBox(height: 8),
          _LimitBar(ratio: planProgress(p)),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  due == null
                      ? l10n.paylaterPlanProgress(
                          m(p.installmentAmount),
                          p.paidCount,
                          p.totalCount,
                        )
                      : l10n.paylaterPlanProgressDue(
                          m(p.installmentAmount),
                          formatDate(due),
                          p.paidCount,
                          p.totalCount,
                        ),
                  style: TextStyle(color: context.textMuted, fontSize: 12),
                ),
              ),
              if (!complete)
                TextButton(
                  onPressed: () =>
                      _onTapPayPlan(p, wallet, allWallets, hidden),
                  child: Text(l10n.paylaterPayInstallment),
                )
              else
                Text(
                  l10n.paylaterComplete,
                  style: TextStyle(
                    color: context.income,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              IconButton(
                tooltip: l10n.paylaterEditPlan,
                icon: const Icon(Icons.edit_outlined, size: 20),
                onPressed: () => _editPlanSheet(p, wallet),
              ),
              IconButton(
                tooltip: l10n.paylaterDeletePlan,
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: () => _confirmDeletePlan(p),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _completedPlanCard(
    InstallmentPlan p,
    Wallet? wallet,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    final totalPaid = m(planObligation(p));
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      onTap: () => _showPlanHistory(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  p.name,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: context.income.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      size: 13,
                      color: context.income,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      l10n.paylaterComplete,
                      style: TextStyle(
                        color: context.income,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (wallet != null) ...[
                      Text(
                        wallet.name,
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      l10n.paylaterCompletedSummary(totalPaid, p.totalCount),
                      style: TextStyle(
                        color: context.textPrimary.withValues(alpha: 0.85),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: l10n.paylaterEditPlan,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.edit_outlined,
                  size: 19,
                  color: context.textMuted,
                ),
                onPressed: () => _editPlanSheet(p, wallet),
              ),
              IconButton(
                tooltip: l10n.paylaterDeletePlan,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.delete_outline,
                  size: 19,
                  color: context.textMuted,
                ),
                onPressed: () => _confirmDeletePlan(p),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// History for one plan: its purchase expense plus every installment
  /// payment, newest first. Rows open their transaction detail on tap.
  Future<void> _showPlanHistory(InstallmentPlan p) async {
    final db = ref.read(databaseProvider);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        builder: (context, scrollController) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                p.name,
                style: TextStyle(
                  color: context.textPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: StreamBuilder<List<TransactionWithDetails>>(
                stream: db.watchPlanTransactions(p.id),
                builder: (context, snap) {
                  final txs = snap.data ?? const <TransactionWithDetails>[];
                  if (txs.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        AppLocalizations.of(
                          context,
                        )!.paylaterNoPlanTransactions,
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    );
                  }
                  return ListView.builder(
                    controller: scrollController,
                    itemCount: txs.length,
                    itemBuilder: (context, i) =>
                        TransactionTile(details: txs[i], showDate: true),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeletePlan(InstallmentPlan p) async {
    final l10n = AppLocalizations.of(context)!;
    final linked = await ref.read(databaseProvider).planTransactions(p.id);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.paylaterDeletePlanTitle),
        content: Text(
          linked.isEmpty
              ? l10n.paylaterDeletePlanSimple(p.name)
              : l10n.paylaterDeletePlanLinked(linked.length, p.name),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(databaseProvider).deleteInstallmentPlan(p.id);
      await _refreshDueReminder(p.walletId);
    }
  }

  String _installmentQuoteLine({
    required AppLocalizations l10n,
    required int total,
    required int tenor,
    required double? monthlyRatePercent,
    required bool zeroInterestPromo,
    required bool customMonthly,
    required String monthlyText,
  }) {
    if (customMonthly) {
      final monthly = parseAmountInput(monthlyText);
      if (monthly <= 0) return l10n.paylaterEnterMonthly;
      if (total > 0 && tenor >= 1 && monthly * tenor > total + (tenor ~/ 2)) {
        final totalPayable = monthly * tenor;
        return l10n.txInstallmentQuote(
          formatMoney(totalPayable - total),
          formatMoney(monthly),
          formatMoney(totalPayable),
        );
      }
      return l10n.txInstallmentNoRate(formatMoney(monthly));
    }
    if (total <= 0) return l10n.txEnterAmountBreakdown;
    if (tenor < 1) return l10n.paylaterEnterCount;
    final quote = calcTenor(
      principal: total,
      tenor: tenor,
      monthlyRatePercent: zeroInterestPromo ? null : monthlyRatePercent,
    );
    return quote.totalInterest == null
        ? l10n.txInstallmentNoRate(formatMoney(quote.monthlyAmount))
        // gen-l10n orders params alphabetically: interest, monthly, total.
        : l10n.txInstallmentQuote(
            formatMoney(quote.totalInterest!),
            formatMoney(quote.monthlyAmount),
            formatMoney(quote.totalPayable),
          );
  }

  /// Edits a plan's terms: name, total, tenor and start date. The
  /// total writes through to the linked purchase (and the wallet
  /// balance with it) via the DB's editInstallmentPlan; without a
  /// linked purchase the total is shown read-only, since there is
  /// nothing in the ledger to correct. The start date moves both the
  /// plan's schedule anchor and the purchase's date. The paid counter
  /// is never typed here — paying stays a real transfer — but when
  /// it disagrees with the plan's recorded payments, a one-tap sync
  /// to the recorded count is offered.
  Future<void> _editPlanSheet(InstallmentPlan p, Wallet? wallet) async {
    final db = ref.read(databaseProvider);
    final linked = await db.planTransactions(p.id);
    if (!mounted) return;
    final hasPurchase = linked.any((t) => t.kind == 'expense');
    final recordedPayments = linked
        .where((t) => t.kind == 'transfer')
        .length
        .clamp(0, p.totalCount);
    final nameCtrl = TextEditingController(text: p.name);
    final totalCtrl = TextEditingController(
      text: formatAmountInput(p.totalAmount),
    );
    final isPreset = const [1, 3, 6, 12].contains(p.totalCount);
    var tenor = isPreset ? p.totalCount : 3;
    var customTenor = !isPreset;
    final customCtrl = TextEditingController(
      text: isPreset ? '' : '${p.totalCount}',
    );
    final hasWalletRate =
        wallet?.interestRateMonthly != null && wallet!.interestRateMonthly! > 0;
    final ratedMonthly = calcTenor(
      principal: p.totalAmount,
      tenor: p.totalCount,
      monthlyRatePercent: wallet?.interestRateMonthly,
    ).monthlyAmount;
    final zeroMonthly = calcTenor(
      principal: p.totalAmount,
      tenor: p.totalCount,
      monthlyRatePercent: null,
    ).monthlyAmount;
    final initialZeroPromo =
        hasWalletRate &&
        p.installmentAmount == zeroMonthly &&
        zeroMonthly != ratedMonthly;
    final initialCustomMonthly =
        !initialZeroPromo && p.installmentAmount != ratedMonthly;
    var zeroInterestPromo = initialZeroPromo;
    var customMonthly = initialCustomMonthly;
    final monthlyCtrl = TextEditingController(
      text: initialCustomMonthly ? formatAmountInput(p.installmentAmount) : '',
    );
    var selectedDate = DateTime(
      p.createdAt.year,
      p.createdAt.month,
      p.createdAt.day,
    );
    var paidCountEff = p.paidCount;
    var syncedPaid = false;
    final saved = await showSnackSheet<bool>(
      context,
      (context) => _DisposableScope(
        onDispose: () {
          nameCtrl.dispose();
          totalCtrl.dispose();
          customCtrl.dispose();
          monthlyCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (context, setSheetState) => FormSheet(
          title: AppLocalizations.of(context)!.paylaterEditPlanTitle,
          actionLabel: AppLocalizations.of(context)!.commonSave,
          onAction: () async {
            final l10n = AppLocalizations.of(context)!;
            final name = nameCtrl.text.trim();
            if (name.isEmpty) {
              _snack(l10n.paylaterEnterPlanName);
              return;
            }
            final total = parseAmountInput(totalCtrl.text);
            if (total <= 0) {
              _snack(l10n.paylaterEnterTotal);
              return;
            }
            final effectiveTenor = customTenor
                ? (int.tryParse(customCtrl.text.trim()) ?? 0)
                : tenor;
            if (effectiveTenor < 1) {
              _snack(l10n.paylaterEnterCount);
              return;
            }
            if (effectiveTenor < paidCountEff) {
              _snack(l10n.paylaterCountBelowPaid(paidCountEff));
              return;
            }
            final parsedMonthly = customMonthly
                ? parseAmountInput(monthlyCtrl.text)
                : 0;
            if (customMonthly && parsedMonthly <= 0) {
              _snack(l10n.paylaterEnterMonthly);
              return;
            }
            // Money already repaid under the old terms floors a
            // LOWER total. An unchanged total passes even when it
            // already sits below that floor: rated plans collect
            // fees on top of the principal, so their totals
            // legitimately do — the old check blocked every save on
            // such a plan, even just renaming it.
            final paidFloor = paidCountEff * p.installmentAmount;
            if (total < p.totalAmount && total < paidFloor) {
              _snack(l10n.paylaterTotalBelowPaid(formatMoney(paidFloor)));
              return;
            }
            // Raising the total records a bigger purchase, so the
            // paylater freeze gate applies like it does to Add Plan —
            // plan edits used to bypass the freeze entirely.
            if (total > p.totalAmount && AppPrefs.paylaterFrozen) {
              final unfreeze = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(
                    AppLocalizations.of(context)!.paylaterFrozenTitle,
                  ),
                  content: Text(
                    AppLocalizations.of(context)!.paylaterFrozenMessage,
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: Text(AppLocalizations.of(context)!.commonCancel),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(
                        AppLocalizations.of(context)!.paylaterUnfreeze,
                      ),
                    ),
                  ],
                ),
              );
              if (unfreeze != true) return;
              await AppPrefs.setPaylaterFrozen(false);
            }
            final termsChanged =
                total != p.totalAmount || effectiveTenor != p.totalCount;
            final pricingChanged =
                termsChanged ||
                zeroInterestPromo != initialZeroPromo ||
                initialCustomMonthly;
            final nextInstallmentAmount = customMonthly
                ? parsedMonthly
                : pricingChanged
                ? calcTenor(
                    principal: total,
                    tenor: effectiveTenor,
                    monthlyRatePercent: zeroInterestPromo
                        ? null
                        : wallet?.interestRateMonthly,
                  ).monthlyAmount
                : p.installmentAmount;
            await db.editInstallmentPlan(
              planId: p.id,
              name: name,
              totalAmount: total,
              installmentAmount: nextInstallmentAmount,
              totalCount: effectiveTenor,
              createdAt: DateTime(
                selectedDate.year,
                selectedDate.month,
                selectedDate.day,
                p.createdAt.hour,
                p.createdAt.minute,
              ),
              paidCount: syncedPaid ? paidCountEff : null,
            );
            await _refreshDueReminder(p.walletId);
            if (context.mounted) Navigator.of(context).pop(true);
          },
          children: [
            TextField(
              controller: nameCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: AppLocalizations.of(context)!.walletFormName,
              ),
            ),
            const SizedBox(height: 16),
            FormSectionLabel(
              AppLocalizations.of(context)!.paylaterTotalAmountLabel,
            ),
            if (hasPurchase)
              FormAmountEntry(controller: totalCtrl)
            else ...[
              TextField(controller: totalCtrl, enabled: false),
              const SizedBox(height: 6),
              Text(
                AppLocalizations.of(context)!.paylaterNoLinkedPurchaseNote,
                style: TextStyle(color: context.textMuted, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            FormSectionLabel(
              AppLocalizations.of(context)!.paylaterStartDateLabel,
            ),
            // A plain row, not a ListTile: the sheet's glass
            // background would hide a ListTile's ink anyway (the
            // framework asserts about exactly that in debug).
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: selectedDate,
                  firstDate: DateTime(2020),
                  lastDate: DateTime.now(),
                );
                if (picked != null) {
                  setSheetState(() => selectedDate = picked);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_outlined, size: 20),
                    const SizedBox(width: 12),
                    Expanded(child: Text(formatDate(selectedDate))),
                    const Icon(Icons.chevron_right, size: 20),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            FormSectionLabel(AppLocalizations.of(context)!.txPayInInstallments),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final t in const [1, 3, 6, 12])
                  ChoiceChip(
                    label: Text('${t}x'),
                    selected: !customTenor && tenor == t,
                    selectedColor: context.accent,
                    showCheckmark: false,
                    labelStyle: TextStyle(
                      color: !customTenor && tenor == t
                          ? onAccent(context.accent)
                          : Theme.of(context).colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => setSheetState(() {
                      customTenor = false;
                      tenor = t;
                    }),
                  ),
                ChoiceChip(
                  label: Text(
                    AppLocalizations.of(context)!.paylaterCustomTenor,
                  ),
                  selected: customTenor,
                  selectedColor: context.accent,
                  showCheckmark: false,
                  labelStyle: TextStyle(
                    color: customTenor
                        ? onAccent(context.accent)
                        : Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) => setSheetState(() => customTenor = true),
                ),
              ],
            ),
            if (customTenor) ...[
              const SizedBox(height: 12),
              TextField(
                controller: customCtrl,
                keyboardType: TextInputType.number,
                maxLength: 2,
                decoration: InputDecoration(
                  labelText: AppLocalizations.of(
                    context,
                  )!.paylaterInstallmentCountLabel,
                  counterText: '',
                ),
              ),
            ],
            const SizedBox(height: 8),
            AnimatedBuilder(
              animation: Listenable.merge([totalCtrl, customCtrl, monthlyCtrl]),
              builder: (context, _) {
                final l10n = AppLocalizations.of(context)!;
                final total = parseAmountInput(totalCtrl.text);
                final effTenor = customTenor
                    ? (int.tryParse(customCtrl.text.trim()) ?? 0)
                    : tenor;
                return Text(
                  _installmentQuoteLine(
                    l10n: l10n,
                    total: total,
                    tenor: effTenor,
                    monthlyRatePercent: wallet?.interestRateMonthly,
                    zeroInterestPromo: zeroInterestPromo,
                    customMonthly: customMonthly,
                    monthlyText: monthlyCtrl.text,
                  ),
                  style: TextStyle(color: context.textMuted, fontSize: 13),
                );
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (hasWalletRate)
                  ChoiceChip(
                    label: Text(
                      AppLocalizations.of(context)!.paylaterZeroPromoChip,
                    ),
                    selected: zeroInterestPromo,
                    selectedColor: context.accent,
                    showCheckmark: false,
                    labelStyle: TextStyle(
                      color: zeroInterestPromo
                          ? onAccent(context.accent)
                          : Theme.of(context).colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => setSheetState(() {
                      zeroInterestPromo = !zeroInterestPromo;
                      if (zeroInterestPromo) customMonthly = false;
                    }),
                  ),
                ChoiceChip(
                  label: Text(
                    AppLocalizations.of(context)!.paylaterCustomMonthlyChip,
                  ),
                  selected: customMonthly,
                  selectedColor: context.accent,
                  showCheckmark: false,
                  labelStyle: TextStyle(
                    color: customMonthly
                        ? onAccent(context.accent)
                        : Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) => setSheetState(() {
                    customMonthly = !customMonthly;
                    if (customMonthly) {
                      zeroInterestPromo = false;
                      if (monthlyCtrl.text.trim().isEmpty) {
                        final curTotal = parseAmountInput(totalCtrl.text);
                        final curTenor = customTenor
                            ? (int.tryParse(customCtrl.text.trim()) ?? 0)
                            : tenor;
                        if (curTotal > 0 && curTenor >= 1) {
                          final curMonthly = calcTenor(
                            principal: curTotal,
                            tenor: curTenor,
                            monthlyRatePercent: wallet?.interestRateMonthly,
                          ).monthlyAmount;
                          monthlyCtrl.text = formatAmountInput(curMonthly);
                        }
                      }
                    }
                  }),
                ),
              ],
            ),
            if (customMonthly) ...[
              const SizedBox(height: 12),
              TextField(
                controller: monthlyCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [ThousandsSeparatorInputFormatter()],
                decoration: InputDecoration(
                  labelText: AppLocalizations.of(
                    context,
                  )!.paylaterCustomMonthlyLabel,
                  prefixText: currencyFieldPrefix,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              AppLocalizations.of(
                context,
              )!.paylaterEditPaidLine(paidCountEff, p.totalCount),
              style: TextStyle(color: context.textMuted, fontSize: 13),
            ),
            if (recordedPayments != paidCountEff) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(
                    Icons.warning_amber_outlined,
                    size: 16,
                    color: Colors.amber,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      AppLocalizations.of(context)!.paylaterPaidCountMismatch(
                        recordedPayments,
                        paidCountEff,
                      ),
                      style: TextStyle(color: context.textMuted, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setSheetState(() {
                      paidCountEff = recordedPayments;
                      syncedPaid = true;
                    }),
                    child: Text(
                      AppLocalizations.of(context)!.paylaterSyncPaidCount,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      ),
    );
    if (saved == true && mounted) {
      _snack(AppLocalizations.of(context)!.paylaterPlanUpdated);
    }
  }

  Future<void> _addPlanSheet(List<Wallet> paylater) async {
    final nameCtrl = TextEditingController();
    final totalCtrl = TextEditingController();
    var tenor = 1;
    var customTenor = false;
    final customCtrl = TextEditingController();
    var zeroInterestPromo = false;
    var customMonthly = false;
    final monthlyCtrl = TextEditingController();
    var selectedDate = DateTime.now();
    var selectedWalletId = paylater.first.id;
    int? selectedCategoryId;
    final saved = await showSnackSheet<bool>(
      context,
      (context) => _DisposableScope(
        onDispose: () {
          nameCtrl.dispose();
          totalCtrl.dispose();
          customCtrl.dispose();
          monthlyCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (context, setSheetState) {
          final selectedWallet = paylater.firstWhere(
            (w) => w.id == selectedWalletId,
          );
          final hasWalletRate =
              selectedWallet.interestRateMonthly != null &&
              selectedWallet.interestRateMonthly! > 0;
          return FormSheet(
            title: AppLocalizations.of(context)!.paylaterAddPlanTitle,
            actionLabel: AppLocalizations.of(context)!.paylaterAddPlan,
            onAction: () async {
              final l10n = AppLocalizations.of(context)!;
              final name = nameCtrl.text.trim();
              if (name.isEmpty) {
                _snack(l10n.paylaterEnterPlanName);
                return;
              }
              final total = parseAmountInput(totalCtrl.text);
              if (total <= 0) {
                _snack(l10n.paylaterEnterTotal);
                return;
              }
              final effectiveTenor = customTenor
                  ? (int.tryParse(customCtrl.text.trim()) ?? 0)
                  : tenor;
              if (effectiveTenor < 1) {
                _snack(l10n.paylaterEnterCount);
                return;
              }
              final parsedMonthly = customMonthly
                  ? parseAmountInput(monthlyCtrl.text)
                  : 0;
              if (customMonthly && parsedMonthly <= 0) {
                _snack(l10n.paylaterEnterMonthly);
                return;
              }
              if (selectedCategoryId == null) {
                _snack(l10n.paylaterPickCategory);
                return;
              }
              // A plan's purchase is a new paylater expense, so the freeze
              // gate applies here too — otherwise plans would bypass it.
              if (AppPrefs.paylaterFrozen) {
                final unfreeze = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(
                      AppLocalizations.of(context)!.paylaterFrozenTitle,
                    ),
                    content: Text(
                      AppLocalizations.of(context)!.paylaterFrozenMessage,
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: Text(AppLocalizations.of(context)!.commonCancel),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: Text(
                          AppLocalizations.of(context)!.paylaterUnfreeze,
                        ),
                      ),
                    ],
                  ),
                );
                if (unfreeze != true) return;
                await AppPrefs.setPaylaterFrozen(false);
              }
              final planWallet = paylater.firstWhere(
                (w) => w.id == selectedWalletId,
              );
              final installmentAmount = customMonthly
                  ? parsedMonthly
                  : calcTenor(
                      principal: total,
                      tenor: effectiveTenor,
                      monthlyRatePercent: zeroInterestPromo
                          ? null
                          : planWallet.interestRateMonthly,
                    ).monthlyAmount;
              await ref
                  .read(databaseProvider)
                  .addPlanWithPurchase(
                    walletId: selectedWalletId,
                    name: name,
                    totalAmount: total,
                    installmentAmount: installmentAmount,
                    totalCount: effectiveTenor,
                    categoryId: selectedCategoryId!,
                    createdAt: selectedDate,
                  );
              await _refreshDueReminder(selectedWalletId);
              if (context.mounted) Navigator.of(context).pop(true);
            },
            children: [
              TextField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: AppLocalizations.of(context)!.walletFormName,
                ),
              ),
              const SizedBox(height: 16),
              FormSectionLabel(
                AppLocalizations.of(context)!.paylaterPaylaterWalletLabel,
              ),
              FormChoiceChips<Wallet>(
                options: paylater,
                selected: selectedWallet,
                labelFor: (w) => w.name,
                onSelected: (w) => setSheetState(() {
                  selectedWalletId = w.id;
                  if (w.interestRateMonthly == null ||
                      w.interestRateMonthly! <= 0) {
                    zeroInterestPromo = false;
                  }
                }),
              ),
              const SizedBox(height: 16),
              FormSectionLabel(
                AppLocalizations.of(context)!.paylaterTotalAmountLabel,
              ),
              FormAmountEntry(controller: totalCtrl),
              const SizedBox(height: 16),
              FormSectionLabel(
                AppLocalizations.of(context)!.txPayInInstallments,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final t in const [1, 3, 6, 12])
                    ChoiceChip(
                      label: Text('${t}x'),
                      selected: !customTenor && tenor == t,
                      selectedColor: context.accent,
                      showCheckmark: false,
                      labelStyle: TextStyle(
                        color: !customTenor && tenor == t
                            ? onAccent(context.accent)
                            : Theme.of(context).colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) => setSheetState(() {
                        customTenor = false;
                        tenor = t;
                      }),
                    ),
                  ChoiceChip(
                    label: Text(
                      AppLocalizations.of(context)!.paylaterCustomTenor,
                    ),
                    selected: customTenor,
                    selectedColor: context.accent,
                    showCheckmark: false,
                    labelStyle: TextStyle(
                      color: customTenor
                          ? onAccent(context.accent)
                          : Theme.of(context).colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => setSheetState(() => customTenor = true),
                  ),
                ],
              ),
              if (customTenor) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: customCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 2,
                  decoration: InputDecoration(
                    labelText: AppLocalizations.of(
                      context,
                    )!.paylaterInstallmentCountLabel,
                    counterText: '',
                  ),
                ),
              ],
              const SizedBox(height: 8),
              AnimatedBuilder(
                animation: Listenable.merge([
                  totalCtrl,
                  customCtrl,
                  monthlyCtrl,
                ]),
                builder: (context, _) {
                  final l10n = AppLocalizations.of(context)!;
                  final total = parseAmountInput(totalCtrl.text);
                  final wallet = paylater.firstWhere(
                    (w) => w.id == selectedWalletId,
                  );
                  final effTenor = customTenor
                      ? (int.tryParse(customCtrl.text.trim()) ?? 0)
                      : tenor;
                  return Text(
                    _installmentQuoteLine(
                      l10n: l10n,
                      total: total,
                      tenor: effTenor,
                      monthlyRatePercent: wallet.interestRateMonthly,
                      zeroInterestPromo: zeroInterestPromo,
                      customMonthly: customMonthly,
                      monthlyText: monthlyCtrl.text,
                    ),
                    style: TextStyle(color: context.textMuted, fontSize: 13),
                  );
                },
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  if (hasWalletRate)
                    ChoiceChip(
                      label: Text(
                        AppLocalizations.of(context)!.paylaterZeroPromoChip,
                      ),
                      selected: zeroInterestPromo,
                      selectedColor: context.accent,
                      showCheckmark: false,
                      labelStyle: TextStyle(
                        color: zeroInterestPromo
                            ? onAccent(context.accent)
                            : Theme.of(context).colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) => setSheetState(() {
                        zeroInterestPromo = !zeroInterestPromo;
                        if (zeroInterestPromo) customMonthly = false;
                      }),
                    ),
                  ChoiceChip(
                    label: Text(
                      AppLocalizations.of(context)!.paylaterCustomMonthlyChip,
                    ),
                    selected: customMonthly,
                    selectedColor: context.accent,
                    showCheckmark: false,
                    labelStyle: TextStyle(
                      color: customMonthly
                          ? onAccent(context.accent)
                          : Theme.of(context).colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => setSheetState(() {
                      customMonthly = !customMonthly;
                      if (customMonthly) {
                        zeroInterestPromo = false;
                        if (monthlyCtrl.text.trim().isEmpty) {
                          final curTotal = parseAmountInput(totalCtrl.text);
                          final curTenor = customTenor
                              ? (int.tryParse(customCtrl.text.trim()) ?? 0)
                              : tenor;
                          if (curTotal > 0 && curTenor >= 1) {
                            final curMonthly = calcTenor(
                              principal: curTotal,
                              tenor: curTenor,
                              monthlyRatePercent:
                                  selectedWallet.interestRateMonthly,
                            ).monthlyAmount;
                            monthlyCtrl.text = formatAmountInput(curMonthly);
                          }
                        }
                      }
                    }),
                  ),
                ],
              ),
              if (customMonthly) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: monthlyCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [ThousandsSeparatorInputFormatter()],
                  decoration: InputDecoration(
                    labelText: AppLocalizations.of(
                      context,
                    )!.paylaterCustomMonthlyLabel,
                    prefixText: currencyFieldPrefix,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FormSectionLabel(
                AppLocalizations.of(context)!.paylaterStartDateLabel,
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: selectedDate,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null) {
                    setSheetState(() => selectedDate = picked);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      const Icon(Icons.calendar_today_outlined, size: 20),
                      const SizedBox(width: 12),
                      Expanded(child: Text(formatDate(selectedDate))),
                      const Icon(Icons.chevron_right, size: 20),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              CategoryPickerSection(
                kind: 'expense',
                selectedId: selectedCategoryId,
                onSelected: (c) =>
                    setSheetState(() => selectedCategoryId = c.id),
              ),
            ],
          );
        },
      ),
      ),
    );
    if (saved == true && mounted) {
      _snack(AppLocalizations.of(context)!.paylaterPlanAdded);
    }
  }

  Widget _costsCard(int monthSpending, int monthRepayments, bool hidden) {
    final l10n = AppLocalizations.of(context)!;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.paylaterCosts,
            style: TextStyle(color: context.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.paylaterSpentThisMonth,
            style: TextStyle(color: context.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 2),
          Text(
            m(monthSpending),
            style: TextStyle(
              color: context.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l10n.paylaterPaidThisMonth,
            style: TextStyle(color: context.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 2),
          Text(
            m(monthRepayments),
            style: TextStyle(
              color: context.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _freezeCard() {
    final l10n = AppLocalizations.of(context)!;
    final frozen = AppPrefs.paylaterFrozen;
    return GlassCard(
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(l10n.paylaterFreezeTitle),
        subtitle: Text(l10n.paylaterFreezeSubtitle),
        value: frozen,
        onChanged: (v) async {
          Haptics.select();
          await AppPrefs.setPaylaterFrozen(v);
          if (mounted) setState(() {});
        },
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: context.textPrimary,
        fontSize: 16,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

/// Horizontal progress/utilization bar. [ratio] is clamped to 0..1.
/// When [colorByUtilization] is true, tints amber at >=70% and red at >=90%.
class _LimitBar extends StatelessWidget {
  const _LimitBar({required this.ratio, this.colorByUtilization = false});

  final double ratio;
  final bool colorByUtilization;

  @override
  Widget build(BuildContext context) {
    final clamped = ratio.clamp(0.0, 1.0);
    final color = colorByUtilization
        ? clamped >= 0.9
              ? context.expense
              : clamped >= 0.7
              ? context.warning
              : context.accent
        : context.accent;
    return AnimatedProgressBar(
      value: clamped,
      color: color,
      backgroundColor: context.textMuted.withValues(alpha: 0.25),
      minHeight: 8,
      borderRadius: 4,
    );
  }
}

/// Runs [onDispose] only once the route is actually removed from the widget
/// tree (after its dismiss animation completes), preventing premature disposal
/// of `TextEditingController`s owned by modal bottom sheets.
class _DisposableScope extends StatefulWidget {
  const _DisposableScope({required this.onDispose, required this.child});

  final VoidCallback onDispose;
  final Widget child;

  @override
  State<_DisposableScope> createState() => _DisposableScopeState();
}

class _DisposableScopeState extends State<_DisposableScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
