import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/ambient_glow.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/form_sheet.dart';
import '../../core/widgets/screen_header.dart';
import '../transactions/add_transaction_sheet.dart';
import '../transactions/widgets/month_selector.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_locale.dart';
import '../../core/utils/cash_basis.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/widgets/amount_text.dart';
import '../../core/widgets/count_up_money.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import '../accounts/active_account_banner.dart';
import '../transactions/widgets/transaction_tile.dart';

/// Per-day cash-basis totals for one calendar cell.
class _DayTotal {
  int income = 0;
  int expense = 0;
}

/// Month calendar: per-day income/expense/net in every cell,
/// month summary on top, tap a day for its transactions.
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  int _slideDir = 1;

  AppDatabase? _streamDb;
  DateTime? _streamStart;
  int? _streamAccountId;
  late Stream<List<Wallet>> _walletsStream;
  late Stream<List<TransactionWithDetails>> _txStream;

  void _syncStreams(
    AppDatabase db,
    DateTime start,
    DateTime end,
    int? accountId,
  ) {
    if (!identical(_streamDb, db)) {
      _walletsStream = db.watchWallets();
    }
    if (!identical(_streamDb, db) ||
        _streamStart != start ||
        _streamAccountId != accountId) {
      _streamDb = db;
      _streamStart = start;
      _streamAccountId = accountId;
      _txStream = db.watchTransactionsInRange(start, end, accountId: accountId);
    }
  }

  void _shift(int delta) => setState(() {
    _slideDir = delta.sign;
    _month = DateTime(_month.year, _month.month + delta);
  });

  void _goToToday() {
    final now = DateTime.now();
    final current = DateTime(now.year, now.month);
    if (current == _month) return;
    setState(() {
      _slideDir = current.isAfter(_month) ? 1 : -1;
      _month = current;
    });
  }

  /// The Today pill is redundant while already viewing the current month.
  bool get _isCurrentMonth {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<({int tab, int seq})>(tabReselectProvider, (_, next) {
      if (next.tab == 2) _goToToday();
    });
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final accountId = ref.watch(selectedAccountProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    final first = DateTime(_month.year, _month.month);
    // Sunday-first grid covering 6 weeks.
    final gridStart = first.subtract(Duration(days: first.weekday % 7));
    final gridEnd = gridStart
        .add(const Duration(days: 42))
        .subtract(const Duration(seconds: 1));
    _syncStreams(db, gridStart, gridEnd, accountId);
    final today = DateTime.now();
    final todayKey = DateTime(today.year, today.month, today.day);

    final disabled = MediaQuery.disableAnimationsOf(context);
    final switchDuration = disabled ? Duration.zero : AppMotion.normal;

    return Scaffold(
      body: AmbientGlow(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenHeader(
              title: l10n.calendarTitle,
              tabIndex: 2,
              action: AnimatedSwitcher(
                duration: switchDuration,
                child: _isCurrentMonth
                    ? const SizedBox.shrink(key: ValueKey('no-today'))
                    : HeaderPillButton(
                        key: const ValueKey('today'),
                        label: l10n.commonToday,
                        onTap: _goToToday,
                      ),
              ),
            ),
            const Align(
              alignment: Alignment.centerLeft,
              child: ActiveAccountBanner(),
            ),
            Expanded(
              child: StreamBuilder<List<Wallet>>(
                stream: _walletsStream,
                builder: (context, wSnap) {
                  // Wallet-kind lookup for the cash-basis rule: a
                  // transfer counts as an expense only when its
                  // destination is a paylater wallet.
                  final walletKinds = {
                    for (final w in (wSnap.data ?? const <Wallet>[]))
                      w.id: w.kind,
                  };
                  return StreamBuilder<List<TransactionWithDetails>>(
                    stream: _txStream,
                    builder: (context, snap) {
                      final items =
                          snap.data ?? const <TransactionWithDetails>[];
                      final totals = <DateTime, _DayTotal>{};
                      for (final d in items) {
                        final t = d.transaction;
                        final key = DateTime(
                          t.date.year,
                          t.date.month,
                          t.date.day,
                        );
                        final day = totals.putIfAbsent(key, _DayTotal.new);
                        // Cash basis: paylater purchases don't count, but a
                        // transfer into a paylater wallet counts as an expense.
                        final destKind = t.toWalletId == null
                            ? null
                            : walletKinds[t.toWalletId];
                        day.income += cashIncomeOf(
                          kind: t.kind,
                          sourceWalletKind: d.wallet.kind,
                          destWalletKind: destKind,
                          amount: t.amount,
                        );
                        day.expense += cashExpenseOf(
                          kind: t.kind,
                          sourceWalletKind: d.wallet.kind,
                          destWalletKind: destKind,
                          amount: t.amount,
                        );
                      }
                      var monthIncome = 0;
                      var monthExpense = 0;
                      for (final d in items) {
                        final t = d.transaction;
                        if (t.date.year != _month.year ||
                            t.date.month != _month.month) {
                          continue;
                        }
                        final destKind = t.toWalletId == null
                            ? null
                            : walletKinds[t.toWalletId];
                        monthIncome += cashIncomeOf(
                          kind: t.kind,
                          sourceWalletKind: d.wallet.kind,
                          destWalletKind: destKind,
                          amount: t.amount,
                        );
                        monthExpense += cashExpenseOf(
                          kind: t.kind,
                          sourceWalletKind: d.wallet.kind,
                          destWalletKind: destKind,
                          amount: t.amount,
                        );
                      }
                      return Column(
                        children: [
                          MonthSelector(
                            month: _month,
                            onShift: _shift,
                            onPick: _pickMonth,
                          ),
                          _summary(monthIncome, monthExpense, hidden),
                          _weekdayHeader(),
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: switchDuration,
                              layoutBuilder: (currentChild, previousChildren) =>
                                  Stack(
                                    children: [
                                      ...previousChildren,
                                      ?currentChild,
                                    ],
                                  ),
                              transitionBuilder: (child, animation) {
                                // Direction-aware slide: the incoming month enters
                                // from the tapped side, the outgoing exits opposite.
                                final monthKey =
                                    (child.key! as ValueKey<DateTime>).value;
                                final incoming = monthKey == _month;
                                final begin = incoming
                                    ? Offset(0.3 * _slideDir, 0)
                                    : Offset(-0.3 * _slideDir, 0);
                                final position =
                                    Tween<Offset>(
                                      begin: begin,
                                      end: Offset.zero,
                                    ).animate(
                                      CurvedAnimation(
                                        parent: animation,
                                        curve: incoming
                                            ? AppMotion.enter
                                            : AppMotion.exit,
                                      ),
                                    );
                                return ClipRect(
                                  child: FadeTransition(
                                    opacity: animation,
                                    child: SlideTransition(
                                      position: position,
                                      child: child,
                                    ),
                                  ),
                                );
                              },
                              child: KeyedSubtree(
                                key: ValueKey(_month),
                                child: _grid(gridStart, totals, todayKey, hidden),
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
          ],
        ),
      ),
    );
  }

  // -------------------------------- header --------------------------------

  Future<void> _pickMonth() async {
    final picked = await showMonthYearPicker(context, _month);
    if (picked == null || !mounted) return;
    final target = DateTime(picked.year, picked.month);
    if (target == _month) return;
    setState(() {
      _slideDir = target.isAfter(_month) ? 1 : -1;
      _month = target;
    });
  }

  Widget _summary(int income, int expense, bool hidden) {
    final l10n = AppLocalizations.of(context)!;
    final total = income - expense;
    Widget cell(String label, Widget value) => Expanded(
      child: Column(
        children: [
          Text(label, style: TextStyle(color: context.textMuted, fontSize: 13)),
          const SizedBox(height: 4),
          value,
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          cell(
            l10n.calendarIncome,
            CountUpMoney(
              amount: income,
              hidden: hidden,
              style: AppTextStyles.amount(
                size: 15,
                weight: FontWeight.w700,
              ).copyWith(color: context.income),
            ),
          ),
          cell(
            l10n.calendarExpense,
            CountUpMoney(
              amount: expense,
              hidden: hidden,
              format: (v) => '-${formatMoney(v)}',
              style: AppTextStyles.amount(
                size: 15,
                weight: FontWeight.w700,
              ).copyWith(color: context.expense),
            ),
          ),
          cell(
            l10n.calendarTotal,
            CountUpMoney(
              amount: total,
              hidden: hidden,
              format: (v) => v >= 0 ? formatMoney(v) : '-${formatMoney(-v)}',
              style: AppTextStyles.amount(size: 15, weight: FontWeight.w700)
                  .copyWith(
                    color: total == 0
                        ? context.textMuted
                        : total > 0
                        ? context.income
                        : context.expense,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _weekdayHeader() {
    return Row(
      children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  weekdayAbbreviations()[i],
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: i == 0 ? context.expense : context.textMuted,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // -------------------------------- grid --------------------------------

  Widget _grid(
    DateTime gridStart,
    Map<DateTime, _DayTotal> totals,
    DateTime todayKey,
    bool hidden,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cellW =
            ((constraints.maxWidth - 16) / 7).clamp(1.0, double.infinity);
        final fitCellH = (constraints.maxHeight - 8) / 6;
        final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.5);
        final minCellH = 68.0 * scale;
        final scrollable = fitCellH < minCellH;
        final cellH = scrollable ? minCellH : fitCellH;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          physics: scrollable
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            childAspectRatio: cellW / cellH,
          ),
          itemCount: 42,
          itemBuilder: (_, i) {
            final day = gridStart.add(Duration(days: i));
            final key = DateTime(day.year, day.month, day.day);
            final total = totals[key];
            return _dayCell(day, total, key == todayKey, hidden);
          },
        );
      },
    );
  }

  Widget _dayCell(
    DateTime day,
    _DayTotal? total,
    bool isToday,
    bool hidden,
  ) {
    final inMonth = day.month == _month.month;
    final isSunday = day.weekday == DateTime.sunday;
    final income = total?.income ?? 0;
    final expense = total?.expense ?? 0;
    // Only show the net line when a day has BOTH income and expense;
    // repeating a single-direction total underneath itself adds clutter.
    final showNet = income > 0 && expense > 0;
    final net = income - expense;
    final muted = context.textMuted;
    final dimmed = inMonth ? 1.0 : 0.35;

    // "7/1" style label for the 1st, like classic money-manager apps.
    final dayLabel = day.day == 1 ? '${day.month}/${day.day}' : '${day.day}';

    Widget amountLine(
      String text,
      Color color, {
      FontWeight weight = FontWeight.w400,
    }) {
      return SizedBox(
        width: double.infinity,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 10,
              height: 1.2,
              color: color,
              fontWeight: weight,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );
    }

    return InkWell(
      onTap: () => _showDay(day),
      child: Opacity(
        opacity: dimmed,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: context.hairline, width: 0.5),
            color: isToday ? context.accent.withValues(alpha: 0.12) : null,
          ),
          padding: const EdgeInsets.all(3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dayLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                  color: isToday
                      ? context.accent
                      : isSunday
                      ? context.expense
                      : context.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              if (income > 0)
                amountLine(
                  hidden ? '•••' : formatAmountInput(income),
                  context.income,
                ),
              if (expense > 0)
                amountLine(
                  hidden ? '-•••' : '-${formatAmountInput(expense)}',
                  context.expense,
                ),
              if (showNet)
                amountLine(
                  hidden
                      ? '•••'
                      : net >= 0
                          ? formatAmountInput(net)
                          : '-${formatAmountInput(-net)}',
                  muted,
                  weight: FontWeight.w600,
                ),
            ],
          ),
        ),
      ),
    );
  }

  // -------------------------------- day sheet --------------------------------

  void _showDay(DateTime day) {
    Haptics.select();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DaySheet(
        initialDay: day,
        hidden: ref.read(balanceHiddenProvider),
        onAdd: (d) {
          Navigator.of(context).pop();
          final now = DateTime.now();
          showSnackSheet(
            context,
            (_) => AddTransactionSheet(
              // Prefill the picked day, keeping the current time.
              initialDate: DateTime(
                d.year,
                d.month,
                d.day,
                now.hour,
                now.minute,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Day detail panel: transactions for one day, < > to flip through days,
/// and an Add button that opens the add sheet prefilled with the shown day.
///
/// The sheet subscribes to its own day's range live instead of reading
/// the grid's snapshot, so edits/deletes made from inside it refresh it
/// immediately, and flipping past the 42-day grid still shows the day's
/// real transactions instead of a false "No transactions".
class _DaySheet extends ConsumerStatefulWidget {
  const _DaySheet({
    required this.initialDay,
    required this.onAdd,
    required this.hidden,
  });

  final DateTime initialDay;
  final ValueChanged<DateTime> onAdd;
  // Captured at open: the sheet is modal, so the Home eye can't be
  // reached while it is up.
  final bool hidden;

  @override
  ConsumerState<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends ConsumerState<_DaySheet> {
  late DateTime _day;

  AppDatabase? _streamDb;
  DateTime? _streamDay;
  int? _streamAccountId;
  late Stream<List<Wallet>> _walletsStream;
  late Stream<List<TransactionWithDetails>> _txStream;

  void _syncStreams(
    AppDatabase db,
    DateTime dayStart,
    DateTime dayEnd,
    int? accountId,
  ) {
    if (!identical(_streamDb, db)) {
      _walletsStream = db.watchWallets();
    }
    if (!identical(_streamDb, db) ||
        _streamDay != dayStart ||
        _streamAccountId != accountId) {
      _streamDb = db;
      _streamDay = dayStart;
      _streamAccountId = accountId;
      _txStream = db.watchTransactionsInRange(
        dayStart,
        dayEnd,
        accountId: accountId,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _day = widget.initialDay;
  }

  DateTime get _key => DateTime(_day.year, _day.month, _day.day);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final accountId = ref.watch(selectedAccountProvider);
    final dayStart = _key;
    final dayEnd = _key
        .add(const Duration(days: 1))
        .subtract(const Duration(seconds: 1));
    _syncStreams(db, dayStart, dayEnd, accountId);
    return StreamBuilder<List<Wallet>>(
      stream: _walletsStream,
      builder: (context, wSnap) {
        // Wallet-kind lookup for the cash-basis rule, same as the
        // grid: a transfer counts as an expense only when its
        // destination is a paylater wallet.
        final walletKinds = {
          for (final w in (wSnap.data ?? const <Wallet>[])) w.id: w.kind,
        };
        return StreamBuilder<List<TransactionWithDetails>>(
          stream: _txStream,
          builder: (context, snap) {
            final items = snap.data ?? const <TransactionWithDetails>[];
            var income = 0;
            var expense = 0;
            for (final d in items) {
              final t = d.transaction;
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
            final net = income - expense;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.6,
              minChildSize: 0.4,
              maxChildSize: 0.9,
              builder: (_, controller) => Column(
                children: [
                  const SizedBox(height: 12),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                    child: Row(
                      children: [
                        Text(
                          DateFormat(
                            'EEE, d MMM yyyy',
                            appLocaleCode,
                          ).format(_day),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                          ),
                        ),
                        const Spacer(),
                        net == 0
                            ? Text(
                                widget.hidden
                                    ? maskMoneyText(formatMoney(0))
                                    : formatMoney(0),
                                style: TextStyle(color: context.textMuted),
                              )
                            : AmountText(
                                net.abs(),
                                isIncome: net > 0,
                                size: 15,
                                hidden: widget.hidden,
                              ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: items.isEmpty
                        ? EmptyState(
                            icon: Icons.receipt_long_outlined,
                            message: l10n.calendarNoTransactions,
                          )
                        : ListView.builder(
                            controller: controller,
                            padding: const EdgeInsets.only(bottom: 24),
                            itemCount: items.length,
                            itemBuilder: (_, i) =>
                                TransactionTile(details: items[i]),
                          ),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: l10n.calendarPreviousDay,
                            onPressed: () {
                              Haptics.select();
                              setState(
                                () => _day = _day.subtract(
                                  const Duration(days: 1),
                                ),
                              );
                            },
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                Haptics.select();
                                widget.onAdd(_day);
                              },
                              child: Text(l10n.commonAdd),
                            ),
                          ),
                          IconButton(
                            tooltip: l10n.calendarNextDay,
                            onPressed: () {
                              Haptics.select();
                              setState(
                                () => _day = _day.add(const Duration(days: 1)),
                              );
                            },
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
