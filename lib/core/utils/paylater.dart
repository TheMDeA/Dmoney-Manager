import '../../core/utils/app_locale.dart';
import '../../core/utils/formatters.dart';
import '../../data/database/app_database.dart';

/// Pure paylater math and wallet helpers.
///
/// Balance model: a paylater wallet uses the same balance mechanics as
/// every other wallet — expenses push the balance down, payments
/// (transfers in) push it back toward zero. So a paylater wallet's
/// balance is negative exactly when money is owed, and the outstanding
/// amount is `-balance` (0 when the balance is zero or positive).
/// Liabilities are never mixed into asset totals: [combinedBalance]
/// excludes paylater wallets entirely.

/// Outstanding amount owed on a paylater wallet (whole IDR).
int outstandingFromBalance(int balance) => balance < 0 ? -balance : 0;

/// Outstanding amount owed on [w] (0 for non-paylater wallets too, since
/// their balances are assets — callers filter by kind first).
int paylaterOutstanding(Wallet w) => outstandingFromBalance(w.balance);

bool isPaylaterWallet(Wallet w) => w.kind == 'paylater';

List<Wallet> paylaterWallets(List<Wallet> wallets) =>
    wallets.where(isPaylaterWallet).toList();

/// Combined balance for the Wallets screen: every wallet's balance
/// except paylater wallets, whose owed amounts are liabilities, not assets.
int combinedBalance(List<Wallet> wallets) =>
    wallets.where((w) => w.kind != 'paylater').fold(0, (s, w) => s + w.balance);

/// Total outstanding across [wallets] (paylater wallets only).
int totalPaylaterOutstanding(List<Wallet> wallets) =>
    paylaterWallets(wallets).fold(0, (s, w) => s + paylaterOutstanding(w));

/// Repayments into paylater wallets in a transaction list: transfers
/// whose destination is a paylater wallet. Purchases (expenses on the
/// paylater wallet) are deliberately excluded — repayments are money
/// out of the user's other wallets, shown separately from spending.
int paylaterRepayments(
  Iterable<Transaction> transactions,
  Set<int> paylaterIds,
) => transactions
    .where(
      (t) =>
          t.kind == 'transfer' &&
          t.toWalletId != null &&
          paylaterIds.contains(t.toWalletId) &&
          !paylaterIds.contains(t.walletId),
    )
    .fold(0, (s, t) => s + t.amount);

/// Combined credit limit across paylater wallets that have one set.
int totalPaylaterLimit(List<Wallet> wallets) => paylaterWallets(
  wallets,
).where((w) => w.creditLimit != null).fold(0, (s, w) => s + w.creditLimit!);

/// Fraction of the limit used across paylater wallets that have a limit set,
/// or null when no limit is set anywhere.
double? paylaterLimitUsedRatio(List<Wallet> wallets) {
  final limited = paylaterWallets(
    wallets,
  ).where((w) => w.creditLimit != null && w.creditLimit! > 0).toList();
  final limit = limited.fold<int>(0, (s, w) => s + w.creditLimit!);
  if (limit <= 0) return null;
  final outstanding = limited.fold<int>(
    0,
    (s, w) => s + paylaterOutstanding(w),
  );
  return outstanding / limit;
}

/// Next occurrence of a monthly [dueDay] (1-31) on or after [from]'s date.
/// Days past the end of a short month clamp to that month's last day
/// (e.g. due day 31 in February lands on Feb 28).
DateTime nextDueDate({required int dueDay, required DateTime from}) {
  DateTime candidate(int year, int month) {
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, dueDay.clamp(1, lastDay));
  }

  final today = DateTime(from.year, from.month, from.day);
  final thisMonth = candidate(from.year, from.month);
  if (!thisMonth.isBefore(today)) return thisMonth;
  return candidate(from.year, from.month + 1);
}

/// The issue date of the statement whose billing cycle contains
/// [purchaseDate], for a wallet billed on [statementDay] (1-31,
/// clamped to the month's length). A cycle runs from the statement
/// day through the day before the next statement day, and the
/// statement is issued on its closing day — so a purchase ON the
/// statement day opens the next cycle (how GoPay Later and SPayLater
/// both bill).
DateTime statementDateFor({
  required DateTime purchaseDate,
  required int statementDay,
}) {
  DateTime statementIn(int year, int month) {
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, statementDay.clamp(1, lastDay));
  }

  final thisMonth = statementIn(purchaseDate.year, purchaseDate.month);
  final purchaseDay = DateTime(
    purchaseDate.year,
    purchaseDate.month,
    purchaseDate.day,
  );
  if (purchaseDay.isBefore(thisMonth)) return thisMonth;
  return statementIn(purchaseDate.year, purchaseDate.month + 1);
}

