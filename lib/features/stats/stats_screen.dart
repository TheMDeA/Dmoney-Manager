import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/ambient_glow.dart';
import '../../core/widgets/screen_header.dart';
import '../../core/widgets/scroll_edge_fade.dart';
import '../../../core/theme/app_motion.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/category_icons.dart';
import '../../core/utils/app_locale.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/paylater.dart';
import '../../core/utils/stats_period.dart';
import '../../core/widgets/count_up_money.dart';
import '../../core/widgets/entrance.dart';
import '../../core/widgets/app_page_route.dart';
import '../../core/widgets/glass_card.dart';
import '../../core/widgets/section_header.dart';
import '../../core/widgets/skeleton.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import '../accounts/active_account_banner.dart';
import '../transactions/transactions_screen.dart';
import '../transactions/widgets/month_selector.dart';
import 'structure_screen.dart';
import 'widgets/stats_period_picker.dart';
import 'widgets/stats_summary_cards.dart';

/// Reports: expense donut, 6-month income/expense bars, net-savings trend.
/// All charts are live (driven by the transaction stream), tappable, and
/// animate on every data change.
class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen>
    with SingleTickerProviderStateMixin {
  static const _animDuration = AppMotion.slow;
  static const _animCurve = Curves.easeOutCubic;

  final _scrollController = ScrollController();
  StatsPeriod _period = StatsPeriod.monthly(DateTime.now());
  StatsAverageUnit _averageUnit = defaultAverageUnitFor(
    StatsPeriodKind.monthly,
  );
  int _touchedDonutIndex = -1;
  int _netWorthRange = 6;
  int? _trendSelected;
  int? _worthSelected;
  int _monthSlideDir = 1;
  late final AnimationController _monthShiftCtrl = AnimationController(
    vsync: this,
    duration: AppMotion.normal,
    value: 1.0,
  );

  bool _scrolled = false;

  void _onScroll() {
    final next = _scrollController.hasClients && _scrollController.offset > 4;
    if (next != _scrolled) setState(() => _scrolled = next);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _monthShiftCtrl.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // Query streams, (re)created only when the period or account changes —
  // NOT on every build. Creating them inline in build() meant every
  // setState (donut tap, chip selection) resubscribed all nine queries,
  // re-running them and replaying every chart animation. With stable
  // stream objects, a StreamBuilder rebuilds only when its data changes.
  ({AppDatabase db, StatsPeriod period, int? accountId})? _streamsKey;
  late Stream<List<CategoryTotal>> _donutStream;
  late Stream<List<CategoryTotal>> _prevStream;
  late Stream<List<Category>> _categoriesStream;
  // Cash vs accrual: displayed flow totals (donut, insights, bars,
  // trend, overview income/expense) AND the top Balance card (opening /
  // ending balance) are cash-basis over non-paylater wallets — a paylater
  // purchase is unpaid borrowing so it only counts when an installment is
  // paid, keeping Ending balance equal to Home's Total balance and making
  // Opening + Overview Total == Ending. Only Net worth stays accrual
  // across all wallets (including Paylater liabilities), so the 12-month
  // monthly stream is split in two: _monthlyStream (accrual) feeds net
  // worth, _cashMonthlyStream feeds the bars and the net-savings trend.
  // Broadcast: _monthlyStream is also listened to by the net-worth card,
  // _walletsStream by the overview and the net-worth card.
  ({AppDatabase db, int? accountId})? _accountStreamsKey;
  late Stream<List<MonthlyTotal>> _monthlyStream;
  late Stream<List<MonthlyTotal>> _cashMonthlyStream;
  late Stream<List<Wallet>> _walletsStream;
  late Stream<List<KindTotal>> _cashKindStream;
  late Stream<List<KindTotal>> _afterStream;
  ({AppDatabase db, StatsPeriod period, int? accountId})? _avgStreamsKey;
  late Stream<List<KindTotal>> _avgKindStream;
  late Stream<CashPeriodMetrics> _avgMetricsStream;
  late Stream<List<YearlyCashTotal>> _yearlyStream;

  /// The Averages card is unaffected by day/week/month/quarter/custom
  /// granularity — it always summarizes the full calendar year of the
  /// viewed date (e.g. Jun 2026 → 2026, Jul 2025 → 2025), or all data
  /// when viewing "All transactions".
  StatsPeriod get _averagesPeriod => _period.kind == StatsPeriodKind.all
      ? StatsPeriod.all()
      : StatsPeriod.yearly(DateTime(_period.anchor.year));

  void _bindStreams(AppDatabase db, int? accountId) {
    final now = DateTime.now();

    // 1. Account-scoped streams: independent of the selected date filter,
    // so tapping < / > to browse periods never tears down or re-scans
    // categories, wallets, 12-month rollups, or the full-table yearly summary.
    final accountKey = (db: db, accountId: accountId);
    if (_accountStreamsKey != accountKey) {
      _accountStreamsKey = accountKey;
      final yearStart = DateTime(now.year, now.month - 11);
      final yearEnd = DateTime(
        now.year,
        now.month + 1,
      ).subtract(const Duration(seconds: 1));
      _categoriesStream = db.watchCategories();
      _walletsStream = db.watchWallets(accountId: accountId).asBroadcastStream();
      _monthlyStream = db
          .watchMonthlyKindTotals(yearStart, yearEnd, accountId: accountId)
          .asBroadcastStream();
      _cashMonthlyStream = db.watchCashMonthlyKindTotals(
        yearStart,
        yearEnd,
        accountId: accountId,
      );
      _yearlyStream = db.watchCashYearlyTotals(accountId: accountId);
    }

    // 2. Year/All-scoped streams for the Averages card.
    final avgPeriod = _averagesPeriod;
    final avgKey = (db: db, period: avgPeriod, accountId: accountId);
    if (_avgStreamsKey != avgKey) {
      _avgStreamsKey = avgKey;
      _avgKindStream = db
          .watchCashKindTotals(
            avgPeriod.from,
            avgPeriod.to,
            accountId: accountId,
          )
          .asBroadcastStream();
      _avgMetricsStream = db.watchCashPeriodMetrics(
        avgPeriod.from,
        avgPeriod.to,
        accountId: accountId,
      );
    }

    // 3. Period-scoped streams: re-bound only when the viewed period changes.
    final key = (db: db, period: _period, accountId: accountId);
    if (_streamsKey == key) return;
    _streamsKey = key;
    final periodStart = _period.from;
    final periodEnd = _period.to;
    final prev = _period.previous;
    _donutStream = db.watchCashCategoryExpenseTotals(
      periodStart,
      periodEnd,
      accountId: accountId,
    );
    _prevStream = prev == null
        ? Stream<List<CategoryTotal>>.value(const <CategoryTotal>[])
        : db.watchCashCategoryExpenseTotals(
            prev.from,
            prev.to,
            accountId: accountId,
          );
    _cashKindStream = _period == avgPeriod
        ? _avgKindStream
        : db.watchCashKindTotals(
            periodStart,
            periodEnd,
            accountId: accountId,
          );
    _afterStream = _period.kind == StatsPeriodKind.all || !periodEnd.isBefore(now)
        ? Stream<List<KindTotal>>.value(const <KindTotal>[])
        : db.watchCashKindTotals(
            periodEnd.add(const Duration(seconds: 1)),
            now,
            accountId: accountId,
          );
  }

  void _triggerMonthSlide(int dir) {
    _monthSlideDir = dir == 0 ? 1 : dir;
    if (MediaQuery.disableAnimationsOf(context)) {
      _monthShiftCtrl.value = 1.0;
    } else {
      _monthShiftCtrl.forward(from: 0);
    }
  }

  void _applyPeriod(StatsPeriod next, {int? slideDir}) {
    if (next == _period) return;
    final dir =
        slideDir ??
        (next.kind == _period.kind
            ? (next.from.isAfter(_period.from) ? 1 : -1)
            : 1);
    setState(() {
      _period = next;
      _touchedDonutIndex = -1;
    });
    _triggerMonthSlide(dir);
  }

  void _shiftPeriod(int delta) {
    if (!_period.canShift) return;
    _applyPeriod(_period.shift(delta), slideDir: delta.sign);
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

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    final accountId = ref.watch(selectedAccountProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    final l10n = AppLocalizations.of(context)!;
    _bindStreams(db, accountId);

    ref.listen<({int tab, int seq})>(tabReselectProvider, (_, next) {
      if (next.tab == 3 && _scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: AppMotion.normal,
          curve: AppMotion.enter,
        );
      }
    });

    final isCurrent = _period.isCurrent();

    return Scaffold(
      body: AmbientGlow(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PinnedHeaderSurface(
              elevated: _scrolled,
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ScreenHeader(
                    title: l10n.statsTitle,
                    tabIndex: 3,
                    action: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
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
                        StatsPeriodFilterButton(
                          kind: _period.kind,
                          onTap: _openPeriodSheet,
                        ),
                      ],
                    ),
                  ),
                  // Pinned above the scroll view so the date range can be
                  // changed from anywhere on the screen, not just at the top.
                  StatsPeriodSelector(
                    period: _period,
                    onShift: _shiftPeriod,
                    onPick: _pickPeriodDate,
                  ),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: ActiveAccountBanner(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ScrollEdgeFade(
                active: _scrolled,
                child: StreamBuilder<List<CategoryTotal>>(
                stream: _donutStream,
                builder: (context, donutSnap) {
                  if (!donutSnap.hasData) {
                    return const SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(16, 4, 16, 96),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(width: 160, height: 20),
                          SizedBox(height: 12),
                          SkeletonBox(height: 110, radius: 20),
                          SizedBox(height: 16),
                          SkeletonBox(width: 120, height: 18),
                          SizedBox(height: 12),
                          SkeletonBox(height: 220, radius: 20),
                        ],
                      ),
                    );
                  }
                  final donutTotals = donutSnap.data ?? const <CategoryTotal>[];
                  return StreamBuilder<List<MonthlyTotal>>(
                    stream: _cashMonthlyStream,
                    builder: (context, monthlySnap) {
                      final monthlyTotals =
                          monthlySnap.data ?? const <MonthlyTotal>[];
                      return StreamBuilder<List<Category>>(
                        stream: _categoriesStream,
                        builder: (context, catSnap) {
                          final cats = {
                            for (final c
                                in (catSnap.data ?? const <Category>[]))
                              c.id: c,
                          };
                          return StreamBuilder<List<CategoryTotal>>(
                            stream: _prevStream,
                            builder: (context, prevSnap) {
                              final prevTotals =
                                  prevSnap.data ?? const <CategoryTotal>[];
                              return SingleChildScrollView(
                                controller: _scrollController,
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  4,
                                  16,
                                  96,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AnimatedBuilder(
                                      animation: _monthShiftCtrl,
                                      builder: (context, child) {
                                        final t = AppMotion.enter.transform(
                                          _monthShiftCtrl.value,
                                        );
                                        return Opacity(
                                          opacity: _monthShiftCtrl.value >= 1.0
                                              ? 1.0
                                              : (0.35 + 0.65 * t)
                                                    .clamp(0.0, 1.0),
                                          child: FractionalTranslation(
                                            translation:
                                                _monthShiftCtrl.value >= 1.0
                                                ? Offset.zero
                                                : Offset(
                                                    0.05 *
                                                        _monthSlideDir *
                                                        (1.0 - t),
                                                    0,
                                                  ),
                                            child: child,
                                          ),
                                        );
                                      },
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          _overviewSection(
                                            context,
                                            hidden,
                                            l10n,
                                          ),
                                          SectionHeader(
                                            title: l10n.statsSpendingByCategory,
                                            action: TextButton(
                                              onPressed: () {
                                                Haptics.select();
                                                StructureScreen.open(
                                                  context,
                                                  period: _period,
                                                );
                                              },
                                              child: Text(l10n.statsShowMore),
                                            ),
                                          ),
                                          _donut(
                                            context,
                                            donutTotals,
                                            cats,
                                            hidden,
                                            l10n,
                                          ),
                                          SectionHeader(
                                            title: l10n.statsInsights,
                                          ),
                                          _insightsCard(
                                            context,
                                            donutTotals,
                                            prevTotals,
                                            cats,
                                            hidden,
                                            l10n,
                                          ),
                                        ],
                                      ),
                                    ),
                                    SectionHeader(title: l10n.statsLast6Months),
                                    _bars(context, monthlyTotals, hidden, l10n),
                                    SectionHeader(
                                      title: l10n.statsNetSavingsTrend,
                                      action: _trendReadout(
                                        monthlyTotals,
                                        hidden,
                                      ),
                                    ),
                                    _trendLine(context, monthlyTotals, hidden),
                                    SectionHeader(
                                      title: l10n.statsNetWorth,
                                      action: _netWorthRangeChips(),
                                    ),
                                    _netWorthCard(context, hidden, l10n),
                                    StreamBuilder<List<YearlyCashTotal>>(
                                      stream: _yearlyStream,
                                      builder: (context, ySnap) {
                                        return StatsYearlySummarySection(
                                          years:
                                              ySnap.data ??
                                              const <YearlyCashTotal>[],
                                          hidden: hidden,
                                          onSelectYear: (year) {
                                            _applyPeriod(
                                              StatsPeriod.yearly(
                                                DateTime(year),
                                              ),
                                            );
                                            if (_scrollController.hasClients) {
                                              _scrollController.animateTo(
                                                0,
                                                duration: AppMotion.normal,
                                                curve: AppMotion.enter,
                                              );
                                            }
                                          },
                                        );
                                      },
                                    ),
                                    const SizedBox(height: 8),
                                  ],
                                ),
                              );
                            },
                          );
                        },
                      );
                    },
                  );
                },
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Overview: opening/ending balance plus the month's income/expense/total,
  /// with a "Show more" link to the transaction history for the month.
  /// Opening/ending are reconstructed from [combinedBalance] (non-paylater
  /// wallets, matching Home's Total balance and Wallets' Combined balance)
  /// minus cash-basis net movements after the selected month, so
  /// `Opening + Overview Total == Ending` always holds.
  Widget _overviewSection(
    BuildContext context,
    bool hidden,
    AppLocalizations l10n,
  ) {
    return StreamBuilder<List<Wallet>>(
      stream: _walletsStream,
      builder: (context, wSnap) {
        final current = combinedBalance(wSnap.data ?? const <Wallet>[]);
        return StreamBuilder<List<KindTotal>>(
          stream: _cashKindStream,
          builder: (context, cashSnap) {
            final kinds = {
              for (final k in (cashSnap.data ?? const <KindTotal>[]))
                k.kind: k.total,
            };
            final income = kinds['income'] ?? 0;
            final expense = kinds['expense'] ?? 0;
            final monthNet = income - expense;
            return StreamBuilder<List<KindTotal>>(
              stream: _afterStream,
              builder: (context, aSnap) {
                final afterNet = _netOf(aSnap.data);
                final opening = current - monthNet - afterNet;
                final ending = current - afterNet;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(title: l10n.statsBalance),
                    Entrance(
                      child: GlassCard(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: _balanceCell(
                                  context,
                                  l10n.statsOpeningBalance,
                                  opening,
                                  hidden,
                                ),
                              ),
                              Container(
                                width: 1,
                                height: 44,
                                color: context.hairline,
                              ),
                              Expanded(
                                child: _balanceCell(
                                  context,
                                  l10n.statsEndingBalance,
                                  ending,
                                  hidden,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SectionHeader(title: l10n.statsOverview),
                    Entrance(
                      delay: const Duration(milliseconds: 80),
                      child: GlassCard(
                        child: Column(
                          children: [
                            _overviewRow(
                              context,
                              l10n.statsIncome,
                              income,
                              context.income,
                              hidden: hidden,
                            ),
                            _overviewRow(
                              context,
                              l10n.statsExpense,
                              expense,
                              context.expense,
                              format: (v) => '-${formatMoney(v)}',
                              hidden: hidden,
                            ),
                            _overviewRow(
                              context,
                              l10n.statsTotal,
                              income - expense,
                              (income - expense) == 0
                                  ? null
                                  : (income - expense) > 0
                                  ? context.income
                                  : context.expense,
                              format: (v) => v > 0
                                  ? '+${formatMoney(v)}'
                                  : v < 0
                                  ? '-${formatMoney(-v)}'
                                  : formatMoney(0),
                              hidden: hidden,
                            ),
                            Divider(height: 1, color: context.hairline),
                            InkWell(
                              onTap: () {
                                Haptics.select();
                                Navigator.of(context).push(
                                  AppPageRoute(
                                    builder: (_) => TransactionsScreen(
                                      initialPeriod: _period,
                                    ),
                                  ),
                                );
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      l10n.statsShowMore,
                                      style: TextStyle(
                                        color: context.textMuted,
                                      ),
                                    ),
                                    const Spacer(),
                                    Icon(
                                      Icons.chevron_right,
                                      color: context.textMuted,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    StreamBuilder<List<KindTotal>>(
                      stream: _avgKindStream,
                      builder: (context, akSnap) {
                        final avgKinds = {
                          for (final k in (akSnap.data ?? const <KindTotal>[]))
                            k.kind: k.total,
                        };
                        final avgIncome = avgKinds['income'] ?? 0;
                        final avgExpense = avgKinds['expense'] ?? 0;
                        return StreamBuilder<CashPeriodMetrics>(
                          stream: _avgMetricsStream,
                          builder: (context, mSnap) {
                            final metrics =
                                mSnap.data ??
                                (
                                  txCount: 0,
                                  expenseCount: 0,
                                  firstDate: null,
                                  lastDate: null,
                                );
                            return StatsAveragesSection(
                              period: _averagesPeriod,
                              income: avgIncome,
                              expense: avgExpense,
                              metrics: metrics,
                              unit: _averageUnit,
                              onUnitChanged: (u) =>
                                  setState(() => _averageUnit = u),
                              hidden: hidden,
                            );
                          },
                        );
                      },
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  int _netOf(List<KindTotal>? rows) {
    var income = 0;
    var expense = 0;
    for (final r in rows ?? const <KindTotal>[]) {
      if (r.kind == 'income') income = r.total;
      if (r.kind == 'expense') expense = r.total;
    }
    return income - expense;
  }

  Widget _balanceCell(
    BuildContext context,
    String label,
    int amount,
    bool hidden,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: context.textMuted, fontSize: 12)),
        const SizedBox(height: 4),
        CountUpMoney(
          amount: amount,
          hidden: hidden,
          style: AppTextStyles.amount(size: 17),
        ),
      ],
    );
  }

  Widget _overviewRow(
    BuildContext context,
    String label,
    int amount,
    Color? valueColor, {
    String Function(int) format = formatMoney,
    bool hidden = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 15)),
          const Spacer(),
          CountUpMoney(
            amount: amount,
            format: format,
            hidden: hidden,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  String? _prevPeriodLabel(AppLocalizations l10n) {
    final prev = _period.previous;
    return prev?.label(l10n);
  }

  // -------------------------------- insights --------------------------------

  /// Smart takeaways comparing the selected period against the previous
  /// one: biggest category, largest movers, and daily spending pace.
  /// Noise guards: a category must represent at least 3% of the period's
  /// spending, and movers need a >= 15% swing to be worth mentioning.
  List<({IconData icon, Color color, String title, String subtitle})>
  _buildInsights(
    BuildContext context,
    List<CategoryTotal> cur,
    List<CategoryTotal> prev,
    Map<int, Category> cats,
    bool hidden,
    AppLocalizations l10n,
  ) {
    final insights =
        <({IconData icon, Color color, String title, String subtitle})>[];
    final curTotal = cur.fold<int>(0, (s, e) => s + e.total);
    if (curTotal == 0) return insights;
    final prevTotal = prev.fold<int>(0, (s, e) => s + e.total);
    final prevLabel = _prevPeriodLabel(l10n);
    final curMap = {for (final e in cur) e.categoryId: e.total};
    final prevMap = {for (final e in prev) e.categoryId: e.total};
    String nameOf(int id) => cats[id]?.name ?? l10n.statsOther;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    (IconData, Color) badgeOf(int id) {
      final c = cats[id];
      return (
        c == null ? Icons.category_outlined : iconForKey(c.iconKey),
        c == null ? context.accent : colorFromHex(c.colorHex),
      );
    }

    // 1. Biggest category.
    final top = cur.first; // already sorted largest-first by the DB
    final share = (top.total / curTotal * 100).round();
    final (topIcon, topColor) = badgeOf(top.categoryId);
    insights.add((
      icon: topIcon,
      color: topColor,
      title: l10n.statsLeadsSpending(nameOf(top.categoryId)),
      subtitle: l10n.statsLeadsSubtitle(m(top.total), share),
    ));

    // When viewing "All transactions", there is no previous period to compare.
    final prevPeriod = _period.previous;
    if (prevLabel == null || prevPeriod == null) return insights;

    // 2-3. Biggest riser and faller vs previous period.
    final threshold = (curTotal * 0.03).ceil().clamp(1, 1 << 62);
    var riserId = -1;
    var riserPct = 0.0;
    var newId = -1;
    var newAmount = 0;
    var fallerId = -1;
    var fallerPct = 0.0;
    var goneId = -1;
    var goneAmount = 0;
    for (final id in {...curMap.keys, ...prevMap.keys}) {
      final c = curMap[id] ?? 0;
      final p = prevMap[id] ?? 0;
      if ((c > p ? c : p) < threshold) continue;
      if (p == 0) {
        if (c > newAmount) {
          newId = id;
          newAmount = c;
        }
      } else if (c == 0) {
        if (p > goneAmount) {
          goneId = id;
          goneAmount = p;
        }
      } else {
        final pct = (c - p) / p;
        if (pct >= 0.15 && pct > riserPct) {
          riserId = id;
          riserPct = pct;
        } else if (pct <= -0.15 && pct < fallerPct) {
          fallerId = id;
          fallerPct = pct;
        }
      }
    }
    if (riserId != -1) {
      final pct = (riserPct * 100).round();
      insights.add((
        icon: Icons.trending_up,
        color: context.expense,
        title: l10n.statsUpPct(nameOf(riserId), pct),
        subtitle: l10n.statsRiserSubtitle(
          m(curMap[riserId]!),
          m(prevMap[riserId]!),
          prevLabel,
        ),
      ));
    } else if (newId != -1) {
      final badgeColor = badgeOf(newId).$2;
      insights.add((
        icon: Icons.fiber_new_outlined,
        color: badgeColor,
        title: l10n.statsNewSpending(nameOf(newId)),
        subtitle: l10n.statsNewSubtitle(m(newAmount)),
      ));
    }
    if (fallerId != -1) {
      final pct = (-fallerPct * 100).round();
      insights.add((
        icon: Icons.trending_down,
        color: context.income,
        title: l10n.statsDownPct(nameOf(fallerId), pct),
        subtitle: l10n.statsFallerSubtitle(
          m(prevMap[fallerId]! - curMap[fallerId]!),
          prevLabel,
        ),
      ));
    } else if (goneId != -1) {
      insights.add((
        icon: Icons.check_circle_outline,
        color: context.income,
        title: l10n.statsNoSpending(nameOf(goneId)),
        subtitle: l10n.statsNoSpendingSubtitle(m(goneAmount), prevLabel),
      ));
    }

    // 4. Daily pace.
    final elapsed = _period.elapsedDays();
    final prevDays = prevPeriod.totalDays;
    if (elapsed >= 3 && prevDays > 0 && prevTotal > 0) {
      final paceCur = (curTotal / elapsed).round();
      final pacePrev = (prevTotal / prevDays).round();
      final up = paceCur > pacePrev;
      insights.add((
        icon: Icons.speed_outlined,
        color: up ? context.expense : context.income,
        title: l10n.statsDailyPace(m(paceCur)),
        subtitle: up
            ? l10n.statsPaceAbove(m(pacePrev), prevLabel)
            : l10n.statsPaceBelow(m(pacePrev), prevLabel),
      ));
    }
    return insights;
  }

  Widget _insightsCard(
    BuildContext context,
    List<CategoryTotal> cur,
    List<CategoryTotal> prev,
    Map<int, Category> cats,
    bool hidden,
    AppLocalizations l10n,
  ) {
    final insights = _buildInsights(context, cur, prev, cats, hidden, l10n);
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: insights.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                l10n.statsInsightsEmpty,
                style: TextStyle(color: context.textMuted, fontSize: 13),
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < insights.length; i++)
                  Entrance(
                    delay: Duration(milliseconds: 60 * i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: insights[i].color.withValues(alpha: 0.14),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              insights[i].icon,
                              size: 20,
                              color: insights[i].color,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  insights[i].title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  insights[i].subtitle,
                                  style: TextStyle(
                                    color: context.textMuted,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  // -------------------------------- donut --------------------------------

  /// A donut slice: either a real category or the aggregated "Other".
  ({int? categoryId, String name, String colorHex, int amount}) _sliceOf(
    CategoryTotal e,
    Map<int, Category> cats,
    AppLocalizations l10n,
  ) => (
    categoryId: e.categoryId,
    name: cats[e.categoryId]?.name ?? l10n.statsOther,
    colorHex: cats[e.categoryId]?.colorHex ?? '#9CA3AF',
    amount: e.total,
  );

  Widget _donut(
    BuildContext context,
    List<CategoryTotal> totals,
    Map<int, Category> cats,
    bool hidden,
    AppLocalizations l10n,
  ) {
    // Already grouped and sorted by the database.
    final sorted = totals;
    final total = sorted.fold<int>(0, (s, e) => s + e.total);
    if (total == 0) {
      return GlassCard(
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Text(
              l10n.statsNoExpensesThisMonth,
              style: TextStyle(color: context.textMuted),
            ),
          ),
        ),
      );
    }

    // Top 5 slices + an aggregated "Other" so no spending goes missing.
    final slices =
        <({int? categoryId, String name, String colorHex, int amount})>[
          for (final e in sorted.take(5)) _sliceOf(e, cats, l10n),
          if (sorted.length > 5)
            (
              categoryId: null,
              name: l10n.statsOther,
              colorHex: '#9CA3AF',
              amount: sorted.skip(5).fold<int>(0, (s, e) => s + e.total),
            ),
        ];
    if (_touchedDonutIndex >= slices.length) _touchedDonutIndex = -1;
    final touched = _touchedDonutIndex >= 0 ? slices[_touchedDonutIndex] : null;

    return GlassCard(
      child: Column(
        children: [
          SizedBox(
            height: 200,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PieChart(
                  PieChartData(
                    centerSpaceRadius: 58,
                    sectionsSpace: 3,
                    pieTouchData: PieTouchData(
                      touchCallback: (event, response) {
                        setState(() {
                          if (event is FlTapUpEvent &&
                              response?.touchedSection != null) {
                            final i =
                                response!.touchedSection!.touchedSectionIndex;
                            _touchedDonutIndex = _touchedDonutIndex == i
                                ? -1
                                : i;
                          } else if (event is FlTapUpEvent) {
                            _touchedDonutIndex = -1;
                          }
                        });
                      },
                    ),
                    sections: [
                      for (var i = 0; i < slices.length; i++)
                        PieChartSectionData(
                          value: slices[i].amount.toDouble(),
                          color: colorFromHex(slices[i].colorHex),
                          radius: _touchedDonutIndex == i ? 44 : 34,
                          title: '',
                        ),
                    ],
                  ),
                  duration: _animDuration,
                  curve: _animCurve,
                ),
                // Center readout: total, or the tapped slice. Constrained well
                // inside the hole diameter (2 x 58 = 116) for clean margin.
                IgnorePointer(
                  child: SizedBox(
                    width: 98,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          touched?.name ?? l10n.statsTotal,
                          style: TextStyle(
                            color: context.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            hidden
                                ? maskMoneyText(
                                    formatMoney(touched?.amount ?? total),
                                  )
                                : formatMoney(touched?.amount ?? total),
                            style: AppTextStyles.amount(size: 18),
                          ),
                        ),
                        if (touched != null)
                          Text(
                            '${(touched.amount / total * 100).toStringAsFixed(0)}%',
                            style: TextStyle(
                              color: context.accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < slices.length; i++)
            _legendRow(
              colorHex: slices[i].colorHex,
              name: slices[i].name,
              amount: slices[i].amount,
              total: total,
              selected: _touchedDonutIndex == i,
              hidden: hidden,
              onTap: () {
                Haptics.select();
                setState(() {
                  _touchedDonutIndex = _touchedDonutIndex == i ? -1 : i;
                });
              },
              onDoubleTap: () {
                Haptics.select();
                final s = slices[i];
                if (s.categoryId != null) {
                  Navigator.of(context).push(
                    AppPageRoute(
                      builder: (_) => TransactionsScreen(
                        initialPeriod: _period,
                        initialCategoryId: s.categoryId,
                        initialCategoryName: s.name,
                        initialCategoryColorHex: s.colorHex,
                        initialCategoryIconKey: cats[s.categoryId]?.iconKey,
                        initialKind: 'expense',
                      ),
                    ),
                  );
                } else {
                  StructureScreen.open(context, period: _period);
                }
              },
            ),
        ],
      ),
    );
  }

  Widget _legendRow({
    required String colorHex,
    required String name,
    required int amount,
    required int total,
    required bool selected,
    required bool hidden,
    required VoidCallback onTap,
    VoidCallback? onDoubleTap,
  }) {
    return InkWell(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        decoration: BoxDecoration(
          color: selected
              ? context.accent.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: colorFromHex(colorHex),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(name)),
            Text(
              '${(amount / total * 100).toStringAsFixed(0)}%  ${hidden ? maskMoneyText(formatMoney(amount)) : formatMoney(amount)}',
              style: AppTextStyles.amount(size: 13),
            ),
          ],
        ),
      ),
    );
  }

  // -------------------------------- bars ---------------------------------

  /// Lookup: 'yyyy-MM' -> kind -> total, from the pre-aggregated stream.
  Map<String, Map<String, int>> _monthlyLookup(List<MonthlyTotal> totals) {
    final map = <String, Map<String, int>>{};
    for (final t in totals) {
      map.putIfAbsent(t.month, () => {})[t.kind] = t.total;
    }
    return map;
  }

  String _monthKey(DateTime m) =>
      '${m.year}-${m.month.toString().padLeft(2, '0')}';

  Widget _bars(
    BuildContext context,
    List<MonthlyTotal> totals,
    bool hidden,
    AppLocalizations l10n,
  ) {
    final now = DateTime.now();
    final months = List.generate(
      6,
      (i) => DateTime(now.year, now.month - 5 + i),
    );
    final monthNames = monthAbbreviations();
    final lookup = _monthlyLookup(totals);

    double maxY = 1;
    final groups = <BarChartGroupData>[];
    for (var i = 0; i < months.length; i++) {
      final kinds = lookup[_monthKey(months[i])] ?? const {};
      final income = (kinds['income'] ?? 0).toDouble();
      final expense = (kinds['expense'] ?? 0).toDouble();
      if (income > maxY) maxY = income;
      if (expense > maxY) maxY = expense;
      groups.add(
        BarChartGroupData(
          x: i,
          barRods: [
            BarChartRodData(
              toY: income,
              width: 9,
              borderRadius: BorderRadius.circular(4),
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [
                  context.income,
                  context.income.withValues(alpha: 0.55),
                ],
              ),
            ),
            BarChartRodData(
              toY: expense,
              width: 9,
              borderRadius: BorderRadius.circular(4),
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [
                  context.expense,
                  context.expense.withValues(alpha: 0.55),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return GlassCard(
      child: SizedBox(
        height: 210,
        child: BarChart(
          BarChartData(
            maxY: maxY * 1.15,
            gridData: const FlGridData(show: false),
            borderData: FlBorderData(show: false),
            barTouchData: BarTouchData(
              enabled: true,
              touchTooltipData: BarTouchTooltipData(
                getTooltipColor: (_) => context.raised,
                // Keep the tooltip inside the card instead of overflowing
                // its edges when touching edge bars.
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                tooltipPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                getTooltipItem: (group, groupIndex, rod, rodIndex) {
                  final m = months[group.x.toInt()];
                  final isIncome = rodIndex == 0;
                  return BarTooltipItem(
                    '${_monthLabel(m)}\n',
                    TextStyle(color: context.textMuted, fontSize: 11),
                    children: [
                      TextSpan(
                        text:
                            '${isIncome ? l10n.statsIncome : l10n.statsExpense}: ${hidden ? maskMoneyText(formatMoney(rod.toY.toInt())) : formatMoney(rod.toY.toInt())}',
                        style: TextStyle(
                          color: isIncome
                              ? context.income
                              : context.expense,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            titlesData: FlTitlesData(
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  // No labels for an empty chart — a lone "Rp 1" top label
                  // would be worse than none.
                  showTitles: maxY > 1,
                  reservedSize: 44,
                  interval: maxY * 1.15,
                  getTitlesWidget: (v, meta) {
                    // Only the extremes — keeps the chart clean. The top
                    // label shows the tallest bar, not the padded axis max.
                    final isMin = (v - meta.min).abs() < 1e-6;
                    final isMax = (v - meta.max).abs() < 1e-6;
                    if (!isMin && !isMax) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        _compactMoney(isMin ? 0 : maxY.toInt(), hidden),
                        style: TextStyle(
                          fontSize: 10,
                          color: context.textMuted,
                        ),
                      ),
                    );
                  },
                ),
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
                  getTitlesWidget: (v, _) => Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      monthNames[months[v.toInt()].month - 1],
                      style: TextStyle(fontSize: 11, color: context.textMuted),
                    ),
                  ),
                ),
              ),
            ),
            barGroups: groups,
          ),
          duration: _animDuration,
          curve: _animCurve,
        ),
      ),
    );
  }

  // -------------------------------- trend --------------------------------

  /// Month labels + net savings per month (income minus expense, cash
  /// basis: transfers between ordinary wallets are neutral, but a
  /// transfer into a paylater wallet counts as spending when paid).
  /// Shared by the chart and the fixed touch readout.
  (List<DateTime>, List<double>) _trendData(List<MonthlyTotal> totals) {
    final now = DateTime.now();
    final months = List.generate(
      6,
      (i) => DateTime(now.year, now.month - 5 + i),
    );
    final lookup = _monthlyLookup(totals);
    final nets = <double>[];
    for (var i = 0; i < months.length; i++) {
      final kinds = lookup[_monthKey(months[i])] ?? const {};
      // Cash basis: 'expense' here already includes installments paid
      // that month; transfers between ordinary wallets stay neutral.
      nets.add(((kinds['income'] ?? 0) - (kinds['expense'] ?? 0)).toDouble());
    }
    return (months, nets);
  }

  /// Fixed readout for the touched trend point. Lives in the section header,
  /// above the chart, so the finger never covers it.
  Widget _trendReadout(List<MonthlyTotal> totals, bool hidden) {
    final i = _trendSelected;
    if (i == null) return const SizedBox.shrink();
    final (months, nets) = _trendData(totals);
    if (i < 0 || i >= months.length) return const SizedBox.shrink();
    return Text(
      '${_monthLabel(months[i])} · ${hidden ? maskMoneyText(formatMoney(nets[i].toInt())) : formatMoney(nets[i].toInt())}',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: context.accent,
      ),
    );
  }

  Widget _trendLine(
    BuildContext context,
    List<MonthlyTotal> totals,
    bool hidden,
  ) {
    final (months, nets) = _trendData(totals);
    final spots = [
      for (var i = 0; i < nets.length; i++) FlSpot(i.toDouble(), nets[i]),
    ];

    // Axis bounds from the data, with headroom: the curved line overshoots
    // the data points slightly, so exact data bounds would clip it at the
    // plot edges.
    final dataMin = spots.map((s) => s.y).reduce((a, b) => a < b ? a : b);
    final dataMax = spots.map((s) => s.y).reduce((a, b) => a > b ? a : b);
    var pad = (dataMax - dataMin) * 0.12;
    if (pad <= 0) {
      // Flat line (e.g. no data yet) — give the chart some room.
      pad = dataMax.abs() * 0.1;
      if (pad <= 0) pad = 1;
    }
    final minY = dataMin - pad;
    final maxY = dataMax + pad;

    return GlassCard(
      child: SizedBox(
        height: 180,
        child: LineChart(
          LineChartData(
            minY: minY,
            maxY: maxY,
            lineTouchData: LineTouchData(
              enabled: true,
              // Generous hit target: points sit ~60px apart, so 40px makes
              // the whole plot tappable and the nearest point wins.
              touchSpotThreshold: 40,
              touchCallback: (event, response) {
                final touched = response?.lineBarSpots;
                if (touched == null || touched.isEmpty) return;
                final idx = touched.first.spotIndex;
                if (idx != _trendSelected) {
                  setState(() => _trendSelected = idx);
                }
              },
              touchTooltipData: LineTouchTooltipData(
                // The value is shown in the fixed header readout instead:
                // an invisible tooltip keeps the spot highlight without a
                // floating box the finger would cover.
                getTooltipColor: (_) => Colors.transparent,
                tooltipPadding: EdgeInsets.zero,
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                getTooltipItems: (touchedSpots) => touchedSpots
                    .map(
                      (_) => const LineTooltipItem('', TextStyle(fontSize: 1)),
                    )
                    .toList(),
              ),
            ),
            gridData: const FlGridData(show: false),
            extraLinesData: ExtraLinesData(
              horizontalLines: [
                // Break-even baseline — only when the data crosses zero.
                if (minY < 0 && maxY > 0)
                  HorizontalLine(
                    y: 0,
                    color: context.textMuted.withValues(alpha: 0.35),
                    strokeWidth: 1,
                    dashArray: [4, 4],
                  ),
              ],
            ),
            titlesData: FlTitlesData(
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 44,
                  interval: maxY - minY,
                  getTitlesWidget: (v, meta) {
                    // Only the extremes — keeps the chart clean. Labels show
                    // the true data values, not the padded axis bounds.
                    final isMin = (v - meta.min).abs() < 1e-6;
                    final isMax = (v - meta.max).abs() < 1e-6;
                    if (!isMin && !isMax) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        _compactMoney(
                          (isMin ? dataMin : dataMax).round(),
                          hidden,
                        ),
                        style: TextStyle(
                          fontSize: 10,
                          color: context.textMuted,
                        ),
                      ),
                    );
                  },
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: 1,
                  getTitlesWidget: (v, _) => Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _shortMonth(months[v.toInt()].month),
                      style: TextStyle(fontSize: 10, color: context.textMuted),
                    ),
                  ),
                ),
              ),
              topTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              rightTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
            ),
            borderData: FlBorderData(show: false),
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                isCurved: true,
                color: context.accent,
                barWidth: 3,
                dotData: const FlDotData(show: true),
                belowBarData: BarAreaData(
                  show: true,
                  color: context.accent.withValues(alpha: 0.12),
                ),
              ),
            ],
          ),
          duration: _animDuration,
          curve: _animCurve,
        ),
      ),
    );
  }

  /// Compact money for chart axis labels, e.g. 5_000_000 -> "5M".
  String _compactMoney(int amount, bool hidden) {
    if (hidden) return '••••';
    String trim(double v) {
      final s = v.toStringAsFixed(1);
      return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
    }

    final abs = amount.abs();
    if (abs >= 1000000000) return '${trim(amount / 1000000000)}B';
    if (abs >= 1000000) return '${trim(amount / 1000000)}M';
    if (abs >= 1000) return '${trim(amount / 1000)}K';
    return formatMoney(amount);
  }

  String _shortMonth(int month) {
    return monthAbbreviations()[month - 1];
  }

  String _monthLabel(DateTime m) {
    return '${monthAbbreviations()[m.month - 1]} ${m.year}';
  }

  // ------------------------------- net worth ------------------------------

  Widget _netWorthRangeChips() {
    const options = [3, 6, 12];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final m in options)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: ChoiceChip(
              label: Text('${m}M'),
              selected: _netWorthRange == m,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              selectedColor: context.accent,
              labelStyle: TextStyle(
                fontSize: 12,
                color: _netWorthRange == m
                    ? onAccent(context.accent)
                    : context.textMuted,
                fontWeight: FontWeight.w700,
              ),
              onSelected: (_) => setState(() {
                _netWorthRange = m;
                _worthSelected = null;
              }),
            ),
          ),
      ],
    );
  }

  /// Total balance over time, derived backwards from today's total using
  /// monthly income/expense sums (transfers are neutral). Accrual by
  /// design: the walk-back assumes every balance movement is an
  /// income/expense transaction, so it must not use the cash stream.
  Widget _netWorthCard(
    BuildContext context,
    bool hidden,
    AppLocalizations l10n,
  ) {
    return StreamBuilder<List<Wallet>>(
      stream: _walletsStream,
      builder: (context, wSnap) {
        final wallets = wSnap.data ?? const <Wallet>[];
        final currentTotal = wallets.fold<int>(0, (s, w) => s + w.balance);
        return StreamBuilder<List<MonthlyTotal>>(
          stream: _monthlyStream,
          builder: (context, mSnap) {
            final totals = mSnap.data ?? const <MonthlyTotal>[];
            return _netWorthChart(context, currentTotal, totals, hidden, l10n);
          },
        );
      },
    );
  }

  Widget _netWorthChart(
    BuildContext context,
    int currentTotal,
    List<MonthlyTotal> totals,
    bool hidden,
    AppLocalizations l10n,
  ) {
    final now = DateTime.now();
    final n = _netWorthRange;
    final months = List.generate(
      n,
      (i) => DateTime(now.year, now.month - n + 1 + i),
    );
    final lookup = _monthlyLookup(totals);
    // Net worth at the end of each month, walked backwards from today.
    var worth = currentTotal.toDouble();
    final points = List<double>.filled(n, 0);
    for (var i = n - 1; i >= 0; i--) {
      points[i] = worth;
      final kinds = lookup[_monthKey(months[i])] ?? const {};
      worth -= ((kinds['income'] ?? 0) - (kinds['expense'] ?? 0));
    }
    final delta = points.last - points.first;
    // The pill compares against the first month of the range; label it,
    // so the figure doesn't read as this month's change.
    final firstMonth = months.first;
    final vsLabel = firstMonth.year == months.last.year
        ? _shortMonth(firstMonth.month)
        : "${_shortMonth(firstMonth.month)} '${(firstMonth.year % 100).toString().padLeft(2, '0')}";
    final pct = points.first == 0 ? 0.0 : delta / points.first.abs() * 100;
    final up = delta >= 0;
    final spots = [for (var i = 0; i < n; i++) FlSpot(i.toDouble(), points[i])];
    // Headroom so the curved line (which overshoots the data points
    // slightly) never clips at the plot edges.
    final nwMin = spots.map((s) => s.y).reduce((a, b) => a < b ? a : b);
    final nwMax = spots.map((s) => s.y).reduce((a, b) => a > b ? a : b);
    var nwPad = (nwMax - nwMin) * 0.12;
    if (nwPad <= 0) {
      nwPad = nwMax.abs() * 0.1;
      if (nwPad <= 0) nwPad = 1;
    }
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.statsTotalNetWorth,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: context.textMuted),
              ),
              // Fixed readout for the touched point — above the chart, so
              // the finger never covers it.
              if (_worthSelected != null && _worthSelected! < months.length)
                Text(
                  '${_monthLabel(months[_worthSelected!])} · ${hidden ? maskMoneyText(formatMoney(points[_worthSelected!].toInt())) : formatMoney(points[_worthSelected!].toInt())}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: context.accent,
                  ),
                ),
            ],
          ),
          // A Wrap, not a Row: with an 8-digit total, a 7-digit delta
          // and the "vs Jun" baseline, the pill no longer fits beside
          // the number and overflowed the card's edge — it now drops
          // to its own line only when it has to.
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              CountUpMoney(
                amount: currentTotal,
                hidden: hidden,
                style: AppTextStyles.displayBalance.copyWith(
                  fontSize: 28,
                  color: context.textPrimary,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: (up ? context.income : context.expense).withValues(
                    alpha: 0.14,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${up ? '+' : ''}${hidden ? maskMoneyText(formatMoney(delta.toInt())) : formatMoney(delta.toInt())} (${up ? '+' : ''}${formatPercent(pct)}) \u00b7 vs $vsLabel',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: up ? context.income : context.expense,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 200,
            // Line-draw effect: the chart is revealed left-to-right, as if
            // the line is being drawn. Replays when the range changes.
            child: TweenAnimationBuilder<double>(
              key: ValueKey(_netWorthRange),
              tween: Tween(begin: 0.0, end: 1.0),
              duration: AppMotion.slow,
              curve: AppMotion.enter,
              builder: (context, progress, child) => ClipRect(
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: progress.clamp(0.01, 1.0),
                  child: child,
                ),
              ),
              child: LineChart(
                LineChartData(
                  // Integer bounds, so axis ticks land exactly on the
                  // spots: the old ±0.5 headroom made ticks land on
                  // half steps, duplicating the first month label and
                  // shifting the rest off their points. Edge labels are
                  // kept inside by fitInside on the titles instead.
                  minX: 0,
                  maxX: (n - 1).toDouble(),
                  minY: nwMin - nwPad,
                  maxY: nwMax + nwPad,
                  lineTouchData: LineTouchData(
                    enabled: true,
                    // Generous hit target: points sit ~60px apart, so 40px
                    // makes the whole plot tappable, nearest point wins.
                    touchSpotThreshold: 40,
                    touchCallback: (event, response) {
                      final touched = response?.lineBarSpots;
                      if (touched == null || touched.isEmpty) return;
                      final idx = touched.first.spotIndex;
                      if (idx != _worthSelected) {
                        setState(() => _worthSelected = idx);
                      }
                    },
                    touchTooltipData: LineTouchTooltipData(
                      // The value is shown in the fixed card header instead:
                      // an invisible tooltip keeps the spot highlight without
                      // a floating box the finger would cover.
                      getTooltipColor: (_) => Colors.transparent,
                      tooltipPadding: EdgeInsets.zero,
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipItems: (touchedSpots) => touchedSpots
                          .map(
                            (_) => const LineTooltipItem(
                              '',
                              TextStyle(fontSize: 1),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  gridData: const FlGridData(show: false),
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 44,
                        interval: (nwMax + nwPad) - (nwMin - nwPad),
                        getTitlesWidget: (v, meta) {
                          // Only the extremes — keeps the chart clean.
                          // Labels show the true data values, not the
                          // padded axis bounds.
                          final isMin = (v - meta.min).abs() < 1e-6;
                          final isMax = (v - meta.max).abs() < 1e-6;
                          if (!isMin && !isMax) return const SizedBox.shrink();
                          return SideTitleWidget(
                            meta: meta,
                            fitInside: SideTitleFitInsideData.fromTitleMeta(
                              meta,
                            ),
                            child: Text(
                              _compactMoney(
                                (isMin ? nwMin : nwMax).round(),
                                hidden,
                              ),
                              style: TextStyle(
                                fontSize: 10,
                                color: context.textMuted,
                              ),
                            ),
                          );
                        },
                      ),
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
                        interval: 1,
                        getTitlesWidget: (v, meta) => SideTitleWidget(
                          meta: meta,
                          fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
                          child: Text(
                            _shortMonth(months[v.toInt()].month),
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
                      color: context.accent,
                      barWidth: 3,
                      dotData: const FlDotData(show: false),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            context.accent.withValues(alpha: 0.32),
                            context.accent.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                duration: _animDuration,
                curve: _animCurve,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
