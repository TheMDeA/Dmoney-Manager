import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/utils/paylater.dart';
import 'package:dmoney_manager/data/database/app_database.dart';

/// Paylater feature: liabilities stay out of asset totals, installment
/// plans track progress, the tenor quote never invents a rate, and the
/// freeze gate only blocks genuinely new paylater expenses.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
  });

  tearDown(() => db.close());

  Future<int> makeWallet(
    int accountId,
    String name,
    String kind, {
    int initialAmount = 0,
    int? creditLimit,
    int? dueDay,
    double? rate,
  }) =>
      db.createWallet(
        accountId: accountId,
        name: name,
        kind: kind,
        initialAmount: initialAmount,
        creditLimit: creditLimit,
        dueDay: dueDay,
        interestRateMonthly: rate,
      );

  Future<int> makeAccount() => db.addAccount(
        AccountsCompanion.insert(
          name: 'Personal',
          kind: 'personal',
          colorHex: const Value('#FF0000'),
        ),
      );

  group('combined balance', () {
    test('excludes paylater wallets but still includes credit wallets',
        () async {
      final account = await makeAccount();
      await makeWallet(account, 'Bank', 'bank', initialAmount: 100000);
      // Owed: stored negative, like every other wallet's balance math.
      await makeWallet(account, 'PayLater', 'paylater',
          initialAmount: -50000);
      await makeWallet(account, 'Card', 'credit', initialAmount: -20000);
      final wallets =
          await (db.select(db.wallets)).get();
      expect(combinedBalance(wallets), 80000);
      expect(paylaterWallets(wallets).map((w) => w.name), ['PayLater']);
      expect(totalPaylaterOutstanding(wallets), 50000);
    });

    test('positive paylater balance counts as zero outstanding', () {
      expect(outstandingFromBalance(1000), 0);
      expect(outstandingFromBalance(0), 0);
      expect(outstandingFromBalance(-670443), 670443);
    });
  });

  group('due dates', () {
    test('next due date skips to next month once the day has passed', () {
      expect(
        nextDueDate(dueDay: 15, from: DateTime(2026, 10, 26)),
        DateTime(2026, 11, 15),
      );
      expect(
        nextDueDate(dueDay: 28, from: DateTime(2026, 10, 26)),
        DateTime(2026, 10, 28),
      );
      // Due today counts as due today, not next month.
      expect(
        nextDueDate(dueDay: 26, from: DateTime(2026, 10, 26)),
        DateTime(2026, 10, 26),
      );
    });

    test('day 31 clamps to the last day of short months', () {
      expect(
        nextDueDate(dueDay: 31, from: DateTime(2026, 2, 15)),
        DateTime(2026, 2, 28),
      );
    });

    test('next due picks the earliest due wallet with money owed', () async {
      final account = await makeAccount();
      await makeWallet(account, 'Later', 'paylater',
          initialAmount: -10000, dueDay: 20);
      await makeWallet(account, 'Sooner', 'paylater',
          initialAmount: -20000, dueDay: 5);
      // No due day set: never eligible, however much is owed.
      await makeWallet(account, 'NoDay', 'paylater', initialAmount: -99999);
      // Nothing owed: never eligible, however soon the day.
      await makeWallet(account, 'PaidOff', 'paylater',
          initialAmount: 0, dueDay: 1);
      final wallets = await (db.select(db.wallets)).get();
      final next = nextPaylaterDue(wallets, DateTime(2026, 10, 26));
      expect(next, isNotNull);
      expect(next!.wallet.name, 'Sooner');
      expect(next.dueDate, DateTime(2026, 11, 5));
    });

    test('due this cycle only counts wallets due in the current month',
        () async {
      final account = await makeAccount();
      await makeWallet(account, 'ThisMonth', 'paylater',
          initialAmount: -30000, dueDay: 28);
      await makeWallet(account, 'NextMonth', 'paylater',
          initialAmount: -70000, dueDay: 5);
      final wallets = await (db.select(db.wallets)).get();
      expect(dueThisCycle(wallets, DateTime(2026, 10, 26)), 30000);
    });
  });

  group('installment plans', () {
    test('progress and remaining advance one installment at a time',
        () async {
      final account = await makeAccount();
      final walletId = await makeWallet(account, 'PayLater', 'paylater');
      final planId = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Phone',
        totalAmount: 1200000,
        installmentAmount: 400000,
        totalCount: 3,
      );
      Future<InstallmentPlan> fetch() =>
          (db.select(db.installmentPlans)
                ..where((p) => p.id.equals(planId)))
              .getSingle();

      var plan = await fetch();
      expect(planRemaining(plan), 1200000);
      expect(planProgress(plan), 0);

      await db.markInstallmentPaid(planId);
      plan = await fetch();
      expect(plan.paidCount, 1);
      expect(planRemaining(plan), 800000);
      expect(planProgress(plan), closeTo(1 / 3, 0.001));

      // Paying past the end caps at totalCount, never below zero left.
      await db.markInstallmentPaid(planId);
      await db.markInstallmentPaid(planId);
      await db.markInstallmentPaid(planId);
      plan = await fetch();
      expect(plan.paidCount, 3);
      expect(planRemaining(plan), 0);
      expect(planProgress(plan), 1);
    });
  });

  group('tenor calculator', () {
    test('flat monthly fee on the full principal', () {
      final quote =
          calcTenor(principal: 1200000, tenor: 3, monthlyRatePercent: 2.5);
      expect(quote.monthlyAmount, 430000);
      expect(quote.totalInterest, 90000);
      expect(quote.totalPayable, 1290000);
    });

    test('single payment still carries one month of fee', () {
      final quote =
          calcTenor(principal: 100000, tenor: 1, monthlyRatePercent: 2.0);
      expect(quote.monthlyAmount, 102000);
      expect(quote.totalInterest, 2000);
    });

    test('unset rate shows the plain split and never invents interest',
        () {
      final quote = calcTenor(principal: 1200000, tenor: 3);
      expect(quote.monthlyAmount, 400000);
      expect(quote.totalInterest, isNull);
      expect(quote.totalPayable, 1200000);
    });
  });

  group('freeze gate', () {
    test('blocks only new expenses on paylater wallets while frozen', () {
      expect(
        isPaylaterSpendBlocked(
          frozen: true,
          walletKind: 'paylater',
          isNewExpense: true,
        ),
        isTrue,
      );
      expect(
        isPaylaterSpendBlocked(
          frozen: true,
          walletKind: 'paylater',
          isNewExpense: false,
        ),
        isFalse,
      );
      expect(
        isPaylaterSpendBlocked(
          frozen: true,
          walletKind: 'bank',
          isNewExpense: true,
        ),
        isFalse,
      );
      expect(
        isPaylaterSpendBlocked(
          frozen: false,
          walletKind: 'paylater',
          isNewExpense: true,
        ),
        isFalse,
      );
    });

    test('freeze preference round-trips and defaults to off', () async {
      expect(AppPrefs.paylaterFrozen, isFalse);
      await AppPrefs.setPaylaterFrozen(true);
      expect(AppPrefs.paylaterFrozen, isTrue);
      await AppPrefs.setPaylaterFrozen(false);
      expect(AppPrefs.paylaterFrozen, isFalse);
    });
  });

  group('paylater wallet fields', () {
    test('limit, due day and rate round-trip through create and edit',
        () async {
      final account = await makeAccount();
      final id = await makeWallet(
        account,
        'PayLater',
        'paylater',
        initialAmount: -670443,
        creditLimit: 2000000,
        dueDay: 5,
        rate: 2.5,
      );
      var wallet = await db.getWalletById(id);
      expect(wallet?.creditLimit, 2000000);
      expect(wallet?.dueDay, 5);
      expect(wallet?.interestRateMonthly, 2.5);
      expect(paylaterOutstanding(wallet!), 670443);

      await db.updateWallet(
        id: id,
        name: 'PayLater',
        kind: 'paylater',
        creditLimit: const Value(3000000),
        statementDay: const Value(20),
        dueDay: const Value(10),
        interestRateMonthly: const Value(null),
      );
      wallet = await db.getWalletById(id);
      expect(wallet?.creditLimit, 3000000);
      expect(wallet?.statementDay, 20);
      expect(wallet?.dueDay, 10);
      expect(wallet?.interestRateMonthly, isNull);
    });
  });

  group('plan completion and sorting', () {
    test('isPlanComplete returns true when paidCount reaches totalCount',
        () async {
      final account = await makeAccount();
      final walletId = await makeWallet(account, 'PayLater', 'paylater');
      final activeId = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Active',
        totalAmount: 200000,
        installmentAmount: 100000,
        totalCount: 2,
      );
      final doneId = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Done',
        totalAmount: 100000,
        installmentAmount: 100000,
        totalCount: 1,
      );
      await db.markInstallmentPaid(doneId);

      final plans = await db.plansForWallet(walletId);
      final active = plans.singleWhere((p) => p.id == activeId);
      final done = plans.singleWhere((p) => p.id == doneId);

      expect(isPlanComplete(active), isFalse);
      expect(isPlanComplete(done), isTrue);
      // Edge guard: paidCount > totalCount is still considered complete.
      expect(isPlanComplete(done.copyWith(paidCount: 2)), isTrue);
    });

    test(
        'sortActivePlans orders soonest due date first, respects statementDay, and does not mutate input',
        () async {
      final account = await makeAccount();
      // Wallet A: dueDay 11, no statementDay -> Nov 20 plan due Dec 11.
      final walletAId =
          await makeWallet(account, 'ShopeePayLater', 'paylater', dueDay: 11);
      // Wallet B: statementDay 20, dueDay 2:
      // - purchase Nov 25 (after statementDay 20) bills Dec 20 -> due Jan 2
      // - purchase Nov 10 (before statementDay 20) bills Nov 20 -> due Dec 2
      final walletBId = await db.createWallet(
        accountId: account,
        name: 'Tiktok Paylater',
        kind: 'paylater',
        statementDay: 20,
        dueDay: 2,
      );

      final dec11Id = await db.addInstallmentPlan(
        walletId: walletAId,
        name: 'Due Dec 11',
        totalAmount: 300000,
        installmentAmount: 100000,
        totalCount: 3,
        createdAt: DateTime(2026, 11, 20),
      );
      final jan2NewerId = await db.addInstallmentPlan(
        walletId: walletBId,
        name: 'Due Jan 2 newer',
        totalAmount: 300000,
        installmentAmount: 100000,
        totalCount: 3,
        createdAt: DateTime(2026, 11, 25),
      );
      final dec2Id = await db.addInstallmentPlan(
        walletId: walletBId,
        name: 'Due Dec 2',
        totalAmount: 300000,
        installmentAmount: 100000,
        totalCount: 3,
        createdAt: DateTime(2026, 11, 10),
      );
      // Same Dec 11 due date as dec11Id, created slightly newer -> tie-break first.
      final dec11NewerTieId = await db.addInstallmentPlan(
        walletId: walletAId,
        name: 'Due Dec 11 newer tie',
        totalAmount: 200000,
        installmentAmount: 100000,
        totalCount: 2,
        createdAt: DateTime(2026, 11, 22),
      );

      final wallets = await db.select(db.wallets).get();
      final walletsById = {for (final w in wallets) w.id: w};
      final plans = await (db.select(db.installmentPlans)).get();
      final input = [
        plans.singleWhere((p) => p.id == jan2NewerId),
        plans.singleWhere((p) => p.id == dec11Id),
        plans.singleWhere((p) => p.id == dec11NewerTieId),
        plans.singleWhere((p) => p.id == dec2Id),
      ];
      final originalOrder = input.map((p) => p.id).toList();

      final sorted = sortActivePlans(input, walletsById);

      expect(
        sorted.map((p) => p.id).toList(),
        [dec2Id, dec11NewerTieId, dec11Id, jan2NewerId],
      );
      expect(input.map((p) => p.id).toList(), originalOrder);
    });

    test('sortCompletedPlans orders newest creation date first', () async {
      final account = await makeAccount();
      final walletId = await makeWallet(account, 'PayLater', 'paylater');
      final olderId = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Older',
        totalAmount: 100000,
        installmentAmount: 100000,
        totalCount: 1,
        createdAt: DateTime(2026, 10, 1),
      );
      final newerId = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Newer',
        totalAmount: 200000,
        installmentAmount: 200000,
        totalCount: 1,
        createdAt: DateTime(2026, 11, 15),
      );
      final middleId = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Middle',
        totalAmount: 150000,
        installmentAmount: 150000,
        totalCount: 1,
        createdAt: DateTime(2026, 11, 1),
      );
      for (final id in [olderId, newerId, middleId]) {
        await db.markInstallmentPaid(id);
      }

      final plans = await db.plansForWallet(walletId);
      final input = [
        plans.singleWhere((p) => p.id == olderId),
        plans.singleWhere((p) => p.id == middleId),
        plans.singleWhere((p) => p.id == newerId),
      ];

      final sorted = sortCompletedPlans(input);
      expect(sorted.map((p) => p.id).toList(), [newerId, middleId, olderId]);
    });
  });

  group('due urgency, schedules, forecast, and custom monthly helpers', () {
    test('classifyDueDate distinguishes overdue, dueToday, dueSoon, upcoming',
        () {
      final now = DateTime(2026, 12, 12, 14, 30);
      expect(classifyDueDate(DateTime(2026, 12, 11), now), DueUrgency.overdue);
      expect(classifyDueDate(DateTime(2026, 12, 12, 8), now), DueUrgency.dueToday);
      expect(classifyDueDate(DateTime(2026, 12, 13), now), DueUrgency.dueSoon);
      expect(classifyDueDate(DateTime(2026, 12, 15), now), DueUrgency.dueSoon);
      expect(classifyDueDate(DateTime(2026, 12, 16), now), DueUrgency.upcoming);
    });

    test('installmentDueDateAt, installmentAmountAt, multiInstallmentAmount',
        () async {
      final account = await makeAccount();
      final walletId = await db.createWallet(
        accountId: account,
        name: 'SPayLater',
        kind: 'paylater',
        statementDay: 1,
        dueDay: 11,
      );
      final planId = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Rounding Plan',
        totalAmount: 100000,
        installmentAmount: 33333,
        totalCount: 3,
        createdAt: DateTime(2026, 11, 20),
      );
      final plan = (await db.plansForWallet(walletId)).singleWhere(
        (p) => p.id == planId,
      );

      expect(installmentDueDateAt(plan, -1, 11, walletStatementDay: 1), isNull);
      expect(installmentDueDateAt(plan, 3, 11, walletStatementDay: 1), isNull);
      // Nov 20 after Dec 1 statement -> Dec 1 statement due Dec 11, then Jan 11, Feb 11.
      expect(
        installmentDueDateAt(plan, 0, 11, walletStatementDay: 1),
        DateTime(2026, 12, 11),
      );
      expect(
        installmentDueDateAt(plan, 1, 11, walletStatementDay: 1),
        DateTime(2027, 1, 11),
      );
      expect(
        installmentDueDateAt(plan, 2, 11, walletStatementDay: 1),
        DateTime(2027, 2, 11),
      );
      expect(
        nextInstallmentDueDate(plan, 11, walletStatementDay: 1),
        DateTime(2026, 12, 11),
      );

      // Final installment absorbs the Rp 1 rounding residue.
      expect(installmentAmountAt(plan, 0), 33333);
      expect(installmentAmountAt(plan, 1), 33333);
      expect(installmentAmountAt(plan, 2), 33334);
      expect(installmentAmountAt(plan, 3), 0);
      expect(multiInstallmentAmount(plan, 2), 66666);
      expect(multiInstallmentAmount(plan, 3), 100000);
      expect(multiInstallmentAmount(plan, 10), 100000);
    });

    test('buildUpcomingBillsForecast groups overdue and sums future months',
        () async {
      final account = await makeAccount();
      final shopeeId = await makeWallet(account, 'Shopee', 'paylater', dueDay: 11);
      final tiktokId = await makeWallet(account, 'Tiktok', 'paylater', dueDay: 2);

      // Overdue in Dec 2026 + upcoming Jan 2027.
      final p1 = await db.addInstallmentPlan(
        walletId: shopeeId,
        name: 'Obat',
        totalAmount: 200000,
        installmentAmount: 100000,
        totalCount: 2,
        createdAt: DateTime(2026, 11, 20),
      );
      // 2x starting Dec 10 -> due Jan 2 & Feb 2.
      final p2 = await db.addInstallmentPlan(
        walletId: tiktokId,
        name: 'Tas',
        totalAmount: 300000,
        installmentAmount: 150000,
        totalCount: 2,
        createdAt: DateTime(2026, 12, 10),
      );
      // Completed plan -> ignored.
      final pDone = await db.addInstallmentPlan(
        walletId: tiktokId,
        name: 'Done',
        totalAmount: 50000,
        installmentAmount: 50000,
        totalCount: 1,
        createdAt: DateTime(2026, 11, 1),
      );
      await db.markInstallmentPaid(pDone);

      final wallets = await db.select(db.wallets).get();
      final walletsById = {for (final w in wallets) w.id: w};
      final plans = [
        await db.getInstallmentPlan(p1),
        await db.getInstallmentPlan(p2),
        await db.getInstallmentPlan(pDone),
      ].whereType<InstallmentPlan>().toList();

      final forecast = buildUpcomingBillsForecast(
        plans,
        walletsById,
        DateTime(2026, 12, 12),
      );
      expect(forecast, hasLength(3));
      expect(forecast[0].isOverdue, isTrue);
      expect(forecast[0].amount, 100000);
      expect(forecast[0].installmentCount, 1);

      expect(forecast[1].isOverdue, isFalse);
      expect(forecast[1].month, DateTime(2027, 1));
      expect(forecast[1].amount, 250000); // 100k Shopee + 150k Tiktok
      expect(forecast[1].installmentCount, 2);

      expect(forecast[2].isOverdue, isFalse);
      expect(forecast[2].month, DateTime(2027, 2));
      expect(forecast[2].amount, 150000);
      expect(forecast[2].installmentCount, 1);
    });

    test('autoPlanParams honors customMonthlyAmount override', () {
      final overridden = autoPlanParams(
        isNew: true,
        transactionKind: 'expense',
        walletKind: 'paylater',
        amount: 300000,
        tenor: 3,
        monthlyRatePercent: 2.0,
        note: 'Phone',
        customMonthlyAmount: 115000,
      );
      expect(overridden, isNotNull);
      expect(overridden!.installmentAmount, 115000);
    });

    test('addPlanWithPurchase stores explicit createdAt on plan and expense',
        () async {
      final account = await makeAccount();
      final walletId = await makeWallet(account, 'PayLater', 'paylater');
      final catId = await db.into(db.categories).insert(
        CategoriesCompanion.insert(name: 'Tech', kind: 'expense'),
      );
      final backdated = DateTime(2026, 10, 15, 9, 30);
      final planId = await db.addPlanWithPurchase(
        walletId: walletId,
        name: 'Backdated',
        totalAmount: 300000,
        installmentAmount: 100000,
        totalCount: 3,
        categoryId: catId,
        createdAt: backdated,
      );

      final plan = await db.getInstallmentPlan(planId);
      expect(plan!.createdAt.year, 2026);
      expect(plan.createdAt.month, 10);
      expect(plan.createdAt.day, 15);

      final txs = await db.planTransactions(planId);
      expect(txs, hasLength(1));
      expect(txs.single.date.year, 2026);
      expect(txs.single.date.month, 10);
      expect(txs.single.date.day, 15);
    });
  });

  group('accuracy fixes', () {
    test('nextPaylaterDue surfaces overdue plans ahead of future wallets',
        () async {
      final account = await makeAccount();
      final overdueId = await makeWallet(
        account,
        'ShopeeOverdue',
        'paylater',
        initialAmount: -150000,
        dueDay: 5,
      );
      final futureId = await makeWallet(
        account,
        'TiktokFuture',
        'paylater',
        initialAmount: -200000,
        dueDay: 28,
      );
      // Settled wallet (balance 0, complete plan) must be ignored.
      final settledId = await makeWallet(
        account,
        'Settled',
        'paylater',
        initialAmount: 0,
        dueDay: 1,
      );
      // Planless wallet owes money with dueDay 10 -> fallback date Nov 10.
      await makeWallet(
        account,
        'Planless',
        'paylater',
        initialAmount: -50000,
        dueDay: 10,
      );

      final overduePlanId = await db.addInstallmentPlan(
        walletId: overdueId,
        name: 'Late Bill',
        totalAmount: 150000,
        installmentAmount: 150000,
        totalCount: 1,
        createdAt: DateTime(2026, 9, 15),
      );
      final futurePlanId = await db.addInstallmentPlan(
        walletId: futureId,
        name: 'Future Bill',
        totalAmount: 200000,
        installmentAmount: 200000,
        totalCount: 1,
        createdAt: DateTime(2026, 9, 20),
      );
      final donePlanId = await db.addInstallmentPlan(
        walletId: settledId,
        name: 'Done Bill',
        totalAmount: 100000,
        installmentAmount: 100000,
        totalCount: 1,
        createdAt: DateTime(2026, 8, 10),
      );
      await db.markInstallmentPaid(donePlanId);

      final wallets = await db.select(db.wallets).get();
      final plans = [
        (await db.getInstallmentPlan(overduePlanId))!,
        (await db.getInstallmentPlan(futurePlanId))!,
        (await db.getInstallmentPlan(donePlanId))!,
      ];

      // On Oct 26, walletNextDueDate for ShopeeOverdue (dueDay 5) would jump
      // to Nov 5 (losing to TiktokFuture's Oct 28). With plans, Oct 5 wins.
      final next = nextPaylaterDue(
        wallets,
        DateTime(2026, 10, 26),
        plans: plans,
      );
      expect(next, isNotNull);
      expect(next!.wallet.name, 'ShopeeOverdue');
      expect(next.dueDate, DateTime(2026, 10, 5));

      // Once the overdue plan is paid off, Planless / TiktokFuture takes over.
      await db.markInstallmentPaid(overduePlanId);
      final plansAfter = [
        (await db.getInstallmentPlan(overduePlanId))!,
        (await db.getInstallmentPlan(futurePlanId))!,
        (await db.getInstallmentPlan(donePlanId))!,
      ];
      final nextAfter = nextPaylaterDue(
        wallets,
        DateTime(2026, 10, 26),
        plans: plansAfter,
      );
      expect(nextAfter!.wallet.name, 'TiktokFuture');
      expect(nextAfter.dueDate, DateTime(2026, 10, 28));
    });

    test('dueThisCycle sums overdue + current month installments only',
        () async {
      final account = await makeAccount();
      final shopeeId = await makeWallet(
        account,
        'Shopee',
        'paylater',
        initialAmount: -900000,
        dueDay: 5,
      );
      final tiktokId = await makeWallet(
        account,
        'Tiktok',
        'paylater',
        initialAmount: -400000,
        dueDay: 28,
      );
      // Planless wallet due Oct 29 -> full outstanding included in Oct cycle.
      await makeWallet(
        account,
        'Planless',
        'paylater',
        initialAmount: -75000,
        dueDay: 29,
      );

      // Shopee plan created Aug 15 (3x @ 300k):
      // #0 -> Sep 5 (prior-month overdue)
      // #1 -> Oct 5 (current-month overdue)
      // #2 -> Nov 5 (next month -> excluded)
      final shopeePlanId = await db.addInstallmentPlan(
        walletId: shopeeId,
        name: 'Phone',
        totalAmount: 900000,
        installmentAmount: 300000,
        totalCount: 3,
        createdAt: DateTime(2026, 8, 15),
      );
      // Tiktok plan created Sep 10 (2x @ 200k):
      // #0 -> Oct 28 (current month upcoming)
      // #1 -> Nov 28 (next month -> excluded)
      final tiktokPlanId = await db.addInstallmentPlan(
        walletId: tiktokId,
        name: 'Shoes',
        totalAmount: 400000,
        installmentAmount: 200000,
        totalCount: 2,
        createdAt: DateTime(2026, 9, 10),
      );

      final wallets = await db.select(db.wallets).get();
      final plans = [
        (await db.getInstallmentPlan(shopeePlanId))!,
        (await db.getInstallmentPlan(tiktokPlanId))!,
      ];

      // Expect: Shopee Sep 5 (300k) + Shopee Oct 5 (300k, counted once!) +
      // Tiktok Oct 28 (200k) + Planless (75k) = 875.000. Future Nov bills excluded.
      expect(
        dueThisCycle(wallets, DateTime(2026, 10, 26), plans: plans),
        875000,
      );
    });

    test('paylaterReminderTarget quotes upcoming cycle bill, not full debt',
        () async {
      final account = await makeAccount();
      final walletId = await makeWallet(
        account,
        'SpayLater',
        'paylater',
        initialAmount: -1200000,
        dueDay: 2,
      );
      await makeWallet(
        account,
        'Planless',
        'paylater',
        initialAmount: -90000,
        dueDay: 25,
      );
      await makeWallet(
        account,
        'NoDueDay',
        'paylater',
        initialAmount: -50000,
      );

      // Two active plans:
      // Plan 1: created Aug 15 (3x @ 150k) -> #0 Sep 2, #1 Oct 2, #2 Nov 2.
      // Plan 2: created Oct 10 (2x @ 200k) -> #0 Nov 2, #1 Dec 2.
      final p1Id = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Gadget',
        totalAmount: 450000,
        installmentAmount: 150000,
        totalCount: 3,
        createdAt: DateTime(2026, 8, 15),
      );
      final p2Id = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Desk',
        totalAmount: 400000,
        installmentAmount: 200000,
        totalCount: 2,
        createdAt: DateTime(2026, 10, 10),
      );

      final wallets = await db.select(db.wallets).get();
      final spay = wallets.firstWhere((w) => w.name == 'SpayLater');
      final planless = wallets.firstWhere((w) => w.name == 'Planless');
      final noDueDay = wallets.firstWhere((w) => w.name == 'NoDueDay');
      final plans = [
        (await db.getInstallmentPlan(p1Id))!,
        (await db.getInstallmentPlan(p2Id))!,
      ];

      // On Oct 20, Plan 1's Sep 2 and Oct 2 are overdue (notification skipped),
      // so the earliest schedulable reminder is Nov 2 summing Plan 1 #2 (150k)
      // + Plan 2 #0 (200k) = 350k — NOT 1.200.000 full wallet balance.
      final target = paylaterReminderTarget(
        spay,
        plans,
        DateTime(2026, 10, 20),
      );
      expect(target, isNotNull);
      expect(target!.dueDate, DateTime(2026, 11, 2));
      expect(target.amount, 350000);

      // 9:00 AM cutoff on due day itself: 08:00 still schedules Nov 2;
      // 10:00 skips Nov 2 and moves to Plan 2's Dec 2 (200k).
      final morning = paylaterReminderTarget(
        spay,
        plans,
        DateTime(2026, 11, 2, 8),
      );
      expect(morning!.dueDate, DateTime(2026, 11, 2));
      expect(morning.amount, 350000);

      final afterMorning = paylaterReminderTarget(
        spay,
        plans,
        DateTime(2026, 11, 2, 10),
      );
      expect(afterMorning!.dueDate, DateTime(2026, 12, 2));
      expect(afterMorning.amount, 200000);

      // After Dec 2 passes (only past-due remains), returns null.
      expect(
        paylaterReminderTarget(spay, plans, DateTime(2026, 12, 3)),
        isNull,
      );

      // Planless wallet falls back to walletNextDueDate + outstanding.
      final planlessTarget = paylaterReminderTarget(
        planless,
        plans,
        DateTime(2026, 10, 20),
      );
      expect(planlessTarget!.dueDate, DateTime(2026, 10, 25));
      expect(planlessTarget.amount, 90000);

      // No due day -> null.
      expect(
        paylaterReminderTarget(noDueDay, plans, DateTime(2026, 10, 20)),
        isNull,
      );
    });

    test('installmentPaymentSplit preserves exact principal and fee sums', () {
      InstallmentPlan makePlan({
        required int totalAmount,
        required int installmentAmount,
        required int totalCount,
      }) =>
          InstallmentPlan(
            id: 1,
            walletId: 1,
            name: 'Item',
            totalAmount: totalAmount,
            installmentAmount: installmentAmount,
            totalCount: totalCount,
            paidCount: 0,
            createdAt: DateTime(2026, 1, 1),
            syncId: 's1',
            updatedAt: DateTime(2026, 1, 1),
          );

      // 1. Unrated non-divisible plan (100k / 3x): 0 fee everywhere.
      final unrated = makePlan(
        totalAmount: 100000,
        installmentAmount: 33333,
        totalCount: 3,
      );
      var pSum = 0;
      var fSum = 0;
      for (var i = 0; i < unrated.totalCount; i++) {
        final s = installmentPaymentSplit(unrated, i);
        expect(s.fee, 0);
        pSum += s.principal;
        fSum += s.fee;
      }
      expect(pSum, 100000);
      expect(fSum, 0);

      // 2. Rated plan (300k @ 2.5%/mo over 3x -> 107.500/mo).
      final ratedEven = makePlan(
        totalAmount: 300000,
        installmentAmount: 107500,
        totalCount: 3,
      );
      pSum = 0;
      fSum = 0;
      for (var i = 0; i < ratedEven.totalCount; i++) {
        final s = installmentPaymentSplit(ratedEven, i);
        expect(s.principal, 100000);
        expect(s.fee, 7500);
        pSum += s.principal;
        fSum += s.fee;
      }
      expect(pSum, 300000);
      expect(fSum, 22500);

      // 3. Rated non-divisible plan (100k @ 2.5%/mo over 3x -> 35.833/mo).
      final ratedOdd = makePlan(
        totalAmount: 100000,
        installmentAmount: 35833,
        totalCount: 3,
      );
      pSum = 0;
      fSum = 0;
      for (var i = 0; i < ratedOdd.totalCount; i++) {
        final s = installmentPaymentSplit(ratedOdd, i);
        expect(s.fee, greaterThanOrEqualTo(0));
        expect(s.principal + s.fee, installmentAmountAt(ratedOdd, i));
        pSum += s.principal;
        fSum += s.fee;
      }
      expect(pSum, 100000);
      expect(fSum, planObligation(ratedOdd) - 100000);

      // 4. Tiny-fee corner case (100 total, 12x @ 9 -> obligation 108).
      final tiny = makePlan(
        totalAmount: 100,
        installmentAmount: 9,
        totalCount: 12,
      );
      pSum = 0;
      fSum = 0;
      for (var i = 0; i < tiny.totalCount; i++) {
        final s = installmentPaymentSplit(tiny, i);
        expect(s.fee, greaterThanOrEqualTo(0));
        expect(s.principal + s.fee, 9);
        pSum += s.principal;
        fSum += s.fee;
      }
      expect(pSum, 100);
      expect(fSum, 8);
    });

    test('paylaterRepayments includes linked installment fee expenses', () {
      const paylaterId = 10;
      const bankId = 1;
      const cashId = 2;
      final now = DateTime(2026, 10, 15);
      final txs = [
        Transaction(
          id: 100,
          walletId: bankId,
          categoryId: 1,
          kind: 'transfer',
          amount: 100000,
          note: 'Installment payment',
          memo: '',
          date: now,
          createdAt: now,
          toWalletId: paylaterId,
          planId: 5,
          syncId: 't1',
          updatedAt: now,
        ),
        // Linked installment fee on bank pointing to transfer 100.
        Transaction(
          id: 101,
          walletId: bankId,
          categoryId: 2,
          kind: 'expense',
          amount: 7500,
          note: 'Installment fee',
          memo: '',
          date: now,
          createdAt: now,
          transferId: 100,
          syncId: 't2',
          updatedAt: now,
        ),
        // Unrelated bank-to-cash transfer + fee must be excluded.
        Transaction(
          id: 200,
          walletId: bankId,
          categoryId: 1,
          kind: 'transfer',
          amount: 50000,
          note: 'ATM',
          memo: '',
          date: now,
          createdAt: now,
          toWalletId: cashId,
          syncId: 't3',
          updatedAt: now,
        ),
        Transaction(
          id: 201,
          walletId: bankId,
          categoryId: 2,
          kind: 'expense',
          amount: 6500,
          note: 'Transfer fee',
          memo: '',
          date: now,
          createdAt: now,
          transferId: 200,
          syncId: 't4',
          updatedAt: now,
        ),
      ];
      expect(paylaterRepayments(txs, {paylaterId}), 107500);
    });
  });
}
