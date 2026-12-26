import 'dart:math' as math;

import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_accents.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/app_locale.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/haptics.dart';
import '../../../core/utils/stats_period.dart';
import '../../../core/widgets/count_up_money.dart';
import '../../../core/widgets/entrance.dart';
import '../../../core/widgets/glass_card.dart';
import '../../../core/widgets/section_header.dart';
import '../../../data/database/app_database.dart';

/// Normalization unit for the Stats Averages card.
enum StatsAverageUnit { day, month, year }

/// Default average unit for a given [StatsPeriodKind]: always `/ mo` since
/// Averages is scoped to the active year (or all recorded data).
StatsAverageUnit defaultAverageUnitFor(StatsPeriodKind kind) =>
    StatsAverageUnit.month;

/// Computed averages and savings rate for a period.
typedef StatsAveragesData = ({
  int avgIncome,
  int avgExpense,
  int avgNet,
  double? savingsRatePct,
  int avgExpensePerTx,
  int txCount,
  int spanDays,
});

/// Pure helper computing normalized averages & savings rate for [period].
///
/// In [StatsPeriodKind.all], the span runs from the earliest recorded
/// transaction to today (or the latest transaction if in the future).
/// For `/ mo` and `/ yr`, the divisor is clamped to at least 1.0 so very
/// short spans never produce wildly inflated annualized figures.
StatsAveragesData computeStatsAverages({
  required StatsPeriod period,
  required int income,
  required int expense,
  required CashPeriodMetrics metrics,
  required StatsAverageUnit unit,
  DateTime? now,
}) {
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);

  int spanDays;
  if (period.kind == StatsPeriodKind.all) {
    final first = metrics.firstDate;
    if (first == null) {
      spanDays = 1;
    } else {
      final startDay = DateTime(first.year, first.month, first.day);
      final last = metrics.lastDate;
      final lastDay = last == null
          ? today
          : DateTime(last.year, last.month, last.day);
      final endDay = lastDay.isAfter(today) ? lastDay : today;
      spanDays = math.max(1, endDay.difference(startDay).inDays + 1);
    }
  } else {
    final elapsed = period.elapsedDays(ref);
    spanDays = math.max(1, elapsed > 0 ? elapsed : period.totalDays);
  }

  final divisor = switch (unit) {
    StatsAverageUnit.day => spanDays.toDouble(),
    StatsAverageUnit.month => math.max(1.0, spanDays / 30.4375),
    StatsAverageUnit.year => math.max(1.0, spanDays / 365.25),
  };

  final net = income - expense;
  final savingsRatePct = income > 0 ? (net / income) * 100.0 : null;
  final avgExpensePerTx = metrics.expenseCount > 0
      ? (expense / metrics.expenseCount).round()
      : 0;

  return (
    avgIncome: (income / divisor).round(),
    avgExpense: (expense / divisor).round(),
    avgNet: (net / divisor).round(),
    savingsRatePct: savingsRatePct,
    avgExpensePerTx: avgExpensePerTx,
    txCount: metrics.txCount,
    spanDays: spanDays,
  );
}

/// Option 1: Averages & Savings Rate section (header with `/ day` · `/ mo` · `/ yr`
/// toggle + date/year basis note + 2×2 metrics grid + per-transaction footer).
class StatsAveragesSection extends StatelessWidget {
  const StatsAveragesSection({
    super.key,
    required this.period,
    required this.income,
    required this.expense,
    required this.metrics,
    required this.unit,
    required this.onUnitChanged,
    required this.hidden,
  });

  final StatsPeriod period;
  final int income;
  final int expense;
  final CashPeriodMetrics metrics;
  final StatsAverageUnit unit;
  final ValueChanged<StatsAverageUnit> onUnitChanged;
  final bool hidden;

