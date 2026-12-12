import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/utils/formatters.dart';
import 'package:dmoney_manager/core/utils/paylater.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/wallets/paylater_dashboard_screen.dart';
import 'package:dmoney_manager/features/wallets/wallets_screen.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    while (true) {
      final ex = tester.takeException();
      if (ex == null) break;
      final s = ex.toString();
      if (s.contains('Multiple exceptions')) continue;
      expect(
        s,
        contains('ListTile'),
        reason: 'unexpected exception while pumping widget',
      );
    }
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<AppDatabase> openTestDb(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
    await initializeDateFormatting();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    return db;
  }

  Future<void> pumpWidgetScreen(
    WidgetTester tester,
    AppDatabase db,
    Widget home,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets(
    'dashboard surfaces overdue plans in Next due and scopes Due this cycle',
    (tester) async {
      final db = await openTestDb(tester);
      final now = DateTime.now();

      final shopeeId = await db.createWallet(
        accountId: 1,
        name: 'Shopeepaylater',
        kind: 'paylater',
        dueDay: 1,
      );
      final tiktokId = await db.createWallet(
        accountId: 1,
        name: 'Tiktok Paylater',
        kind: 'paylater',
        dueDay: 28,
      );
      final catId = await db
          .into(db.categories)
          .insert(CategoriesCompanion.insert(name: 'Shopping', kind: 'expense'));

      // Created 2 months ago -> #0 due month-1 day 1 (always overdue),
      // #1 due current month day 1, #2 due month+1 day 1 (future).
      await db.addPlanWithPurchase(
        walletId: shopeeId,
        name: 'Overdue Split',
        totalAmount: 450000,
        installmentAmount: 150000,
        totalCount: 3,
        categoryId: catId,
        createdAt: DateTime(now.year, now.month - 2, 15),
      );

      // Created last month -> #0 due current month day 28 (always in cycle),
      // #1 due month+1 day 28 (future, excluded from Due this cycle).
      await db.addPlanWithPurchase(
        walletId: tiktokId,
        name: 'Cycle Item',
        totalAmount: 400000,
        installmentAmount: 200000,
        totalCount: 2,
        categoryId: catId,
        createdAt: DateTime(now.year, now.month - 1, 10),
      );

      final wallets = await db.select(db.wallets).get();
      final plans = await db.select(db.installmentPlans).get();
      final expectedCycle = dueThisCycle(wallets, now, plans: plans);
      final totalOutstanding = totalPaylaterOutstanding(wallets);
      expect(totalOutstanding, 850000);
      expect(expectedCycle, 500000);
      expect(expectedCycle, lessThan(totalOutstanding));

      await pumpWidgetScreen(tester, db, const PaylaterDashboardScreen());

      // Hero card displays total outstanding and exact cycle due (not 850k).
      expect(find.text(formatMoney(totalOutstanding)), findsOneWidget);
      expect(find.text(formatMoney(expectedCycle)), findsOneWidget);

      // Next due card highlights Shopeepaylater's overdue installment.
      final overdueDue = DateTime(now.year, now.month - 1, 1);
      expect(
        find.textContaining(
          '${formatMoney(150000)} · due ${formatDate(overdueDue)}',
        ),
        findsOneWidget,
      );
      expect(find.text('Overdue'), findsWidgets);
      expect(find.text('Pay installment'), findsWidgets);

      await teardown(tester);
    },
  );

  testWidgets(
    'WalletsScreen summary card surfaces overdue plan ahead of future wallet',
    (tester) async {
      final db = await openTestDb(tester);
      final now = DateTime.now();

      final shopeeId = await db.createWallet(
        accountId: 1,
        name: 'Shopeepaylater',
        kind: 'paylater',
        dueDay: 1,
      );
      final tiktokId = await db.createWallet(
        accountId: 1,
        name: 'Tiktok Paylater',
        kind: 'paylater',
        dueDay: 28,
      );
      await db.createWallet(
        accountId: 1,
        name: 'Bank',
        kind: 'bank',
        initialAmount: 1000000,
      );
      final catId = await db
          .into(db.categories)
          .insert(CategoriesCompanion.insert(name: 'Shopping', kind: 'expense'));

      // Always overdue (due month - 1 day 1).
      await db.addPlanWithPurchase(
        walletId: shopeeId,
        name: 'Overdue Gadget',
        totalAmount: 150000,
        installmentAmount: 150000,
        totalCount: 1,
        categoryId: catId,
        createdAt: DateTime(now.year, now.month - 2, 15),
      );
      // Always future (due month + 1 day 28).
      await db.addPlanWithPurchase(
        walletId: tiktokId,
        name: 'Future Shoes',
        totalAmount: 200000,
        installmentAmount: 200000,
        totalCount: 1,
        categoryId: catId,
        createdAt: DateTime(now.year, now.month, 10),
      );

      await pumpWidgetScreen(tester, db, const WalletsScreen());

      final overdueDate = formatDate(DateTime(now.year, now.month - 1, 1));
      expect(
        find.textContaining(
          'Next due: Shopeepaylater · $overdueDate · Rp 150.000',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Tiktok Paylater'), findsNothing);

      await teardown(tester);
    },
  );

  testWidgets(
    'paying off a rated plan splits principal and fee without overpaying balance',
    (tester) async {
      final db = await openTestDb(tester);
      final now = DateTime.now();
      final shopeeId = await db.createWallet(
        accountId: 1,
        name: 'Shopeepaylater',
        kind: 'paylater',
        dueDay: 15,
        interestRateMonthly: 2.5,
      );
      final bankId = await db.createWallet(
        accountId: 1,
        name: 'Bank',
        kind: 'bank',
        initialAmount: 1000000,
      );
      final catId = await db
          .into(db.categories)
          .insert(CategoriesCompanion.insert(name: 'Shopping', kind: 'expense'));

      // 300k principal @ 2.5%/mo over 3x -> 107.500/mo (100k principal + 7.5k fee).
      final planId = await db.addPlanWithPurchase(
        walletId: shopeeId,
        name: 'Headphones',
        totalAmount: 300000,
        installmentAmount: 107500,
        totalCount: 3,
        categoryId: catId,
      );

      await pumpWidgetScreen(tester, db, const PaylaterDashboardScreen());

      // Pay installment #1 from the Next due card.
      final nextDueBtn = find.widgetWithText(FilledButton, 'Pay installment');
      await tester.tap(nextDueBtn);
      await settle(tester);
      await tester.tap(find.text('Bank').last);
      await settle(tester);

      var shopee = await tester.runAsync(() => db.getWalletById(shopeeId));
      var bank = await tester.runAsync(() => db.getWalletById(bankId));
      expect(shopee!.balance, -200000);
      expect(bank!.balance, 892500);

      // Pay off remaining 2 installments at once via plan card action sheet.
      final cardPayButton = find.widgetWithText(TextButton, 'Pay installment');
      await tester.ensureVisible(cardPayButton);
      await settle(tester);
      await tester.tap(cardPayButton);
      await settle(tester);
      await tester.tap(find.text('Pay off all (2 left)'));
      await settle(tester);
      await tester.tap(find.text('Bank').last);
      await settle(tester);

      shopee = await tester.runAsync(() => db.getWalletById(shopeeId));
      bank = await tester.runAsync(() => db.getWalletById(bankId));
      final plan = await tester.runAsync(() => db.getInstallmentPlan(planId));
      expect(plan!.paidCount, 3);
      // Paylater settles to exact Rp 0 — never positive "Overpaid".
      expect(shopee!.balance, 0);
      expect(paylaterBalanceLabel(shopee), 'Rp 0');
      expect(find.textContaining('Overpaid'), findsNothing);
      // Bank paid exact total obligation: 322.500.
      expect(bank!.balance, 677500);

      // Verify ledger structure: 3 transfers of 100k + 3 linked Paylater fee rows of 7.5k.
      final allTxs = await tester.runAsync(() => db.select(db.transactions).get());
      final transfers = allTxs!
          .where((t) => t.kind == 'transfer' && t.planId == planId)
          .toList();
      final fees = allTxs
          .where((t) => t.kind == 'expense' && t.transferId != null)
          .toList();
      expect(transfers, hasLength(3));
      expect(transfers.every((t) => t.amount == 100000), isTrue);
      expect(fees, hasLength(3));
      final transferIds = transfers.map((t) => t.id).toSet();
      expect(fees.every((f) => f.amount == 7500), isTrue);
      expect(fees.every((f) => transferIds.contains(f.transferId)), isTrue);
      expect(
        fees.every((f) => f.note == 'Installment fee: Headphones'),
        isTrue,
      );

      final feeCatId = await tester.runAsync(() => db.paylaterFeeCategoryId);
      expect(fees.every((f) => f.categoryId == feeCatId), isTrue);

      // Cash-basis stats report exact 322.500 expense (no double counting).
      final monthStart = DateTime(now.year, now.month, 1);
      final monthEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
      final cashKinds = await tester.runAsync(
        () => db.watchCashKindTotals(monthStart, monthEnd).first,
      );
      final expenseTotal = cashKinds!
          .where((k) => k.kind == 'expense')
          .fold(0, (s, k) => s + k.total);
      expect(expenseTotal, 322500);

      final catTotals = await tester.runAsync(
        () => db.watchCashCategoryExpenseTotals(monthStart, monthEnd).first,
      );
      final catMap = {for (final r in catTotals!) r.categoryId: r.total};
      expect(catMap, {catId: 300000, feeCatId!: 22500});

      // Repayments metric includes linked installment fees.
      expect(paylaterRepayments(allTxs, {shopeeId}), 322500);

      // Derived reconciliation agrees completely.
      final rec = await tester.runAsync(() => db.reconcileDerivedState());
      expect(rec!.walletsChanged, 0);
      expect(rec.plansChanged, 0);

      // Deleting the plan reverses purchase, principal transfers, and linked fees.
      await tester.runAsync(() => db.deleteInstallmentPlan(planId));
      shopee = await tester.runAsync(() => db.getWalletById(shopeeId));
      bank = await tester.runAsync(() => db.getWalletById(bankId));
      expect(shopee!.balance, 0);
      expect(bank!.balance, 1000000);
      final remainingTxs =
          await tester.runAsync(() => db.select(db.transactions).get());
      expect(remainingTxs, isEmpty);

      await teardown(tester);
    },
  );

  testWidgets(
    'paying multiple rated plans together splits principal and fees per plan',
    (tester) async {
      final db = await openTestDb(tester);
      final now = DateTime.now();
      final shopeeId = await db.createWallet(
        accountId: 1,
        name: 'Shopeepaylater',
        kind: 'paylater',
        dueDay: 15,
        interestRateMonthly: 2.5,
      );
      final bankId = await db.createWallet(
        accountId: 1,
        name: 'Bank',
        kind: 'bank',
        initialAmount: 1000000,
      );
      final catId = await db
          .into(db.categories)
          .insert(CategoriesCompanion.insert(name: 'Shopping', kind: 'expense'));

      final sameCreated = DateTime(now.year, now.month, 5);
      final p1Id = await db.addPlanWithPurchase(
        walletId: shopeeId,
        name: 'Keyboard',
        totalAmount: 300000,
        installmentAmount: 107500,
        totalCount: 3,
        categoryId: catId,
        createdAt: sameCreated,
      );
      final p2Id = await db.addPlanWithPurchase(
        walletId: shopeeId,
        name: 'Mouse',
        totalAmount: 200000,
        installmentAmount: 105000,
        totalCount: 2,
        categoryId: catId,
        createdAt: sameCreated,
      );

      await pumpWidgetScreen(tester, db, const PaylaterDashboardScreen());

      await tester.tap(find.widgetWithText(FilledButton, 'Pay installments'));
      await settle(tester);
      await tester.tap(find.text('Bank').last);
      await settle(tester);

      final shopee = await tester.runAsync(() => db.getWalletById(shopeeId));
      final bank = await tester.runAsync(() => db.getWalletById(bankId));
      final p1 = await tester.runAsync(() => db.getInstallmentPlan(p1Id));
      final p2 = await tester.runAsync(() => db.getInstallmentPlan(p2Id));
      expect(p1!.paidCount, 1);
      expect(p2!.paidCount, 1);
      // Principal paid = 100k + 100k = 200k; remaining debt = -300k.
      expect(shopee!.balance, -300000);
      // Bank paid 107.5k + 105k = 212.5k.
      expect(bank!.balance, 1000000 - 212500);

      final allTxs = await tester.runAsync(() => db.select(db.transactions).get());
      final fees = allTxs!
          .where((t) => t.kind == 'expense' && t.transferId != null)
          .toList();
      expect(fees.map((f) => f.amount).toList()..sort(), [5000, 7500]);

      final rec = await tester.runAsync(() => db.reconcileDerivedState());
      expect(rec!.walletsChanged, 0);
      expect(rec.plansChanged, 0);

      await teardown(tester);
    },
  );
}