/// The due date of the statement issued on [statementDate] for a
/// wallet due on [dueDay]: the first occurrence of the due day
/// strictly after the statement date (clamped to the month's
/// length). A due day after the statement day lands in the same
/// month (statement 10th → due 25th); on or before it, in the next
/// month (statement 15th → due 1st; statement 21st → due 1st).
DateTime dueDateForStatement({
  required DateTime statementDate,
  required int dueDay,
}) {
  DateTime candidate(int year, int month) {
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, dueDay.clamp(1, lastDay));
  }

  final sameMonth = candidate(statementDate.year, statementDate.month);
  if (sameMonth.isAfter(statementDate)) return sameMonth;
  return candidate(statementDate.year, statementDate.month + 1);
}

/// A paylater wallet's next due date on or after [from], or null
/// when the wallet has no due day. With a statement day set, due
/// dates follow the billing cycle — the earliest statement due date
/// still ahead (statements issue monthly, each due per
/// [dueDateForStatement]). Without one, the legacy monthly
/// [nextDueDate] applies, so unconfigured wallets are unchanged.
DateTime? walletNextDueDate(Wallet w, DateTime from) {
  final dueDay = w.dueDay;
  if (dueDay == null) return null;
  final statementDay = w.statementDay;
  if (statementDay == null) {
    return nextDueDate(dueDay: dueDay, from: from);
  }
  final today = DateTime(from.year, from.month, from.day);
  DateTime? best;
  for (var offset = -2; offset <= 2; offset++) {
    final lastDay = DateTime(from.year, from.month + offset + 1, 0).day;
    final statement = DateTime(
      from.year,
      from.month + offset,
      statementDay.clamp(1, lastDay),
    );
    final due = dueDateForStatement(statementDate: statement, dueDay: dueDay);
    if (!due.isBefore(today) && (best == null || due.isBefore(best))) {
      best = due;
    }
  }
  return best ?? nextDueDate(dueDay: dueDay, from: from);
}

/// The paylater wallet whose bill comes due soonest, with its due date.
/// Only wallets with an outstanding amount and a due day set are eligible;
/// null when nothing is due.
({Wallet wallet, DateTime dueDate})? nextPaylaterDue(
  List<Wallet> wallets,
  DateTime now,
) {
  ({Wallet wallet, DateTime dueDate})? best;
  for (final w in paylaterWallets(wallets)) {
    if (paylaterOutstanding(w) <= 0) continue;
    final due = walletNextDueDate(w, now);
    if (due == null) continue;
    if (best == null || due.isBefore(best.dueDate)) {
      best = (wallet: w, dueDate: due);
    }
  }
  return best;
}

/// Amount due this cycle: outstanding on wallets whose next due date
/// falls in [now]'s calendar month.
int dueThisCycle(List<Wallet> wallets, DateTime now) {
  var sum = 0;
  for (final w in paylaterWallets(wallets)) {
    if (paylaterOutstanding(w) <= 0) continue;
    final due = walletNextDueDate(w, now);
    if (due == null) continue;
    if (due.year == now.year && due.month == now.month) {
      sum += paylaterOutstanding(w);
    }
  }
  return sum;
}

/// Quote for splitting a paylater purchase across [tenor] monthly payments.
///
/// Flat-monthly-fee model (how BNPL admin fees normally work): the monthly
/// fee is computed on the full principal every month, so
/// total interest = principal x monthly rate x tenor, rounded to whole IDR.
class TenorQuote {
  const TenorQuote({
    required this.monthlyAmount,
    required this.totalInterest,
    required this.totalPayable,
  });

  /// Amount due each month (principal share + monthly fee, if rated).
  final int monthlyAmount;

  /// Total interest across all months, or null when no rate is set —
  /// callers must never invent a rate.
  final int? totalInterest;

  /// Principal + total interest (principal alone when unrated).
  final int totalPayable;
}

TenorQuote calcTenor({
  required int principal,
  required int tenor,
  double? monthlyRatePercent,
}) {
  if (tenor <= 0) {
    throw ArgumentError.value(tenor, 'tenor', 'tenor must be positive');
  }
  final base = (principal / tenor).round();
  if (monthlyRatePercent == null) {
    return TenorQuote(
      monthlyAmount: base,
      totalInterest: null,
      totalPayable: principal,
    );
  }
  final monthlyFee = (principal * monthlyRatePercent / 100).round();
  return TenorQuote(
    monthlyAmount: base + monthlyFee,
    totalInterest: monthlyFee * tenor,
    totalPayable: principal + monthlyFee * tenor,
  );
}

