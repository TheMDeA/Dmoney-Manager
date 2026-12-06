import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import '../../core/widgets/entrance.dart';
import '../../core/widgets/sliding_segmented.dart';
import '../../core/widgets/app_page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/app_prefs.dart';
import '../../core/services/notification_service.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/haptics.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/form_sheet.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import 'debt_detail_screen.dart';
import 'add_debt_sheet.dart';

/// Debt tracking: Payable / Receivable tabs, outstanding vs paid sections.
class DebtsScreen extends ConsumerStatefulWidget {
  const DebtsScreen({super.key});

  @override
  ConsumerState<DebtsScreen> createState() => _DebtsScreenState();
}

class _DebtsScreenState extends ConsumerState<DebtsScreen> {
  String _direction = 'payable';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.debtsTitle),
        actions: [
          IconButton(
            tooltip: l10n.debtAddTooltip,
            onPressed: () {
              Haptics.select();
              showFormSheet(
                context,
                (_) => AddDebtSheet(initialDirection: _direction),
              );
            },
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: StreamBuilder<List<Debt>>(
        stream: db.watchDebts(direction: _direction),
        builder: (context, snap) {
          final debts = snap.data ?? const <Debt>[];
          final outstanding = debts.where((d) => !d.isPaid).toList();
          final paid = debts.where((d) => d.isPaid).toList();
          final paidTotal = paid.fold<int>(0, (s, d) => s + d.amount);
          final outstandingColor = _direction == 'receivable'
              ? context.income
              : context.expense;

          // Amounts still owed, per debt: payments reduce what is left,
          // floored at zero. The list is small and each total is one
          // indexed SUM, so fetch them together per emission.
          return FutureBuilder<Map<int, int>>(
            future: () async {
              final totals = await Future.wait(
                outstanding.map((d) => db.debtPaidTotal(d.id)),
              );
              return <int, int>{
                for (var i = 0; i < outstanding.length; i++)
                  outstanding[i].id: totals[i],
              };
            }(),
            builder: (context, paidSnap) {
              final paidById = paidSnap.data ?? const <int, int>{};
              final remainingById = <int, int>{
                for (final d in outstanding)
                  d.id: _remaining(d.amount, paidById[d.id] ?? 0),
              };
              final outstandingTotal = remainingById.values.fold<int>(
                0,
                (s, v) => s + v,
              );
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                children: [
                  Center(
                    child: SlidingSegmented<String>(
                      values: const ['payable', 'receivable'],
                      labels: [l10n.debtPayableLabel, l10n.debtReceivableLabel],
                      selected: _direction,
                      onChanged: (v) => setState(() => _direction = v),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _band(
                    context,
                    _direction == 'payable'
                        ? l10n.debtNotYetPay
                        : l10n.debtNotYetReceived,
                    outstandingTotal,
                    hidden,
                    outstandingColor,
                  ),
                  if (outstanding.isEmpty)
                    EmptyState(
                        icon: Icons.handshake_outlined,
                        title: l10n.debtsAllClearTitle,
                        message: l10n.debtsAllClearMessage)
                  else
                    for (var i = 0; i < outstanding.length; i++)
                      Entrance(
                        key: ValueKey(outstanding[i].id),
                        delay: Duration(milliseconds: (i * 60).clamp(0, 300)),
                        child: _debtTile(
                          context,
                          ref,
                          outstanding[i],
                          false,
                          remaining: remainingById[outstanding[i].id],
                        ),
                      ),
                  const SizedBox(height: 8),
                  _band(
                    context,
                    _direction == 'payable'
                        ? l10n.debtPaid
                        : l10n.debtReceived,
                    paidTotal,
                    hidden,
                    context.textMuted,
                  ),
                  for (var i = 0; i < paid.length; i++)
                    Entrance(
                      key: ValueKey(paid[i].id),
                      delay: Duration(milliseconds: (i * 60).clamp(0, 300)),
                      child: _debtTile(context, ref, paid[i], true),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _band(
    BuildContext context,
    String label,
    int total,
    bool hidden,
    Color amountColor,
  ) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(context)
            .colorScheme
            .surfaceContainerHighest
            .withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Center(
        child: Text.rich(
          TextSpan(
            style: Theme.of(context).textTheme.bodyMedium,
            children: [
              TextSpan(text: '$label  '),
              TextSpan(
                text: hidden ? maskMoneyText(formatMoney(total)) : formatMoney(total),
                style: TextStyle(
                  color: amountColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Amount still owed on a debt: total minus payments, never below zero.
  int _remaining(int amount, int paid) =>
      amount - paid < 0 ? 0 : amount - paid;

  Future<void> _applyPaidState(WidgetRef ref, Debt d, bool nowPaid) async {
    await ref.read(databaseProvider).setDebtPaid(d.id, nowPaid);
    if (nowPaid) {
      await NotificationService.cancelDebtReminder(d.id);
    } else if (d.dueDate != null && AppPrefs.debtReminders) {
      await NotificationService.scheduleDebtReminder(
        debtId: d.id,
        person: d.person,
        amount: d.amount,
        payable: d.direction == 'payable',
        dueDate: d.dueDate!,
      );
    }
  }

  Widget _debtTile(
    BuildContext context,
    WidgetRef ref,
    Debt d,
    bool paid, {
    int? remaining,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final hidden = ref.watch(balanceHiddenProvider);
    final color = colorFromHex(d.colorHex);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isOverdue = !paid && d.dueDate != null && d.dueDate!.isBefore(today);
    final dueColor = isOverdue ? context.expense : context.warning;
    final amountColor = paid
        ? context.textMuted
        : (d.direction == 'receivable' ? context.income : context.expense);

    return Dismissible(
      key: ValueKey(d.id),
      direction: paid
          ? DismissDirection.endToStart
          : DismissDirection.startToEnd,
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20),
        child: Icon(Icons.check, color: context.income),
      ),
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Icon(Icons.undo, color: context.warning),
      ),
      confirmDismiss: (direction) async {
        final messenger = ScaffoldMessenger.of(context);
        final nowPaid = direction == DismissDirection.startToEnd;
        Haptics.medium();
        await _applyPaidState(ref, d, nowPaid);
        final stateLabel = nowPaid
            ? (d.direction == 'payable' ? l10n.debtPaid : l10n.debtReceived)
            : (d.direction == 'payable'
                ? l10n.debtNotYetPay
                : l10n.debtNotYetReceived);
        messenger
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 5),
              content: Text('${d.person} — $stateLabel'),
              action: SnackBarAction(
                label: l10n.txUndo,
                onPressed: () {
                  _applyPaidState(ref, d, !nowPaid);
                },
              ),
            ),
          );
        return false;
      },
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 4),
        onTap: () {
          Haptics.select();
          Navigator.of(context)
              .push(
                AppPageRoute(
                  builder: (_) => DebtDetailScreen(debtId: d.id),
                ),
              )
              .then((_) {
                if (mounted) setState(() {});
              });
        },
        leading: CircleAvatar(
          backgroundColor: color,
          child: Text(
            d.person.isEmpty ? '?' : d.person.characters.first.toUpperCase(),
            style: TextStyle(color: onAccent(color), fontWeight: FontWeight.w700),
          ),
        ),
        title: Text(d.person, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (d.note.isNotEmpty)
              Text(d.note,
                  style: TextStyle(color: context.textMuted, fontSize: 12)),
            if (!paid && d.dueDate != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: dueColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(l10n.debtDue(formatDate(d.dueDate!)),
                      style: TextStyle(
                          color: dueColor, fontSize: 11)),
                ),
              ),
          ],
        ),
        trailing: Text(
          hidden
              ? maskMoneyText(formatMoney(remaining ?? d.amount))
              : formatMoney(remaining ?? d.amount),
          style: AppTextStyles.amount(size: 15).copyWith(
            color: amountColor,
            decoration: paid ? TextDecoration.lineThrough : null,
          ),
        ),
      ),
    );
  }

}
