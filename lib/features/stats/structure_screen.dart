import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_accents.dart';
import '../../../core/theme/app_motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/category_icons.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/stats_period.dart';
import '../../core/widgets/app_page_route.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/entrance.dart';
import '../../core/widgets/sliding_segmented.dart';
import '../../core/widgets/glass_card.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import '../accounts/active_account_banner.dart';
import '../transactions/transactions_screen.dart';
import '../transactions/widgets/month_selector.dart';
import '../transactions/widgets/transaction_tile.dart';
import 'widgets/stats_period_picker.dart';

/// "Show more" drill-down behind Stats' Overview and Spending by category:
/// income/expense for the selected period, broken down by category — a big
/// donut with percentage callouts plus a per-category list with amounts,
/// shares and transaction counts. Everything animates on period/kind/data
/// changes.
class StructureScreen extends ConsumerStatefulWidget {
  const StructureScreen({
    super.key,
    this.month,
    this.period,
    this.initialKind = 'expense',
  });

  final DateTime? month;
  final StatsPeriod? period;
  final String initialKind;

  static void open(
    BuildContext context, {
    DateTime? month,
    StatsPeriod? period,
    String initialKind = 'expense',
  }) {
    Navigator.of(context).push(
      AppPageRoute(
        builder: (_) => StructureScreen(
          month: month,
          period: period,
          initialKind: initialKind,
        ),
      ),
    );
  }

  @override
  ConsumerState<StructureScreen> createState() => _StructureScreenState();
}

class _Slice {
  const _Slice({required this.name, required this.color, required this.amount});

  final String name;
  final Color color;
  final int amount;
}

class _StructureScreenState extends ConsumerState<StructureScreen> {
  static const _animDuration = AppMotion.slow;
  static const _animCurve = Curves.easeOutCubic;

  /// Donut geometry (fl_chart 1.x draws the ring outward from the hole).
  static const _hole = 64.0;
  static const _ringBase = 38.0;
  static const _ringTouched = 50.0;

  late StatsPeriod _period;
  late String _kind;
  int _touched = -1;

  AppDatabase? _streamDb;
  String? _streamKind;
  StatsPeriod? _streamPeriod;
  int? _streamAccountId;
  late Stream<List<Category>> _catsStream;
  late Stream<List<CategoryStat>> _statsStream;