/// Parameters for the installment plan auto-created when a new paylater
/// expense is saved from the add sheet, or null when no plan applies.
/// The tenor is never skipped: the default 1x creates a 1-of-1 plan —
/// the "pay in full next month" case — exactly like longer tenors.
/// Never for edits, transfers, income, or non-paylater wallets: those
/// flows have no tenor context and must never spawn plans.
({String name, int totalAmount, int installmentAmount, int totalCount})?
autoPlanParams({
  required bool isNew,
  required String transactionKind,
  required String walletKind,
  required int amount,
  required int tenor,
  required double? monthlyRatePercent,
  required String note,
  String? categoryName,
}) {
  if (!isNew ||
      transactionKind != 'expense' ||
      walletKind != 'paylater' ||
      amount <= 0 ||
      tenor <= 0) {
    return null;
  }
  final quote = calcTenor(
    principal: amount,
    tenor: tenor,
    monthlyRatePercent: monthlyRatePercent,
  );
  final trimmedNote = note.trim();
  final trimmedCategory = categoryName?.trim() ?? '';
  final name = trimmedNote.isNotEmpty
      ? trimmedNote
      : trimmedCategory.isNotEmpty
      ? trimmedCategory
      : 'Paylater installment';
  return (
    name: name,
    totalAmount: amount,
    installmentAmount: quote.monthlyAmount,
    totalCount: tenor,
  );
}

/// The plan's full obligation: everything the user committed to pay
/// over the plan's life. [InstallmentPlan.totalAmount] records the
/// purchase principal, but for a plan on a wallet with a monthly rate
/// the quoted monthly amount carries the fee — the obligation is the
/// monthly amount times the count (the quote's total payable). Keying
/// the remaining off the principal instead made rated plans hit zero
/// before their counter finished, so they could never complete.
/// Pure integer rounding residue on an unrated plan is at most
/// `totalCount ~/ 2` (whereas any rated fee adds at least `totalCount`),
/// so differences within `totalCount ~/ 2` stick to `totalAmount`.
int planObligation(InstallmentPlan p) {
  final byInstallments = p.installmentAmount * p.totalCount;
  if (byInstallments > p.totalAmount + (p.totalCount ~/ 2)) {
    return byInstallments;
  }
  return p.totalAmount;
}

/// Remaining balance on an installment plan (never below zero).
int planRemaining(InstallmentPlan p) {
  // A completed plan owes nothing by definition: the counter tracks
  // installments, and the final one settles the exact residue, which
  // paidCount × installmentAmount can't reproduce.
  if (p.paidCount >= p.totalCount) return 0;
  final remaining = planObligation(p) - p.paidCount * p.installmentAmount;
  return remaining < 0 ? 0 : remaining;
}

/// Progress fraction 0..1 for an installment plan.
double planProgress(InstallmentPlan p) {
  if (p.totalCount <= 0) return 0;
  return (p.paidCount / p.totalCount).clamp(0.0, 1.0);
}

/// Whether recording a new expense on a wallet must be blocked by the
/// paylater freeze: frozen + a paylater wallet + a genuinely new expense.
/// Editing an existing record is never blocked.
bool isPaylaterSpendBlocked({
  required bool frozen,
  required String walletKind,
  required bool isNewExpense,
}) => frozen && isNewExpense && walletKind == 'paylater';

/// Whether recording income on a wallet must be blocked: a paylater
/// wallet can never receive income. Income would push its balance
/// positive, which the dashboard reads as "nothing owed", while the
/// wallet card shows money sitting in the account — a contradiction.
/// Paylater bills are paid down via transfers, never topped up.
/// Merchant refunds are the only edge case; they belong in a transfer,
/// not an income row.
bool isIncomeToPaylaterBlocked({
  required String walletKind,
  required String kind,
}) => walletKind == 'paylater' && kind == 'income';

/// Overpay produced by transferring [amount] into a paylater wallet
/// whose current balance is [balance]: the positive part of the
/// resulting balance, or 0 when the wallet still owes (or breaks even).
/// A transfer-in pushes the balance up, so the overpay is simply
/// whatever lands above zero.
int paylaterTransferOverpay(int balance, int amount) {
  final after = balance + amount;
  return after > 0 ? after : 0;
}

/// Amount of one installment payment for [p]: the monthly installment,
/// capped by what the plan still has left. The plan is the authority
/// for its own remaining — never capped by the wallet balance, so a
/// plan whose purchase was never recorded as an expense can still be
/// paid off.
int installmentDueAmount(InstallmentPlan p) {
  final remaining = planRemaining(p);
  // The final installment settles whatever is left, absorbing the
  // rounding residue from dividing the total by the count — without
  // this, a 100.000 / 3 plan ended with Rp 1 still owed forever.
  if (p.paidCount >= p.totalCount - 1) return remaining;
  return p.installmentAmount < remaining ? p.installmentAmount : remaining;
}

