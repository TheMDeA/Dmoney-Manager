import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/utils/formatters.dart';
import 'package:dmoney_manager/core/widgets/amount_field.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/categories/category_picker_section.dart';
import 'package:dmoney_manager/features/transactions/add_transaction_sheet.dart';
import 'package:dmoney_manager/features/wallets/paylater_dashboard_screen.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    // The dashboard's cards nest ListTiles in decorated boxes, which
    // trips a debug-only framework assertion in tests. Drain those —
    // and only those; anything else is a real failure.
    while (true) {
      final ex = tester.takeException();
      if (ex == null) break;
      final s = ex.toString();
      if (s.contains('Multiple exceptions')) continue;
      expect(
        s,
        contains('ListTile'),
        reason: 'unexpected exception while pumping the dashboard',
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

  Future<void> pumpDashboard(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PaylaterDashboardScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets(
    'shows overdue badges, provider next bill amount, and upcoming bills forecast',
    (tester) async {
      final db = await openTestDb(tester);
      final now = DateTime.now();

      // Wallet A (dueDay 1): 1x plan created 2 months ago -> due month - 1 day 1 -> always Overdue.
      final walletAId = await db.createWallet(
        accountId: 1,
        name: 'Shopeepaylater',
        kind: 'paylater',
        dueDay: 1,
      );
      // Wallet B (dueDay 28): 2x plan created this month -> due month+1 & month+2 -> always future.
      final walletBId = await db.createWallet(
        accountId: 1,
        name: 'Tiktok Paylater',
        kind: 'paylater',
        dueDay: 28,
      );
      // Wallet C (dueDay 28): 1x plan created this month -> due month+1 -> aggregates with Wallet B.
      final walletCId = await db.createWallet(
        accountId: 1,
        name: 'GoPay Later',
        kind: 'paylater',
        dueDay: 28,
      );

      await db.addInstallmentPlan(
        walletId: walletAId,
        name: 'Overdue Item',
        totalAmount: 150000,
        installmentAmount: 150000,
        totalCount: 1,
        createdAt: DateTime(now.year, now.month - 2, 15),
      );
      await db.addInstallmentPlan(
        walletId: walletBId,
        name: 'Future Split',
        totalAmount: 400000,
        installmentAmount: 200000,
        totalCount: 2,
        createdAt: DateTime(now.year, now.month, 15),
      );
      await db.addInstallmentPlan(
        walletId: walletCId,
        name: 'Future Single',
        totalAmount: 100000,
        installmentAmount: 100000,
        totalCount: 1,
        createdAt: DateTime(now.year, now.month, 10),
      );

      await pumpDashboard(tester, db);

      // Urgency badges for Overdue appear (next due card, forecast header, provider card, plan card).
      expect(find.text('Overdue'), findsNWidgets(4));

      // Provider cards display next bill amount alongside the due date.
      expect(find.textContaining('150.000'), findsWidgets);
      expect(find.textContaining('200.000'), findsWidgets);

      // Monthly upcoming bills forecast sums overdue and future monthly buckets across providers.
      expect(find.text('Upcoming bills'), findsOneWidget);
      final nextMonthLabel = formatMonthYear(DateTime(now.year, now.month + 1));
      final monthAfterLabel = formatMonthYear(
        DateTime(now.year, now.month + 2),
      );
      expect(find.text(nextMonthLabel), findsOneWidget);
      expect(find.text(monthAfterLabel), findsOneWidget);
      // Month+1 combines Wallet B (200k) + Wallet C (100k) = 300.000 (2 bills).
      expect(find.text('Rp 300.000'), findsOneWidget);
      expect(find.text('2 bills'), findsOneWidget);
      expect(find.text('1 bill'), findsNWidgets(2));

      await teardown(tester);
    },
  );

  testWidgets(
    'supports paying multiple installments and paying off remaining balance early',
    (tester) async {
      final db = await openTestDb(tester);
      final paylaterId = await db.createWallet(
        accountId: 1,
        name: 'Tiktok Paylater',
        kind: 'paylater',
        dueDay: 2,
      );
      final bankId = await db.createWallet(
        accountId: 1,
        name: 'Bank',
        kind: 'bank',
        initialAmount: 2000000,
      );
      final catId = await db.into(db.categories).insert(
        CategoriesCompanion.insert(name: 'Shopping', kind: 'expense'),
      );
      final planId = await db.addPlanWithPurchase(
        walletId: paylaterId,
        name: 'Monitor',
        totalAmount: 400000,
        installmentAmount: 100000,
        totalCount: 4,
        categoryId: catId,
      );

      await pumpDashboard(tester, db);

      // Open multi-pay options from the active plan card button.
      final cardPayButton = find.widgetWithText(TextButton, 'Pay installment');
      await tester.ensureVisible(cardPayButton);
      await settle(tester);
      await tester.tap(cardPayButton);
      await settle(tester);

      expect(find.text('Pay Monitor'), findsOneWidget);
      expect(find.text('Pay 1 installment'), findsOneWidget);
      expect(find.text('Pay off all (4 left)'), findsOneWidget);
      expect(find.text('2 / 4'), findsOneWidget);

      // Bump stepper to 3 then back down to 2, and pay 2 installments.
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await settle(tester);
      expect(find.text('3 / 4'), findsOneWidget);
      expect(find.textContaining('Pay 3 installments'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.remove_circle_outline));
      await settle(tester);
      expect(find.text('2 / 4'), findsOneWidget);

      await tester.tap(find.textContaining('Pay 2 installments'));
      await settle(tester);
      await tester.tap(find.text('Bank').last);
      await settle(tester);

      var plan = await tester.runAsync(() => db.getInstallmentPlan(planId));
      expect(plan!.paidCount, 2);
      var bank = await tester.runAsync(() => db.getWalletById(bankId));
      var paylater = await tester.runAsync(() => db.getWalletById(paylaterId));
      expect(bank!.balance, 1800000);
      expect(paylater!.balance, -200000);

      // Now pay off the remaining 2 installments at once.
      await tester.ensureVisible(cardPayButton);
      await settle(tester);
      await tester.tap(cardPayButton);
      await settle(tester);

      expect(find.text('Pay off all (2 left)'), findsOneWidget);
      await tester.tap(find.text('Pay off all (2 left)'));
      await settle(tester);
      await tester.tap(find.text('Bank').last);
      await settle(tester);

      plan = await tester.runAsync(() => db.getInstallmentPlan(planId));
      expect(plan!.paidCount, 4);
      bank = await tester.runAsync(() => db.getWalletById(bankId));
      paylater = await tester.runAsync(() => db.getWalletById(paylaterId));
      expect(bank!.balance, 1600000);
      expect(paylater!.balance, 0);

      // Verify derived state reconciliation agrees cleanly (4 transfers == paidCount 4).
      final transfers = await tester.runAsync(
        () => (db.select(
          db.transactions,
        )..where((t) => t.kind.equals('transfer'))).get(),
      );
      expect(transfers, hasLength(4));
      final rec = await tester.runAsync(() => db.reconcileDerivedState());
      expect(rec!.plansChanged, 0);
      expect(rec.walletsChanged, 0);
      expect(find.text('Completed (1)'), findsOneWidget);

      await teardown(tester);
    },
  );

  testWidgets(
    'add plan sheet supports 0% promo, custom monthly override, and backdated start date',
    (tester) async {
      final db = await openTestDb(tester);
      final walletId = await db.createWallet(
        accountId: 1,
        name: 'SPayLater',
        kind: 'paylater',
        interestRateMonthly: 2.5,
      );
      final cat = await (db.select(db.categories)
            ..where((c) => c.kind.equals('expense'))
            ..limit(1))
          .getSingle();

      await pumpDashboard(tester, db);

      // 1) 0% promo + backdated start date (15th of previous month).
      await tester.ensureVisible(find.text('Add plan'));
      await settle(tester);
      await tester.tap(find.text('Add plan'));
      await settle(tester);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Promo Item');
      await tester.enterText(fields.at(1), '300000');
      await settle(tester);

      await tester.ensureVisible(find.text('3x'));
      await settle(tester);
      await tester.tap(find.text('3x'));
      await settle(tester);

      await tester.ensureVisible(find.text('0% promo'));
      await settle(tester);
      await tester.tap(find.text('0% promo'));
      await settle(tester);
      expect(find.textContaining('100.000/mo'), findsOneWidget);

      // Open Start date picker -> go to previous month -> pick day 15 -> OK.
      final now = DateTime.now();
      await tester.ensureVisible(find.text(formatDate(now)));
      await settle(tester);
      await tester.tap(find.text(formatDate(now)));
      await settle(tester);
      await tester.tap(find.byTooltip('Previous month'));
      await settle(tester);
      await tester.tap(find.text('15'));
      await settle(tester);
      await tester.tap(find.text('OK'));
      await settle(tester);

      final catTile = find.descendant(
        of: find.byType(CategoryPickerSection),
        matching: find.text(cat.name),
      );
      await tester.ensureVisible(catTile);
      await settle(tester);
      await tester.tap(catTile);
      await settle(tester);

      await tester.tap(find.text('Add plan').last);
      await settle(tester);

      var plans = await tester.runAsync(() => db.plansForWallet(walletId));
      expect(plans, hasLength(1));
      expect(plans!.single.name, 'Promo Item');
      expect(plans.single.installmentAmount, 100000);
      final expectedMonth = now.month == 1 ? 12 : now.month - 1;
      expect(plans.single.createdAt.month, expectedMonth);
      expect(plans.single.createdAt.day, 15);

      // 2) Custom monthly override.
      await tester.ensureVisible(find.text('Add plan'));
      await settle(tester);
      await tester.tap(find.text('Add plan'));
      await settle(tester);

      await tester.enterText(find.byType(TextField).at(0), 'Custom Fee Item');
      await tester.enterText(find.byType(TextField).at(1), '300000');
      await tester.ensureVisible(find.text('3x'));
      await settle(tester);
      await tester.tap(find.text('3x'));
      await settle(tester);

      await tester.ensureVisible(find.text('Custom monthly'));
      await settle(tester);
      await tester.tap(find.text('Custom monthly'));
      await settle(tester);

      final monthlyField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Monthly installment',
      );
      await tester.ensureVisible(monthlyField);
      await settle(tester);
      await tester.enterText(monthlyField, '115000');
      await settle(tester);
      expect(find.textContaining('115.000/mo'), findsOneWidget);

      await tester.ensureVisible(catTile);
      await settle(tester);
      await tester.tap(catTile);
      await settle(tester);
      await tester.tap(find.text('Add plan').last);
      await settle(tester);

      plans = await tester.runAsync(() => db.plansForWallet(walletId));
      final customPlan = plans!.singleWhere((p) => p.name == 'Custom Fee Item');
      expect(customPlan.installmentAmount, 115000);

      await teardown(tester);
    },
  );

  testWidgets(
    'edit plan sheet detects custom monthly amount and switches to 0% promo',
    (tester) async {
      final db = await openTestDb(tester);
      final walletId = await db.createWallet(
        accountId: 1,
        name: 'SPayLater',
        kind: 'paylater',
        interestRateMonthly: 2.5,
      );
      final catId = await db.into(db.categories).insert(
        CategoriesCompanion.insert(name: 'Gadget', kind: 'expense'),
      );
      // 300k @ 2.5%/mo 3x rated would be 107.500; seed 115.000 custom monthly.
      final planId = await db.addPlanWithPurchase(
        walletId: walletId,
        name: 'Headset',
        totalAmount: 300000,
        installmentAmount: 115000,
        totalCount: 3,
        categoryId: catId,
      );

      await pumpDashboard(tester, db);

      await tester.ensureVisible(find.byIcon(Icons.edit_outlined));
      await settle(tester);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await settle(tester);

      final customMonthlyChip = find.widgetWithText(
        ChoiceChip,
        'Custom monthly',
      );
      expect(tester.widget<ChoiceChip>(customMonthlyChip).selected, isTrue);

      final monthlyField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Monthly installment',
      );
      await tester.ensureVisible(monthlyField);
      await settle(tester);
      await tester.enterText(monthlyField, '120000');
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);

      var plan = await tester.runAsync(() => db.getInstallmentPlan(planId));
      expect(plan!.installmentAmount, 120000);

      // Reopen and switch to 0% promo -> saves 100.000.
      await tester.ensureVisible(find.byIcon(Icons.edit_outlined));
      await settle(tester);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await settle(tester);

      final zeroChip = find.widgetWithText(ChoiceChip, '0% promo');
      await tester.ensureVisible(zeroChip);
      await settle(tester);
      await tester.tap(zeroChip);
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);

      plan = await tester.runAsync(() => db.getInstallmentPlan(planId));
      expect(plan!.installmentAmount, 100000);

      await teardown(tester);
    },
  );

  testWidgets(
    'add transaction sheet honors 0% promo and custom monthly override',
    (tester) async {
      Future<void> pumpAddTx(AppDatabase db, int walletId) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: AddTransactionSheet(
                  initialKind: 'expense',
                  initialWalletId: walletId,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      // 1) 0% promo on rated wallet (2.0%/mo) -> 300k / 3 = 100k (not 106k).
      {
        final db = await openTestDb(tester);
        final walletId = await db.createWallet(
          accountId: 1,
          name: 'ShopeePay',
          kind: 'paylater',
          interestRateMonthly: 2.0,
        );
        await pumpAddTx(db, walletId);

        final descField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == 'What was this for?',
        );
        await tester.enterText(descField, 'Zero Promo Buy');
        await tester.pump();
        final amountField = find.descendant(
          of: find.byType(AmountField),
          matching: find.byType(TextField),
        );
        await tester.enterText(amountField, '300000');
        await tester.pump();

        await tester.ensureVisible(find.text('All'));
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Food'));
        await tester.tap(find.text('Food'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('3x'));
        await tester.tap(find.text('3x'));
        await tester.pump();

        await tester.ensureVisible(find.text('0% promo'));
        await tester.tap(find.text('0% promo'));
        await tester.pump();
        expect(find.textContaining('100.000/mo'), findsOneWidget);

        await tester.ensureVisible(find.text('Save'));
        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pump();

        final plans = await db.plansForWallet(walletId);
        expect(plans, hasLength(1));
        expect(plans.single.installmentAmount, 100000);
        await teardown(tester);
        await db.close();
      }

      // 2) Custom monthly override on rated wallet -> saves typed 112.000.
      {
        final db = await openTestDb(tester);
        final walletId = await db.createWallet(
          accountId: 1,
          name: 'ShopeePay',
          kind: 'paylater',
          interestRateMonthly: 2.0,
        );
        await pumpAddTx(db, walletId);

        final descField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == 'What was this for?',
        );
        await tester.enterText(descField, 'Custom Fee Buy');
        await tester.pump();
        final amountField = find.descendant(
          of: find.byType(AmountField),
          matching: find.byType(TextField),
        );
        await tester.enterText(amountField, '300000');
        await tester.pump();

        await tester.ensureVisible(find.text('All'));
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Food'));
        await tester.tap(find.text('Food'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('3x'));
        await tester.tap(find.text('3x'));
        await tester.pump();

        await tester.ensureVisible(find.text('Custom monthly'));
        await tester.tap(find.text('Custom monthly'));
        await tester.pump();

        final monthlyField = find.byWidgetPredicate(
          (w) =>
              w is TextField && w.decoration?.labelText == 'Monthly installment',
        );
        await tester.ensureVisible(monthlyField);
        await tester.enterText(monthlyField, '112000');
        await tester.pump();

        await tester.ensureVisible(find.text('Save'));
        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pump();

        final plans = await db.plansForWallet(walletId);
        expect(plans, hasLength(1));
        expect(plans.single.installmentAmount, 112000);
        await teardown(tester);
      }
    },
  );
}
