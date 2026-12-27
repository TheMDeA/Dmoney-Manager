import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/utils/stats_period.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/stats/stats_screen.dart';
import 'package:dmoney_manager/features/stats/widgets/stats_period_picker.dart';
import 'package:dmoney_manager/features/stats/widgets/stats_summary_cards.dart';
import 'package:dmoney_manager/features/transactions/transactions_screen.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
    await initializeDateFormatting();
  });

  group('StatsPeriod range math', () {
    test('daily bounds and shift', () {
      final p = StatsPeriod.daily(DateTime(2026, 12, 26, 14, 30));
      expect(p.from, DateTime(2026, 12, 26, 0, 0, 0));
      expect(p.to, DateTime(2026, 12, 26, 23, 59, 59));
      expect(p.totalDays, 1);
      expect(p.canShift, isTrue);
      expect(p.shift(-1), StatsPeriod.daily(DateTime(2026, 12, 25)));
      expect(p.shift(1), StatsPeriod.daily(DateTime(2026, 12, 27)));
    });

    test('weekly aligns to Monday through Sunday', () {
      // 2026-12-26 is a Saturday (weekday == 6) -> Mon Dec 21 .. Sun Dec 27
      final p = StatsPeriod.weekly(DateTime(2026, 12, 26));
      expect(p.from, DateTime(2026, 12, 21));
      expect(p.to, DateTime(2026, 12, 27, 23, 59, 59));
      expect(p.totalDays, 7);
      expect(p.shift(-1).from, DateTime(2026, 12, 14));
      expect(p.shift(1).from, DateTime(2026, 12, 28));
    });

    test('quarterly covers Q1..Q4 and shifts by 3 months', () {
      final q4 = StatsPeriod.quarterly(DateTime(2026, 11, 15));
      expect(q4.from, DateTime(2026, 10, 1));
      expect(q4.to, DateTime(2026, 12, 31, 23, 59, 59));
      expect(q4.totalDays, 92);
      expect(q4.shift(-1).from, DateTime(2026, 7, 1));
      expect(q4.shift(1).from, DateTime(2027, 1, 1));
    });

    test('yearly covers full calendar year', () {
      final y = StatsPeriod.yearly(DateTime(2026, 6, 1));
      expect(y.from, DateTime(2026, 1, 1));
      expect(y.to, DateTime(2026, 12, 31, 23, 59, 59));
      expect(y.totalDays, 365);
      expect(y.shift(-1).from, DateTime(2025, 1, 1));
    });

    test('all cannot shift and has no previous period', () {
      final all = StatsPeriod.all();
      expect(all.canShift, isFalse);
      expect(all.previous, isNull);
      expect(all.shift(-1), all);
      expect(all.isCurrent(), isTrue);
    });

    test('custom normalizes reversed dates and shifts by span length', () {
      final c = StatsPeriod.custom(DateTime(2026, 12, 10), DateTime(2026, 12, 1));
      expect(c.from, DateTime(2026, 12, 1));
      expect(c.to, DateTime(2026, 12, 10, 23, 59, 59));
      expect(c.totalDays, 10);
      final prev = c.shift(-1);
      expect(prev.from, DateTime(2026, 11, 21));
      expect(prev.to, DateTime(2026, 11, 30, 23, 59, 59));
    });
  });

  group('StatsScreen date filter UI', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets(
      'opens 7-option filter sheet and switches to All transactions',
      (tester) async {
        final now = DateTime.now();
        final accountId = await db
            .into(db.accounts)
            .insert(AccountsCompanion.insert(name: 'Personal', kind: 'personal'));
        final walletId = await db.createWallet(
          accountId: accountId,
          name: 'Bank',
          kind: 'bank',
          initialAmount: 1000000,
        );
        final cats = await db.select(db.categories).get();
        final expenseCat = cats.firstWhere((c) => c.kind == 'expense');
        final incomeCat = cats.firstWhere((c) => c.kind == 'income');

        // Transaction in current month
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: expenseCat.id,
            kind: 'expense',
            amount: 100000,
            date: DateTime(now.year, now.month, 1, 12),
          ),
        );
        // Transaction in a previous year (excluded in Monthly, included in All)
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: incomeCat.id,
            kind: 'income',
            amount: 500000,
            date: DateTime(now.year - 1, 6, 15, 12),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: StatsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap the header date-filter button.
        expect(find.byType(StatsPeriodFilterButton), findsOneWidget);
        await tester.tap(find.byType(StatsPeriodFilterButton));
        await tester.pumpAndSettle();

        // All 7 period options appear in the bottom sheet.
        expect(find.text('Daily'), findsOneWidget);
        expect(find.text('Weekly'), findsOneWidget);
        expect(find.text('Monthly'), findsOneWidget);
        expect(find.text('Quarterly'), findsOneWidget);
        expect(find.text('Yearly'), findsOneWidget);
        expect(find.text('All'), findsOneWidget);
        expect(find.text('Custom'), findsOneWidget);

        // Select "All" -> selector switches to "All transactions" and includes
        // both the previous-year income (+500k) and current-month expense (-100k).
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();

        expect(find.text('All transactions'), findsOneWidget);
        expect(find.text('Rp 1.000.000'), findsOneWidget); // Opening balance
        expect(find.text('Rp 1.400.000'), findsNWidgets(2)); // Ending balance + Net worth
        expect(find.text('Rp 500.000'), findsWidgets); // Overview Income
        expect(find.text('-Rp 100.000'), findsWidgets); // Overview Expense + Yearly
        expect(find.text('+Rp 400.000'), findsWidgets); // Overview Total

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    testWidgets(
      'TransactionsScreen uses 7-option filter sheet without Month/All toggle',
      (tester) async {
        final now = DateTime.now();
        final accountId = await db
            .into(db.accounts)
            .insert(AccountsCompanion.insert(name: 'Personal', kind: 'personal'));
        final walletId = await db.createWallet(
          accountId: accountId,
          name: 'Bank',
          kind: 'bank',
          initialAmount: 0,
        );
        final cats = await db.select(db.categories).get();
        final expenseCat = cats.firstWhere((c) => c.kind == 'expense');
        final incomeCat = cats.firstWhere((c) => c.kind == 'income');

        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: expenseCat.id,
            kind: 'expense',
            amount: 50000,
            date: DateTime(now.year, now.month, 1, 12),
          ),
        );
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: incomeCat.id,
            kind: 'income',
            amount: 200000,
            date: DateTime(now.year - 1, 5, 10, 12),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: TransactionsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Old Month/All toggle is gone; filter button is in AppBar.
        expect(find.text('Month'), findsNothing);
        expect(find.byType(StatsPeriodFilterButton), findsOneWidget);

        // Open filter sheet and pick "All".
        await tester.tap(find.byType(StatsPeriodFilterButton));
        await tester.pumpAndSettle();
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();

        expect(find.text('All transactions'), findsOneWidget);
        expect(find.text('Rp 200.000'), findsWidgets);
        expect(find.text('-Rp 50.000'), findsWidgets);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    testWidgets(
      'single-tap highlights and double-tap opens category-filtered TransactionsScreen',
      (tester) async {
        final now = DateTime.now();
        final accountId = await db
            .into(db.accounts)
            .insert(AccountsCompanion.insert(name: 'Personal', kind: 'personal'));
        final walletId = await db.createWallet(
          accountId: accountId,
          name: 'Bank',
          kind: 'bank',
          initialAmount: 1000000,
        );
        final cats = await db.select(db.categories).get();
        final expenseCats = cats.where((c) => c.kind == 'expense').toList();
        final foodCat = expenseCats[0];
        final otherCat = expenseCats[1];

        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: foodCat.id,
            kind: 'expense',
            amount: 45000,
            note: const Value('Nasi padang'),
            date: DateTime(now.year, now.month, 2, 12),
          ),
        );
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: otherCat.id,
            kind: 'expense',
            amount: 80000,
            note: const Value('Bus ticket'),
            date: DateTime(now.year, now.month, 2, 14),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: StatsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Single-tap highlights the slice without navigating away.
        final categoryFinder = find.text(foodCat.name).last;
        await tester.ensureVisible(categoryFinder);
        await tester.tap(categoryFinder);
        await tester.pumpAndSettle();
        expect(find.byType(TransactionsScreen), findsNothing);

        // Double-tap opens TransactionsScreen filtered to foodCat only.
        await tester.tap(categoryFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(categoryFinder);
        await tester.pumpAndSettle();

        expect(find.byType(TransactionsScreen), findsOneWidget);
        expect(find.text('Nasi padang'), findsOneWidget);
        expect(find.text('Bus ticket'), findsNothing);

        // Tapping the category filter chip clears the filter and shows both.
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(find.text('Nasi padang'), findsOneWidget);
        expect(find.text('Bus ticket'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    test('computeStatsAverages calculates daily/monthly/yearly averages and savings rate', () {
      final res = computeStatsAverages(
        period: StatsPeriod.all(),
        income: 240000000,
        expense: 180000000,
        metrics: (
          txCount: 600,
          expenseCount: 500,
          firstDate: DateTime(2025, 1, 1),
          lastDate: DateTime(2026, 12, 31),
        ),
        unit: StatsAverageUnit.year,
        now: DateTime(2026, 12, 31),
      );
      expect(res.savingsRatePct, closeTo(25.0, 0.01));
      expect(res.avgExpensePerTx, 360000);
      expect(res.txCount, 600);
      // 730 days / 365.25 ≈ 1.9986 years -> ~120M/yr income, ~90M/yr expense
      expect(res.avgIncome, closeTo(120000000, 200000));
      expect(res.avgExpense, closeTo(90000000, 200000));
    });

    testWidgets(
      'StatsScreen renders Averages & Savings Rate and Yearly Summary cards',
      (tester) async {
        final now = DateTime.now();
        final accountId = await db
            .into(db.accounts)
            .insert(AccountsCompanion.insert(name: 'Personal', kind: 'personal'));
        final walletId = await db.createWallet(
          accountId: accountId,
          name: 'Bank',
          kind: 'bank',
          initialAmount: 0,
        );
        final cats = await db.select(db.categories).get();
        final expenseCat = cats.firstWhere((c) => c.kind == 'expense');
        final incomeCat = cats.firstWhere((c) => c.kind == 'income');

        // Current year: +1,000,000 income, -250,000 expense (75.0% savings rate)
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: incomeCat.id,
            kind: 'income',
            amount: 1000000,
            date: DateTime(now.year, now.month, 1, 10),
          ),
        );
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: expenseCat.id,
            kind: 'expense',
            amount: 250000,
            date: DateTime(now.year, now.month, 1, 12),
          ),
        );
        // Previous year: +2,000,000 income, -500,000 expense
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: incomeCat.id,
            kind: 'income',
            amount: 2000000,
            date: DateTime(now.year - 1, 6, 15, 10),
          ),
        );
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: expenseCat.id,
            kind: 'expense',
            amount: 500000,
            date: DateTime(now.year - 1, 6, 15, 12),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: StatsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Averages & Savings Rate section is visible with 75.0% savings rate,
        // the year basis note, and / day, / mo, / yr toggle chips.
        expect(find.text('Averages'), findsOneWidget);
        expect(find.textContaining('Based on ${now.year}'), findsOneWidget);
        expect(find.text('75.0%'), findsOneWidget);
        expect(find.text('/ yr'), findsOneWidget);

        // Switch unit to / yr
        await tester.tap(find.text('/ yr'));
        await tester.pumpAndSettle();
        expect(find.text('Avg. income / yr'), findsOneWidget);

        // Scroll down to Yearly summary card and verify both years + average row
        final yearlyTitle = find.text('Yearly summary');
        await tester.scrollUntilVisible(
          yearlyTitle,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(yearlyTitle, findsOneWidget);
        expect(find.text('${now.year}'), findsWidgets);
        expect(find.text('${now.year - 1}'), findsOneWidget);
        expect(find.text('Yearly average'), findsOneWidget);

        // Tapping previous year jumps StatsScreen to that year's filter.
        await tester.tap(find.text('${now.year - 1}'));
        await tester.pumpAndSettle();
        expect(find.text('${now.year - 1}'), findsWidgets);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );
  });
}
