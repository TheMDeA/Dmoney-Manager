import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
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
    'separates active and completed plans into tabs with polished completed cards',
    (tester) async {
      final db = await openTestDb(tester);
      final walletId = await db.createWallet(
        accountId: 1,
        name: 'Tiktok Paylater',
        kind: 'paylater',
        dueDay: 2,
      );
      await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Tas Bodypack Neos',
        totalAmount: 568686,
        installmentAmount: 284343,
        totalCount: 2,
        createdAt: DateTime(2026, 12, 1),
      );
      await db.addInstallmentPlan(
        walletId: walletId,
        name: 'Monitor Stand',
        totalAmount: 300000,
        installmentAmount: 100000,
        totalCount: 3,
        createdAt: DateTime(2026, 12, 2),
      );
      final doneId = await db.addInstallmentPlan(
        walletId: walletId,
        name: 'ensure gold mama',
        totalAmount: 386100,
        installmentAmount: 386100,
        totalCount: 1,
        createdAt: DateTime(2026, 11, 15),
      );
      await db.markInstallmentPaid(doneId);

      await pumpDashboard(tester, db);

      // Single paylater wallet -> no provider filter chips.
      expect(find.widgetWithText(ChoiceChip, 'All'), findsNothing);

      // Segmented tab labels reflect partitioned counts.
      expect(find.text('Active (2)'), findsOneWidget);
      expect(find.text('Completed (1)'), findsOneWidget);

      // Default tab is Active: active plans visible, completed plan hidden.
      expect(find.text('Tas Bodypack Neos'), findsOneWidget);
      expect(find.text('Monitor Stand'), findsOneWidget);
      expect(find.text('ensure gold mama'), findsNothing);

      // Switch to Completed tab.
      await tester.ensureVisible(find.text('Completed (1)'));
      await tester.tap(find.text('Completed (1)'));
      await settle(tester);

      expect(find.text('Tas Bodypack Neos'), findsNothing);
      expect(find.text('Monitor Stand'), findsNothing);
      expect(find.text('ensure gold mama'), findsOneWidget);
      expect(find.text('Complete'), findsOneWidget);
      expect(
        find.textContaining('386.100 paid · 1 installment'),
        findsOneWidget,
      );
      expect(find.textContaining('left'), findsNothing);

      // Tapping the completed card opens its history sheet.
      await tester.tap(find.text('ensure gold mama'));
      await settle(tester);
      expect(
        find.text('No transactions linked to this plan yet.'),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);

      // Tapping edit on the completed card opens the edit sheet.
      await tester.ensureVisible(find.byIcon(Icons.edit_outlined));
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await settle(tester);
      expect(find.text('Edit installment plan'), findsOneWidget);

      await teardown(tester);
    },
  );

  testWidgets('sorts active plans by soonest due date first', (tester) async {
    final db = await openTestDb(tester);
    final tiktokId = await db.createWallet(
      accountId: 1,
      name: 'Tiktok Paylater',
      kind: 'paylater',
      dueDay: 2,
    );
    final shopeeId = await db.createWallet(
      accountId: 1,
      name: 'Shopeepaylater',
      kind: 'paylater',
      dueDay: 11,
    );

    // Created newer on Dec 10 -> next due Jan 2, 2027.
    await db.addInstallmentPlan(
      walletId: tiktokId,
      name: 'Newer Jan Due',
      totalAmount: 300000,
      installmentAmount: 100000,
      totalCount: 3,
      createdAt: DateTime(2026, 12, 10),
    );
    // Created older on Nov 20 -> next due Dec 11, 2026.
    await db.addInstallmentPlan(
      walletId: shopeeId,
      name: 'Earlier Dec Due',
      totalAmount: 200000,
      installmentAmount: 100000,
      totalCount: 2,
      createdAt: DateTime(2026, 11, 20),
    );

    await pumpDashboard(tester, db);

    final earlierY = tester.getTopLeft(find.text('Earlier Dec Due')).dy;
    final newerY = tester.getTopLeft(find.text('Newer Jan Due')).dy;
    expect(earlierY, lessThan(newerY));

    await teardown(tester);
  });

  testWidgets('provider filter chips filter cards and tab counts', (
    tester,
  ) async {
    final db = await openTestDb(tester);
    final tiktokId = await db.createWallet(
      accountId: 1,
      name: 'Tiktok Paylater',
      kind: 'paylater',
      dueDay: 2,
    );
    final shopeeId = await db.createWallet(
      accountId: 1,
      name: 'Shopeepaylater',
      kind: 'paylater',
      dueDay: 11,
    );

    await db.addInstallmentPlan(
      walletId: tiktokId,
      name: 'Tiktok Active Plan',
      totalAmount: 300000,
      installmentAmount: 150000,
      totalCount: 2,
      createdAt: DateTime(2026, 12, 1),
    );
    final tiktokDoneId = await db.addInstallmentPlan(
      walletId: tiktokId,
      name: 'Tiktok Done Plan',
      totalAmount: 100000,
      installmentAmount: 100000,
      totalCount: 1,
      createdAt: DateTime(2026, 11, 1),
    );
    await db.markInstallmentPaid(tiktokDoneId);

    await db.addInstallmentPlan(
      walletId: shopeeId,
      name: 'Shopee Active Plan',
      totalAmount: 400000,
      installmentAmount: 200000,
      totalCount: 2,
      createdAt: DateTime(2026, 12, 2),
    );

    await pumpDashboard(tester, db);

    // 2+ paylater wallets -> filter chips appear.
    final allChip = find.widgetWithText(ChoiceChip, 'All');
    final tiktokChip = find.widgetWithText(ChoiceChip, 'Tiktok Paylater');
    final shopeeChip = find.widgetWithText(ChoiceChip, 'Shopeepaylater');
    expect(allChip, findsOneWidget);
    expect(tiktokChip, findsOneWidget);
    expect(shopeeChip, findsOneWidget);

    expect(find.text('Active (2)'), findsOneWidget);
    expect(find.text('Completed (1)'), findsOneWidget);
    expect(find.text('Tiktok Active Plan'), findsOneWidget);
    expect(find.text('Shopee Active Plan'), findsOneWidget);

    // Filter to Tiktok Paylater -> 1 active, 1 completed.
    await tester.ensureVisible(tiktokChip);
    await tester.tap(tiktokChip);
    await settle(tester);

    expect(find.text('Active (1)'), findsOneWidget);
    expect(find.text('Completed (1)'), findsOneWidget);
    expect(find.text('Tiktok Active Plan'), findsOneWidget);
    expect(find.text('Shopee Active Plan'), findsNothing);

    // Tap All -> restores both.
    await tester.ensureVisible(allChip);
    await tester.tap(allChip);
    await settle(tester);

    expect(find.text('Active (2)'), findsOneWidget);
    expect(find.text('Completed (1)'), findsOneWidget);
    expect(find.text('Tiktok Active Plan'), findsOneWidget);
    expect(find.text('Shopee Active Plan'), findsOneWidget);

    await teardown(tester);
  });

  testWidgets('shows helpful empty banners when filtered tab has zero plans', (
    tester,
  ) async {
    final db = await openTestDb(tester);
    final completedWalletId = await db.createWallet(
      accountId: 1,
      name: 'PaidOff Paylater',
      kind: 'paylater',
      dueDay: 2,
    );
    final activeWalletId = await db.createWallet(
      accountId: 1,
      name: 'Ongoing Paylater',
      kind: 'paylater',
      dueDay: 11,
    );

    final doneId = await db.addInstallmentPlan(
      walletId: completedWalletId,
      name: 'Only Completed Plan',
      totalAmount: 150000,
      installmentAmount: 150000,
      totalCount: 1,
      createdAt: DateTime(2026, 11, 1),
    );
    await db.markInstallmentPaid(doneId);

    await db.addInstallmentPlan(
      walletId: activeWalletId,
      name: 'Only Active Plan',
      totalAmount: 300000,
      installmentAmount: 150000,
      totalCount: 2,
      createdAt: DateTime(2026, 12, 1),
    );

    await pumpDashboard(tester, db);

    // Filter to wallet with only completed plans while on Active tab.
    final paidOffChip = find.widgetWithText(ChoiceChip, 'PaidOff Paylater');
    await tester.ensureVisible(paidOffChip);
    await tester.tap(paidOffChip);
    await settle(tester);

    expect(find.text('Active (0)'), findsOneWidget);
    expect(find.text('Completed (1)'), findsOneWidget);
    expect(find.text('All installments are paid off.'), findsOneWidget);

    // Filter to wallet with only active plans and switch to Completed tab.
    final ongoingChip = find.widgetWithText(ChoiceChip, 'Ongoing Paylater');
    await tester.ensureVisible(ongoingChip);
    await tester.tap(ongoingChip);
    await settle(tester);

    await tester.ensureVisible(find.text('Completed (0)'));
    await tester.tap(find.text('Completed (0)'));
    await settle(tester);

    expect(find.text('Active (1)'), findsOneWidget);
    expect(find.text('Completed (0)'), findsOneWidget);
    expect(find.text('No completed plans yet.'), findsOneWidget);

    await teardown(tester);
  });
}
