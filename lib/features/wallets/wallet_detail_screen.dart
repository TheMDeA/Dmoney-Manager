import 'package:flutter/material.dart';
import 'package:dmoney_manager/core/widgets/form_sheet.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import '../../core/services/paylater_reminder_sync.dart';
import 'package:fl_chart/fl_chart.dart';
import 'dart:math' as math;
import '../../core/widgets/app_page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/category_icons.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/interest_projection.dart';
import '../../core/utils/paylater.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/month_scrubber.dart';
import '../../core/widgets/skeleton.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import 'adjust_balance_sheet.dart';
import '../transactions/add_transaction_sheet.dart';
import '../transactions/widgets/grouped_transaction_list.dart';
import '../transactions/widgets/month_overview.dart';
import '../transactions/widgets/month_selector.dart';
import 'wallet_category_screen.dart';
import 'wallet_form_sheet.dart';
import 'wallet_brands.dart';
import 'widgets/wallet_badge.dart';

/// Detail view for one wallet: balance, adjust-balance, per-kind stats,
/// and its transactions grouped by category.
class WalletDetailScreen extends ConsumerStatefulWidget {
  const WalletDetailScreen({super.key, required this.walletId});

  final int walletId;

  @override
  ConsumerState<WalletDetailScreen> createState() => _WalletDetailScreenState();
}

class _WalletDetailScreenState extends ConsumerState<WalletDetailScreen> {
  late int _walletId;
  int? _interestCategoryId;
  bool _interestCategoryLoading = false;

  /// Resolves the Interest category id once, for growth wallets only:
  /// the actual-interest rows match by id (see [interestEarned]), and
  /// resolving also creates the category on first use for existing
  /// installs (see [AppDatabase.interestCategoryId]).
  void _ensureInterestCategoryId(AppDatabase db) {
    if (_interestCategoryId != null || _interestCategoryLoading) return;
    _interestCategoryLoading = true;
    db.interestCategoryId.then((id) {
      if (mounted) setState(() => _interestCategoryId = id);
    });
  }