  String _unitSuffix(AppLocalizations l10n) => switch (unit) {
    StatsAverageUnit.day => l10n.statsPerDayShort,
    StatsAverageUnit.month => l10n.statsPerMonthShort,
    StatsAverageUnit.year => l10n.statsPerYearShort,
  };

  String _basisNote(AppLocalizations l10n) {
    final locale = appLocaleCode;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (period.kind == StatsPeriodKind.all) {
      final first = metrics.firstDate;
      if (first == null) return l10n.statsPeriodAllTransactions;
      final last = metrics.lastDate;
      final endDay = last != null && last.isAfter(today) ? last : today;
      final fmt = DateFormat('MMM yyyy', locale);
      final s = fmt.format(first);
      final e = fmt.format(endDay);
      return l10n.statsAveragesBasedOnAll(s == e ? s : '$s – $e');
    }
    final year = period.anchor.year;
    final startDay = DateTime(year, 1, 1);
    final dec31 = DateTime(year, 12, 31);
    final endDay = (year == today.year && today.isBefore(dec31))
        ? today
        : dec31;
    final fmt = DateFormat('d MMM', locale);
    // gen-l10n orders parameters alphabetically: (range, year).
    return l10n.statsAveragesBasedOn(
      '${fmt.format(startDay)} – ${fmt.format(endDay)}',
      '$year',
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final data = computeStatsAverages(
      period: period,
      income: income,
      expense: expense,
      metrics: metrics,
      unit: unit,
    );
    final suffix = _unitSuffix(l10n);
    final rate = data.savingsRatePct;
    final rateColor = rate == null
        ? context.textMuted
        : rate >= 0
        ? context.income
        : context.expense;
    final rateText = rate == null ? '—' : '${rate.toStringAsFixed(1)}%';
    final avgTxFormatted = hidden
        ? maskMoneyText(formatMoney(data.avgExpensePerTx))
        : formatMoney(data.avgExpensePerTx);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: l10n.statsAverages,
          action: _unitChips(context, l10n),
        ),
        Entrance(
          delay: const Duration(milliseconds: 110),
          child: GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _basisNote(l10n),
                  style: TextStyle(
                    color: context.textMuted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: _metricCell(
                          context,
                          label: '${l10n.statsAvgIncome} $suffix',
                          amount: data.avgIncome,
                          color: context.income,
                          hidden: hidden,
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 44,
                        color: context.hairline,
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 14),
                          child: _metricCell(
                            context,
                            label: '${l10n.statsAvgExpense} $suffix',
                            amount: data.avgExpense,
                            color: context.expense,
                            format: (v) => v == 0
                                ? formatMoney(0)
                                : '-${formatMoney(v)}',
                            hidden: hidden,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 16, color: context.hairline),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: _metricCell(
                          context,
                          label: '${l10n.statsAvgNet} $suffix',
                          amount: data.avgNet,
                          color: data.avgNet > 0
                              ? context.income
                              : data.avgNet < 0
                              ? context.expense
                              : null,
                          format: (v) => v > 0
                              ? '+${formatMoney(v)}'
                              : formatMoney(v),
                          hidden: hidden,
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 44,
                        color: context.hairline,
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.statsSavingsRate,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: context.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                rateText,
                                style: AppTextStyles.amount(
                                  size: 16,
                                ).copyWith(color: rateColor),
                              ),
                              if (rate != null) ...[
                                const SizedBox(height: 6),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(2),
                                  child: LinearProgressIndicator(
                                    value: (rate.clamp(0.0, 100.0)) / 100.0,
                                    minHeight: 4,
                                    backgroundColor: context.hairline,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      rateColor,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 18, color: context.hairline),
                Row(
                  children: [
                    Icon(
                      Icons.receipt_long_outlined,
                      size: 15,
                      color: context.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        data.txCount == 0
                            ? l10n.statsNoTransactions
                            : '${l10n.statsAvgPerTx(avgTxFormatted)}  ·  ${l10n.statsTransactionCount(data.txCount)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _unitChips(BuildContext context, AppLocalizations l10n) {
    final options = <(StatsAverageUnit, String)>[
      (StatsAverageUnit.day, l10n.statsPerDayShort),
      (StatsAverageUnit.month, l10n.statsPerMonthShort),
      (StatsAverageUnit.year, l10n.statsPerYearShort),
    ];
    final accent = context.accent;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (u, label) in options)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: GestureDetector(
              onTap: () {
                if (u == unit) return;
                Haptics.select();
                onUnitChanged(u);
              },
              child: AnimatedContainer(
                duration: AppMotion.fast,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: u == unit
                      ? accent.withValues(alpha: 0.16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: u == unit
                        ? accent.withValues(alpha: 0.45)
                        : context.hairline,
                  ),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: u == unit ? FontWeight.w700 : FontWeight.w500,
                    color: u == unit ? accent : context.textMuted,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _metricCell(
    BuildContext context, {
    required String label,
    required int amount,
    required bool hidden,
    Color? color,
    String Function(int) format = formatMoney,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: context.textMuted, fontSize: 12),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: CountUpMoney(
            amount: amount,
            format: format,
            hidden: hidden,
            style: AppTextStyles.amount(size: 16).copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// Option 2: Yearly Summary card comparing every recorded year side-by-side,
/// with a highlighted Yearly Average row at the bottom. Tapping a year jumps
/// StatsScreen to that year.
class StatsYearlySummarySection extends StatelessWidget {
  const StatsYearlySummarySection({
    super.key,
    required this.years,
    required this.hidden,
    required this.onSelectYear,
  });

  final List<YearlyCashTotal> years;
  final bool hidden;
  final ValueChanged<int> onSelectYear;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: l10n.statsYearlySummary),
        GlassCard(
          child: years.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: Text(
                      l10n.statsYearlyEmpty,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: context.textMuted, fontSize: 13),
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < years.length; i++) ...[
                      _yearRow(
                        context,
                        l10n,
                        years[i],
                        m,
                      ),
                      if (i < years.length - 1)
                        Divider(height: 1, color: context.hairline),
                    ],
                    const SizedBox(height: 8),
                    _averageFooter(context, l10n, m),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _yearRow(
    BuildContext context,
    AppLocalizations l10n,
    YearlyCashTotal row,
    String Function(int) m,
  ) {
    final net = row.income - row.expense;
    final netText = net > 0
        ? '+${m(net)}'
        : net < 0
        ? '-${m(net.abs())}'
        : m(0);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        Haptics.select();
        onSelectYear(row.year);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            SizedBox(
              width: 78,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${row.year}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.statsTransactionCount(row.txCount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.textMuted, fontSize: 11),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Flexible(
                        child: Text(
                          '+${m(row.income)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.income,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          '-${m(row.expense)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.expense,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    netText,
                    style: AppTextStyles.amount(size: 14).copyWith(
                      color: net > 0
                          ? context.income
                          : net < 0
                          ? context.expense
                          : null,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 16, color: context.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _averageFooter(
    BuildContext context,
    AppLocalizations l10n,
    String Function(int) m,
  ) {
    final n = years.length;
    final avgIncome = (years.fold<int>(0, (s, y) => s + y.income) / n).round();
    final avgExpense =
        (years.fold<int>(0, (s, y) => s + y.expense) / n).round();
    final avgNet = avgIncome - avgExpense;
    final netText = avgNet > 0
        ? '+${m(avgNet)}'
        : avgNet < 0
        ? '-${m(avgNet.abs())}'
        : m(0);
    final accent = context.accent;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.statsYearlyAverage,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '+${m(avgIncome)}  ·  -${m(avgExpense)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            netText,
            style: AppTextStyles.amount(size: 14).copyWith(
              color: avgNet > 0
                  ? context.income
                  : avgNet < 0
                  ? context.expense
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
