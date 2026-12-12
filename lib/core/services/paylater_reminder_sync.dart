import '../../data/database/app_database.dart';
import '../utils/paylater.dart';
import 'app_prefs.dart';
import 'notification_service.dart';

/// Keeps a paylater wallet's due-date reminder in sync with its next
/// upcoming cycle bill: reschedules it with the upcoming installment
/// group's amount and due date (or the full outstanding when no active
/// plans exist), and cancels it when nothing is upcoming, no due day is
/// set, reminders are off, the wallet isn't paylater, or the wallet is
/// gone.
///
/// Every flow that changes a paylater wallet's outstanding balance or
/// installment plans (purchases, installment payments, plan
/// add/edit/delete, transfers, balance adjustments, wallet edits,
/// restores) must call this for the affected wallet.
Future<void> syncPaylaterReminder(AppDatabase db, int walletId) async {
  final wallet = await db.getWalletById(walletId);
  if (wallet == null ||
      wallet.kind != 'paylater' ||
      wallet.dueDay == null ||
      !AppPrefs.paylaterReminders) {
    await NotificationService.cancelPaylaterReminder(walletId);
    return;
  }
  final plans = await db.plansForWallet(walletId);
  final target = paylaterReminderTarget(wallet, plans, DateTime.now());
  if (target != null && target.amount > 0) {
    await NotificationService.schedulePaylaterReminder(
      walletId: wallet.id,
      walletName: wallet.name,
      amount: target.amount,
      dueDate: target.dueDate,
    );
  } else {
    await NotificationService.cancelPaylaterReminder(walletId);
  }
}