  void _syncStreams(
    AppDatabase db,
    String kind,
    StatsPeriod period,
    int? accountId,
  ) {
    if (!identical(_streamDb, db)) {
      _catsStream = db.watchCategories();
    }
    if (!identical(_streamDb, db) ||
        _streamKind != kind ||
        _streamPeriod != period ||
        _streamAccountId != accountId) {
      _streamDb = db;
      _streamKind = kind;
      _streamPeriod = period;
      _streamAccountId = accountId;
      _statsStream = db.watchCashCategoryKindStats(
        kind,
        period.from,
        period.to,
        accountId: accountId,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _period =
        widget.period ?? StatsPeriod.monthly(widget.month ?? DateTime.now());
    _kind = widget.initialKind;
  }

  bool get _isIncome => _kind == 'income';

  void _shift(int delta) {
    if (!_period.canShift) return;
    setState(() {
      _period = _period.shift(delta);
      _touched = -1;
    });
  }

  Future<void> _openPeriodSheet() async {
    final picked = await showStatsPeriodSheet(context, current: _period);
    if (picked == null || !mounted) return;
    setState(() {
      _period = picked;
      _touched = -1;
    });
  }

  Future<void> _pickPeriodDate() async {
    switch (_period.kind) {
      case StatsPeriodKind.monthly:
        final picked = await showMonthYearPicker(context, _period.anchor);
        if (picked == null || !mounted) return;
        setState(() {
          _period = StatsPeriod.monthly(picked);
          _touched = -1;
        });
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
        setState(() {
          _period = _period.kind == StatsPeriodKind.daily
              ? StatsPeriod.daily(picked)
              : StatsPeriod.weekly(picked);
          _touched = -1;
        });
      case StatsPeriodKind.custom:
        final picked = await showStatsCustomRangePicker(
          context,
          current: _period,
        );
        if (picked == null || !mounted) return;
        setState(() {
          _period = picked;
          _touched = -1;
        });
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
    _syncStreams(db, _kind, _period, accountId);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.statsStructure),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: StatsPeriodFilterButton(
              kind: _period.kind,
              onTap: _openPeriodSheet,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          StatsPeriodSelector(
            period: _period,
            onShift: _shift,
            onPick: _pickPeriodDate,
          ),
          const Align(
            alignment: Alignment.centerLeft,
            child: ActiveAccountBanner(),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: SizedBox(
              width: double.infinity,
              child: SlidingSegmented<String>(
                values: const ['income', 'expense'],
                labels: [l10n.statsIncomeSegment, l10n.statsExpenseSegment],
                selected: _kind,
                onChanged: (v) => setState(() {
                  _kind = v;
                  _touched = -1;
                }),
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<CategoryStat>>(
              // Cash basis: a paylater purchase is unpaid borrowing, so
              // it only counts when an installment is paid. The rows
              // listed in the drill-down are unchanged.
              stream: _statsStream,
              builder: (context, statSnap) {
                final stats = statSnap.data ?? const <CategoryStat>[];
                return StreamBuilder<List<Category>>(
                  stream: _catsStream,
                  builder: (context, catSnap) {
                    final cats = {
                      for (final c in (catSnap.data ?? const <Category>[]))
                        c.id: c,
                    };
                    return _body(stats, cats, hidden, l10n);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(
    List<CategoryStat> stats,
    Map<int, Category> cats,
    bool hidden,
    AppLocalizations l10n,
  ) {
    final total = stats.fold<int>(0, (s, e) => s + e.total);
    return SingleChildScrollView(
      // Replay the stagger whenever period or kind changes.
      key: ValueKey('$_kind-$_period'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _donutCard(stats, cats, total, hidden, l10n),
          const SizedBox(height: 8),
          if (total == 0)
            Entrance(
              delay: const Duration(milliseconds: 120),
              child: GlassCard(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      _isIncome
                          ? l10n.statsNoIncomeThisMonth
                          : l10n.statsNoExpensesThisMonth,
                      style: TextStyle(color: context.textMuted),
                    ),
                  ),
                ),
              ),
            )
          else
            for (var i = 0; i < stats.length; i++)
              Entrance(
                delay: Duration(milliseconds: 80 + (i * 45).clamp(0, 450)),
                child: _categoryRow(
                  stats[i],
                  cats[stats[i].categoryId],
                  total,
                  i == stats.length - 1,
                  hidden,
                  l10n,
                  selected: _touched == i,
                  onTap: () {
                    Haptics.select();
                    setState(() {
                      _touched = _touched == i ? -1 : i;
                    });
                  },
                ),
              ),
        ],
      ),
    );
  }

  Widget _donutCard(
    List<CategoryStat> stats,
    Map<int, Category> cats,
    int total,
    bool hidden,
    AppLocalizations l10n,
  ) {
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    if (total == 0) {
      return const SizedBox.shrink();
    }
    final slices = [
      for (final s in stats)
        _Slice(
          name: cats[s.categoryId]?.name ?? l10n.statsUnknown,
          color: cats[s.categoryId] != null
              ? colorFromHex(cats[s.categoryId]!.colorHex)
              : Colors.grey,
          amount: s.total,
        ),
    ];
    if (_touched >= slices.length) _touched = -1;
    final touched = _touched >= 0 ? slices[_touched] : null;

    // Percentage callouts with leader lines, for slices >= 5% (max 6).
    final callouts = <_Callout>[];
    var acc = 0;
    for (var i = 0; i < slices.length && callouts.length < 6; i++) {
      final share = slices[i].amount / total;
      final midDeg = -90 + 360 * (acc + slices[i].amount / 2) / total;
      acc += slices[i].amount;
      if (share < 0.05) continue;
      callouts.add(
        _Callout(
          midRadians: midDeg * math.pi / 180,
          outerR: _hole + (_touched == i ? _ringTouched : _ringBase),
          color: _touched >= 0 && _touched != i
              ? slices[i].color.withValues(alpha: 0.35)
              : slices[i].color,
          label: formatPercent(share * 100),
        ),
      );
    }

    final signedTotal = _isIncome ? m(total) : '-${m(total)}';

    return GlassCard(
      child: SizedBox(
        height: 300,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox.square(
              dimension: 300,
              child: PieChart(
                PieChartData(
                  centerSpaceRadius: _hole,
                  sectionsSpace: 3,
                  startDegreeOffset: -90,
                  pieTouchData: PieTouchData(
                    touchCallback: (event, response) {
                      if (event is! FlTapUpEvent) return;
                      final idx =
                          response?.touchedSection?.touchedSectionIndex ?? -1;
                      final next = idx >= 0 ? (_touched == idx ? -1 : idx) : -1;
                      if (next == _touched) return;
                      Haptics.select();
                      setState(() => _touched = next);
                    },
                  ),
                  sections: [
                    for (var i = 0; i < slices.length; i++)
                      PieChartSectionData(
                        value: slices[i].amount.toDouble(),
                        color: _touched >= 0 && _touched != i
                            ? slices[i].color.withValues(alpha: 0.32)
                            : slices[i].color,
                        radius: _touched == i ? _ringTouched : _ringBase,
                        title: '',
                      ),
                  ],
                ),
                duration: _animDuration,
                curve: _animCurve,
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _CalloutPainter(callouts: callouts)),
              ),
            ),
            // Center readout: total, or the tapped slice. Constrained well
            // inside the hole diameter (2 * 64 = 128) for clean margin.
            IgnorePointer(
              child: SizedBox(
                width: 106,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      touched?.name ??
                          (_isIncome ? l10n.statsIncome : l10n.statsExpense),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.textMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        touched != null
                            ? (_isIncome
                                  ? m(touched.amount)
                                  : '-${m(touched.amount)}')
                            : signedTotal,
                        style: AppTextStyles.amount(size: 20),
                      ),
                    ),
                    if (touched != null)
                      Text(
                        formatPercent(touched.amount / total * 100),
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
    );
  }

  Widget _categoryRow(
    CategoryStat s,
    Category? c,
    int total,
    bool last,
    bool hidden,
    AppLocalizations l10n, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    final color = c != null ? colorFromHex(c.colorHex) : Colors.grey;
    final pct = total == 0 ? 0.0 : s.total / total * 100;
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          onDoubleTap: () {
            Haptics.select();
            _openCategory(s, c, l10n);
          },
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: AppMotion.fast,
            decoration: BoxDecoration(
              color: selected
                  ? context.accent.withValues(alpha: 0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                  ),
                  child: Icon(
                    iconForKey(c?.iconKey ?? ''),
                    color: onAccent(color),
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c?.name ?? l10n.statsUnknown,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        formatPercent(pct),
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _isIncome ? m(s.total) : '-${m(s.total)}',
                      style:
                          AppTextStyles.amount(
                            size: 15,
                            weight: FontWeight.w700,
                          ).copyWith(
                            color: _isIncome
                                ? context.income
                                : context.expense,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.statsTransactionCount(s.count),
                      style: TextStyle(color: context.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (!last) Divider(height: 1, color: context.hairline),
      ],
    );
  }

  /// Drill-down: open TransactionsScreen filtered by this category and period.
  void _openCategory(CategoryStat s, Category? c, AppLocalizations l10n) {
    Navigator.of(context).push(
      AppPageRoute(
        builder: (_) => TransactionsScreen(
          initialPeriod: _period,
          initialCategoryId: s.categoryId,
          initialCategoryName: c?.name ?? l10n.statsUnknown,
          initialCategoryColorHex: c?.colorHex,
          initialCategoryIconKey: c?.iconKey,
          initialKind: _kind,
        ),
      ),
    );
  }
}

/// Modal bottom sheet listing a category's cash-basis transactions for [period]
/// (or [month] when [period] is omitted).
/// Shared by StructureScreen rows and StatsScreen spending-breakdown double-taps.
void showCategoryTransactionsSheet(
  BuildContext context,
  WidgetRef ref, {
  required int categoryId,
  required String categoryName,
  required int total,
  DateTime? month,
  StatsPeriod? period,
  required String kind,
}) {
  final db = ref.read(databaseProvider);
  final accountId = ref.read(selectedAccountProvider);
  final effectivePeriod =
      period ?? StatsPeriod.monthly(month ?? DateTime.now());
  final from = effectivePeriod.from;
  final to = effectivePeriod.to;
  // Modal sheet: capture the flag at open (the Home eye can't be
  // reached while it is up).
  final hidden = ref.read(balanceHiddenProvider);
  final l10n = AppLocalizations.of(context)!;
  final isIncome = kind == 'income';
  String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      builder: (sheetCtx, controller) => Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: sheetCtx.hairline,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    categoryName,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                    ),
                  ),
                ),
                isIncome
                    ? Text(
                        m(total),
                        style: TextStyle(
                          color: sheetCtx.income,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      )
                    : Text(
                        '-${m(total)}',
                        style: TextStyle(
                          color: sheetCtx.expense,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
              ],
            ),
          ),
          Expanded(
            child: StreamBuilder<List<TransactionWithDetails>>(
              stream: db.watchCashTransactionsForCategory(
                categoryId,
                from,
                to,
                kind: kind,
                accountId: accountId,
              ),
              builder: (context, snap) {
                final items = snap.data ?? const <TransactionWithDetails>[];
                if (items.isEmpty) {
                  return EmptyState(
                    icon: Icons.receipt_long_outlined,
                    message: l10n.statsNoTransactions,
                  );
                }
                return ListView.builder(
                  controller: controller,
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: items.length,
                  itemBuilder: (_, i) =>
                      TransactionTile(details: items[i], showDate: true),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _Callout {
  const _Callout({
    required this.midRadians,
    required this.outerR,
    required this.color,
    required this.label,
  });

  final double midRadians;
  final double outerR;
  final Color color;
  final String label;
}

/// Percentage labels with elbow leader lines around the donut,
/// in the reference app's style.
class _CalloutPainter extends CustomPainter {
  _CalloutPainter({required this.callouts});

  final List<_Callout> callouts;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    for (final c in callouts) {
      final dir = Offset(math.cos(c.midRadians), math.sin(c.midRadians));
      final rightSide = dir.dx >= 0;
      final edge = center + dir * (c.outerR + 2);
      final elbow = center + dir * (c.outerR + 22);
      final endX = center.dx + (rightSide ? 1 : -1) * (c.outerR + 22);
      final end = Offset(endX, elbow.dy);

      canvas.drawCircle(edge, 3, Paint()..color = c.color);
      canvas.drawPath(
        Path()
          ..moveTo(edge.dx, edge.dy)
          ..lineTo(elbow.dx, elbow.dy)
          ..lineTo(end.dx, end.dy),
        Paint()
          ..color = c.color
          ..strokeWidth = 1.5
          ..style = PaintingStyle.stroke,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: c.label,
          style: TextStyle(
            color: c.color,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        rightSide
            ? Offset(end.dx + 6, end.dy - tp.height / 2)
            : Offset(end.dx - 6 - tp.width, end.dy - tp.height / 2),
      );
    }
  }

  @override
  bool shouldRepaint(_CalloutPainter oldDelegate) =>
      oldDelegate.callouts != callouts;
}