/// The single plan a due-card payment should act on: the wallet's only
/// plan that still has an installment to pay. Returns null when there
/// is no such plan — no plans, or several plans (one payment cannot
/// be attributed to one of them). Callers fall back to the full
/// outstanding amount in that case.
InstallmentPlan? singlePayablePlan(List<InstallmentPlan> plans, int walletId) {
  final candidates = plans
      .where(
        (p) =>
            p.walletId == walletId &&
            p.paidCount < p.totalCount &&
            installmentDueAmount(p) > 0,
      )
      .toList();
  return candidates.length == 1 ? candidates.single : null;
}

/// The installments that fall due together on a wallet's next due
/// date: every payable plan whose next installment lands on the
/// earliest such date, with the summed amount. The Next due card
/// pays exactly this group — it used to fall back to the wallet's
/// full outstanding whenever more than one plan existed, claiming
/// money was due that day that wasn't (a later plan's installments,
/// future installments of multi-month plans). Returns null when the
/// wallet has no payable plan, or no due day to anchor dates to —
/// callers then fall back to the full-outstanding bill behavior.
({List<InstallmentPlan> plans, DateTime dueDate, int amount})?
dueInstallmentGroup(List<InstallmentPlan> plans, Wallet wallet) {
  if (wallet.dueDay == null) return null;
  final dated = <(InstallmentPlan, DateTime)>[];
  for (final p in plans) {
    if (p.walletId != wallet.id) continue;
    if (p.paidCount >= p.totalCount) continue;
    if (installmentDueAmount(p) <= 0) continue;
    final d = nextInstallmentDueDate(
      p,
      wallet.dueDay,
      walletStatementDay: wallet.statementDay,
    );
    if (d == null) continue;
    dated.add((p, d));
  }
  if (dated.isEmpty) return null;
  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  var earliest = dated.first.$2;
  for (final e in dated) {
    if (e.$2.isBefore(earliest)) earliest = e.$2;
  }
  final group = [
    for (final e in dated)
      if (sameDay(e.$2, earliest)) e.$1,
  ];
  return (
    plans: group,
    dueDate: earliest,
    amount: group.fold(0, (sum, p) => sum + installmentDueAmount(p)),
  );
}

/// Due date of a plan's next unpaid installment. Returns null for
/// complete plans. A date in the past means that installment is
/// overdue; it is shown as-is rather than rolled forward, so the
/// schedule never mislabels which installment is due.
///
/// With the wallet's statement day AND due day set, installments
/// follow the provider's billing cycle: the first is billed on the
/// statement whose cycle contains the purchase ([statementDateFor]),
/// each following one a statement later, and each is due on its
/// statement's due date ([dueDateForStatement]). So a purchase made
/// after the statement day waits for the next statement instead of
/// coming due a month early.
///
/// Without a statement day, the legacy anchoring applies: the
/// wallet's due day in the (paidCount + 1)-th month after the plan's
/// creation month — the first installment falls due the month after
/// creation, each following one a month later. When the wallet has
/// no due day either, the plan's creation day is used instead. Days
/// past a short month's end clamp to its last day, same as
/// [nextDueDate].
DateTime? nextInstallmentDueDate(
  InstallmentPlan plan,
  int? walletDueDay, {
  int? walletStatementDay,
}) {
  if (plan.paidCount >= plan.totalCount) return null;
  if (walletStatementDay != null && walletDueDay != null) {
    final first = statementDateFor(
      purchaseDate: plan.createdAt,
      statementDay: walletStatementDay,
    );
    final lastDay = DateTime(
      first.year,
      first.month + plan.paidCount + 1,
      0,
    ).day;
    final statement = DateTime(
      first.year,
      first.month + plan.paidCount,
      walletStatementDay.clamp(1, lastDay),
    );
    return dueDateForStatement(statementDate: statement, dueDay: walletDueDay);
  }
  final day = walletDueDay ?? plan.createdAt.day;
  final year = plan.createdAt.year;
  final month = plan.createdAt.month + plan.paidCount + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day.clamp(1, lastDay));
}

/// Display label for a paylater wallet's balance: the owed amount as a
/// positive figure when money is owed, "Overpaid Rp X" when the balance
/// went positive, "Rp 0" when settled. Never the raw signed balance
/// presented as if it were money owned.
String paylaterBalanceLabel(Wallet w) {
  if (w.balance < 0) return formatMoney(-w.balance);
  if (w.balance > 0) {
    return localizedOrFallback(
      (l) => l.paylaterOverpaid(formatMoney(w.balance)),
      'Overpaid ${formatMoney(w.balance)}',
    );
  }
  return formatMoney(0);
}

/// Wallets shown in the Wallets screen stack: paylater wallets live in
/// the paylater dashboard only, never in the stack.
List<Wallet> stackWallets(List<Wallet> wallets) =>
    wallets.where((w) => w.kind != 'paylater').toList();