  @override
  void initState() {
    super.initState();
    _walletId = widget.walletId;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: l10n.walletEditWallet,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () {
              Haptics.select();
              _editWallet(context, db);
            },
          ),
          IconButton(
            tooltip: l10n.walletDeleteWallet,
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              Haptics.select();
              _confirmDelete(context, db);
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => showSnackSheet(
          context,
          (_) => AddTransactionSheet(initialWalletId: _walletId),
        ),
        child: const Icon(Icons.add),
      ),
      body: StreamBuilder<List<Wallet>>(
        stream: db.watchWallets(),
        builder: (context, wSnap) {
          if (!wSnap.hasData) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: 180, height: 22),
                  SizedBox(height: 12),
                  SkeletonBox(height: 90, radius: 20),
                  SizedBox(height: 12),
                  SkeletonBox(width: 120, height: 16),
                ],
              ),
            );
          }
          final wallets = wSnap.data ?? const <Wallet>[];
          Wallet? wallet;
          for (final w in wallets) {
            if (w.id == _walletId) wallet = w;
          }
          if (wallet == null) {
            return Center(
              child: Text(
                l10n.walletWalletNotFound,
                style: TextStyle(color: context.textMuted),
              ),
            );
          }
          final w = wallet;
          return StreamBuilder<List<TransactionWithDetails>>(
            stream: db.watchTransactionsForWallet(w.id),
            builder: (context, txSnap) {
              final txs = txSnap.data ?? const <TransactionWithDetails>[];
              return _content(context, db, w, wallets, txs);
            },
          );
        },
      ),
    );
  }

  Widget _content(
    BuildContext context,
    AppDatabase db,
    Wallet wallet,
    List<Wallet> allWallets,
    List<TransactionWithDetails> txs,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final income = txs.where((d) => d.transaction.kind == 'income').toList();
    final expense = txs.where((d) => d.transaction.kind == 'expense').toList();
    final transfer = txs
        .where((d) => d.transaction.kind == 'transfer')
        .toList();

    // Privacy mode: balances and totals mask, transaction amounts stay.
    final hidden = ref.watch(balanceHiddenProvider);
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    String mb(Wallet w) {
      final s = w.kind == 'paylater'
          ? paylaterBalanceLabel(w)
          : formatMoney(w.balance);
      return hidden ? maskMoneyText(s) : s;
    }

    // Actual interest, once the category id is known. Null while it
    // loads, so the rows below stay hidden rather than flashing a
    // wrong Rp 0; the section then appears on the rate alone.
    if (isGrowthWallet(wallet)) _ensureInterestCategoryId(db);
    final interestId = _interestCategoryId;
    final actuals = interestId == null
        ? null
        : (
            year: interestEarned(txs, interestId, year: DateTime.now().year),
            total: interestEarned(txs, interestId),
          );

    // Group expense/income by category like the reference.
    final groups = <int, List<TransactionWithDetails>>{};
    for (final d in txs) {
      if (d.transaction.kind == 'transfer') continue;
      groups.putIfAbsent(d.transaction.categoryId, () => []).add(d);
    }
    final grouped = groups.entries.toList()
      ..sort((a, b) => _groupTotal(b.value).compareTo(_groupTotal(a.value)));

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
      child: Column(
        children: [
          Hero(
            tag: 'wallet-${wallet.id}',
            child: WalletBadge(
              brand: walletBrandForWallet(
                logoTemplate: wallet.logoTemplate,
                kind: wallet.kind,
              ),
              height: 64,
            ),
          ),
          const SizedBox(height: 12),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              Haptics.select();
              _switchWallet(context, allWallets);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    wallet.name,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: context.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.keyboard_arrow_down, color: context.textMuted),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          // Paylater wallets show what is owed (or overpaid), never the
          // raw signed balance as if it were money owned. Every other
          // kind keeps the raw balance, red when negative.
          Text(
            mb(wallet),
            style: AppTextStyles.displayBalance.copyWith(
              fontSize: 28,
              color: wallet.kind == 'paylater'
                  ? (wallet.balance < 0
                        ? context.expense
                        : wallet.balance > 0
                        ? context.income
                        : context.textPrimary)
                  : (wallet.balance < 0
                        ? context.expense
                        : context.textPrimary),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () {
                Haptics.select();
                AdjustBalanceSheet.show(context, wallet);
              },
              style: FilledButton.styleFrom(
                backgroundColor: context.accent,
                foregroundColor: onAccent(context.accent),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              child: Text(
                l10n.walletAdjustBalance,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          _statRow(
            l10n.walletInitialAmount,
            m(wallet.initialAmount),
            null,
            null,
          ),
          _statRow(
            l10n.walletIncome,
            l10n.walletTransactionCount(income.length),
            context.accent,
            () => _openTransactions(context, wallet, 'income'),
          ),
          _statRow(
            l10n.walletExpense,
            l10n.walletTransactionCount(expense.length),
            context.expense,
            () => _openTransactions(context, wallet, 'expense'),
          ),
          _statRow(
            l10n.walletTransfer,
            l10n.walletTransactionCount(transfer.length),
            null,
            () => _openTransactions(context, wallet, 'transfer'),
          ),
          if (showGrowthProjection(wallet) || (actuals?.total ?? 0) > 0)
            _growthSection(context, wallet, actuals, hidden),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.walletTransactionList,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: context.textPrimary,
                ),
              ),
              TextButton(
                onPressed: () {
                  Haptics.select();
                  _openTransactions(context, wallet, null);
                },
                child: Text(l10n.walletViewAll),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (grouped.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                l10n.walletNoTransactionsYet,
                style: TextStyle(color: context.textMuted, fontSize: 15),
              ),
            )
          else
            for (final e in grouped.take(8))
              _groupRow(context, e.value, hidden),
        ],
      ),
    );
  }

  int _groupTotal(List<TransactionWithDetails> ds) =>
      ds.fold<int>(0, (s, d) => s + d.transaction.amount);

  Widget _statRow(
    String label,
    String value,
    Color? valueColor,
    VoidCallback? onTap,
  ) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: context.textMuted, fontSize: 15)),
          Text(
            value,
            style: TextStyle(
              color: valueColor ?? context.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: row,
    );
  }

  /// Growth projection for savings wallets with an annual rate set,
  /// plus actual interest earned from Interest-category income.
  /// Projected rows and the chart need a rate and are skipped without
  /// one; the section itself also appears for a rateless wallet that
  /// has actual interest. Every projected figure is labeled projected:
  /// the model assumes the balance and the rate stay unchanged for the
  /// whole year, which is an estimate, not a promise. Actual rows are
  /// labeled actual and only total interest that was recorded.
  Widget _growthSection(
    BuildContext context,
    Wallet wallet,
    ({int year, int total})? actuals,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final rate = wallet.interestRateAnnual;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    final curve = rate == null
        ? <int>[]
        : projectionCurve(balance: wallet.balance, annualRatePct: rate);
    final spots = [
      for (var i = 0; i < curve.length; i++)
        FlSpot(i.toDouble(), curve[i].toDouble()),
    ];
    final dataMin = curve.isEmpty ? 0.0 : curve.reduce(math.min).toDouble();
    final dataMax = curve.isEmpty ? 0.0 : curve.reduce(math.max).toDouble();
    var pad = (dataMax - dataMin) * 0.12;
    if (pad <= 0) {
      pad = dataMax.abs() * 0.1;
      if (pad <= 0) pad = 1;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        Text(
          l10n.walletGrowthProjection,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        if (rate != null)
          _statRow(l10n.walletAnnualRate, formatAnnualRate(rate), null, null),
        if (rate != null)
          _statRow(l10n.walletGrowthIn6Months, m(curve[6]), null, null),
        if (rate != null)
          _statRow(l10n.walletGrowthIn12Months, m(curve[12]), null, null),
        if (rate != null)
          _statRow(
            l10n.walletGrowthInterestYear,
            m(
              projectedYearInterest(
                balance: wallet.balance,
                annualRatePct: rate,
              ),
            ),
            context.income,
            null,
          ),
        if (actuals != null)
          _statRow(
            l10n.walletInterestYearActual,
            m(actuals.year),
            context.income,
            null,
          ),
        if (actuals != null)
          _statRow(
            l10n.walletInterestTotalActual,
            m(actuals.total),
            context.income,
            null,
          ),
        if (rate != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 16, 16, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: context.hairline, width: 0.5),
            ),
            child: SizedBox(
              height: 150,
              child: LineChart(
                LineChartData(
                  minY: dataMin - pad,
                  maxY: dataMax + pad,
                  lineTouchData: LineTouchData(
                    enabled: true,
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => context.raised,
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipItems: (items) => items.map((s) {
                        final month = s.x.toInt();
                        final label = month == 0
                            ? l10n.walletGrowthNow
                            : l10n.walletGrowthMonth(month);
                        return LineTooltipItem(
                          '$label\n${m(s.y.toInt())}',
                          TextStyle(
                            color: context.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  gridData: const FlGridData(show: false),
                  titlesData: FlTitlesData(
                    leftTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 6,
                        getTitlesWidget: (v, _) => Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            v == 0
                                ? l10n.walletGrowthNow
                                : l10n.walletGrowthMonthsShort(v.toInt()),
                            style: TextStyle(
                              fontSize: 10,
                              color: context.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: true,
                      color: context.income,
                      barWidth: 3,
                      dotData: const FlDotData(show: false),
                      belowBarData: BarAreaData(
                        show: true,
                        color: context.income.withValues(alpha: 0.12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
        if (rate != null) ...[
          const SizedBox(height: 8),
          Text(
            l10n.walletGrowthDisclaimer,
            style: TextStyle(color: context.textMuted, fontSize: 13),
          ),
        ],
      ],
    );
  }

  Widget _groupRow(
    BuildContext context,
    List<TransactionWithDetails> ds,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final d = ds.first;
    final catColor = colorFromHex(d.category.colorHex);
    final total = _groupTotal(ds);
    final isIncome = d.transaction.kind == 'income';
    return InkWell(
      onTap: () {
        Haptics.select();
        Navigator.push(
          context,
          AppPageRoute(
            builder: (_) => WalletCategoryScreen(
              walletId: d.transaction.walletId,
              categoryId: d.transaction.categoryId,
              categoryName: d.category.name,
              iconKey: d.category.iconKey,
              colorHex: d.category.colorHex,
            ),
          ),
        );
      },
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Hero(
              tag:
                  'walletcat-${d.transaction.walletId}-${d.transaction.categoryId}',
              child: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: catColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(23),
                ),
                child: Icon(
                  iconForKey(d.category.iconKey),
                  color: catColor,
                  size: 22,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    d.category.name,
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    l10n.walletTransactionCount(ds.length),
                    style: TextStyle(color: context.textMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
            Text(
              hidden
                  ? maskMoneyText(formatSignedMoney(total, isIncome: isIncome))
                  : formatSignedMoney(total, isIncome: isIncome),
              style: AppTextStyles.amount(size: 15).copyWith(
                color: isIncome ? context.income : context.expense,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openTransactions(
    BuildContext context,
    Wallet? wallet,
    String? kind, {
    int? categoryId,
    int? walletId,
  }) {
    Navigator.push(
      context,
      AppPageRoute(
        builder: (_) => WalletTransactionsScreen(
          walletId: walletId ?? wallet?.id ?? _walletId,
          walletName: wallet?.name ?? '',
          initialKind: kind,
          categoryId: categoryId,
        ),
      ),
    );
  }

  Future<void> _switchWallet(BuildContext context, List<Wallet> wallets) async {
    final l10n = AppLocalizations.of(context)!;
    if (wallets.length < 2) return;
    // Captured at open: the sheet is modal, so the Home eye can't be
    // reached while it is up — no live update needed.
    final hidden = ref.read(balanceHiddenProvider);
    String mb(Wallet w) {
      final s = w.kind == 'paylater'
          ? paylaterBalanceLabel(w)
          : formatMoney(w.balance);
      return hidden ? maskMoneyText(s) : s;
    }

    final picked = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                l10n.walletSwitchWallet,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
            ),
            for (final w in wallets)
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colorFromHex(w.colorHex).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    iconForKey(_walletIconKey(w.kind)),
                    color: colorFromHex(w.colorHex),
                    size: 20,
                  ),
                ),
                title: Text(w.name),
                trailing: Text(mb(w), style: AppTextStyles.amount(size: 14)),
                selected: w.id == _walletId,
                onTap: () {
                  Haptics.select();
                  Navigator.pop(context, w.id);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null && picked != _walletId) {
      setState(() => _walletId = picked);
    }
  }

  Future<void> _editWallet(BuildContext context, AppDatabase db) async {
    final wallet = await db.getWalletById(_walletId);
    if (wallet == null || !context.mounted) return;
    await showWalletFormSheet(context, ref, existing: wallet);
  }

  Future<void> _confirmDelete(BuildContext context, AppDatabase db) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.walletDeleteTitle),
        content: Text(l10n.walletDeleteMessage),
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
    if (confirmed != true || !context.mounted) return;
    final ok = await db.deleteWallet(_walletId);
    // A deleted paylater wallet must not leave a ghost reminder.
    if (ok) await syncPaylaterReminder(db, _walletId);
    if (!context.mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.walletDeleteHasTransactions)));
    }
  }

  String _walletIconKey(String kind) => switch (kind) {
    'bank' => 'account_balance',
    'ewallet' => 'smartphone',
    'credit' => 'credit_card',
    'paylater' => 'credit_card',
    _ => 'wallet',
  };
}

/// Full transaction list for a wallet, with kind filter chips.
class WalletTransactionsScreen extends ConsumerStatefulWidget {
  const WalletTransactionsScreen({
    super.key,
    required this.walletId,
    required this.walletName,
    this.initialKind,
    this.categoryId,
  });

  final int walletId;
  final String walletName;
  final String? initialKind;
  final int? categoryId;

  @override
  ConsumerState<WalletTransactionsScreen> createState() =>
      _WalletTransactionsScreenState();
}

class _WalletTransactionsScreenState
    extends ConsumerState<WalletTransactionsScreen> {
  String? _kind;
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  @override
  void initState() {
    super.initState();
    _kind = widget.initialKind;
  }

  void _shift(int delta) => setState(() {
    _month = DateTime(_month.year, _month.month + delta);
  });

  Future<void> _pickMonth() async {
    final picked = await showMonthYearPicker(context, _month);
    if (picked != null) setState(() => _month = picked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final start = DateTime(_month.year, _month.month);
    final end = DateTime(
      _month.year,
      _month.month + 1,
    ).subtract(const Duration(seconds: 1));
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.walletName.isEmpty
              ? l10n.walletTransactions
              : l10n.walletTransactionsFor(widget.walletName),
        ),
      ),
      body: StreamBuilder<List<TransactionWithDetails>>(
        stream: db.watchTransactionsForWalletInRange(
          widget.walletId,
          start,
          end,
        ),
        builder: (context, snap) {
          final items = snap.data ?? const <TransactionWithDetails>[];
          var income = 0;
          var expense = 0;
          for (final d in items) {
            final t = d.transaction;
            if (t.kind == 'income') {
              income += t.amount;
            } else if (t.kind == 'expense') {
              expense += t.amount;
            } else if (t.kind == 'transfer') {
              // Transfers count from this wallet's point of view: money
              // in is income-side, money out is expense-side. (The
              // global history deliberately keeps transfers neutral —
              // moving money between your own wallets is neither earned
              // nor spent.)
              if (t.toWalletId == widget.walletId) {
                income += t.amount;
              } else if (t.walletId == widget.walletId) {
                expense += t.amount;
              }
            }
          }
          var list = items;
          if (_kind != null) {
            list = list.where((d) => d.transaction.kind == _kind).toList();
          }
          if (widget.categoryId != null) {
            list = list
                .where((d) => d.transaction.categoryId == widget.categoryId)
                .toList();
          }
          return Column(
            children: [
              MonthSelector(month: _month, onShift: _shift, onPick: _pickMonth),
              MonthOverview(income: income, expense: expense),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    _chip(l10n.commonAll, null),
                    _chip(l10n.walletIncome, 'income'),
                    _chip(l10n.walletExpense, 'expense'),
                    _chip(l10n.walletTransfer, 'transfer'),
                  ],
                ),
              ),
              Expanded(
                child: !snap.hasData
                    ? const SkeletonTransactionList()
                    : list.isEmpty
                    ? EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: l10n.walletNoTransactions,
                        message: l10n.walletNoTransactionsMonth,
                      )
                    : MonthScrubber(
                        month: _month,
                        onShift: _shift,
                        child: GroupedTransactionList(
                          items: list,
                          perspectiveWalletId: widget.walletId,
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _chip(String label, String? kind) {
    final selected = _kind == kind;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _kind = kind),
      ),
    );
  }
}
