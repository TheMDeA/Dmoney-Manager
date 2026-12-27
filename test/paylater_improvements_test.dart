import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/utils/formatters.dart';
import 'package:dmoney_manager/core/utils/paylater.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/wallets/paylater_dashboard_screen.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

Wallet _wallet({
  required int id,
  required String name,
  String kind = 'paylater',
  int balance = 0,
  int? creditLimit,
  int? dueDay,
  int? statementDay,
}) => Wallet(
  id: id,
  accountId: 1,
  name: name,
  kind: kind,
  balance: balance,
  initialAmount: 0,
  colorHex: '#000000',
  creditLimit: creditLimit,
  dueDay: dueDay,
  statementDay: statementDay,
  interestRateMonthly: null,
  sortOrder: 0,
  syncId: 'w-$id',
  updatedAt: DateTime(2026, 1, 1),
);

InstallmentPlan _plan({
  required int id,
  required int walletId,
  required String name,
  required int totalAmount,
  required int installmentAmount,
  required int totalCount,
  int paidCount = 0,
  required DateTime createdAt,
}) => InstallmentPlan(
  id: id,
  walletId: walletId,
  name: name,
  totalAmount: totalAmount,
  installmentAmount: installmentAmount,
  totalCount: totalCount,
  paidCount: paidCount,
  createdAt: createdAt,
  syncId: 'p-$id',
  updatedAt: createdAt,
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
    await initializeDateFormatting();
  });

  group('Paylater utility helpers', () {
    test('heroDueSummary falls back to next upcoming bill month when current month is Rp 0', () {
      final now = DateTime(2026, 12, 27);
      final w = _wallet(
        id: 1,
        name: 'Tiktok Paylater',
        balance: -1500000,
        creditLimit: 5000000,
        dueDay: 2,
      );
      final p = _plan(
        id: 10,
        walletId: 1,
        name: 'Laptop Stand',
        totalAmount: 1500000,
        installmentAmount: 500000,
        totalCount: 3,
        createdAt: DateTime(2026, 12, 10),
      );

      expect(dueThisCycle([w], now, plans: [p]), 0);
      final summary = heroDueSummary([w], now, plans: [p]);
      expect(summary.amount, 500000);
      expect(summary.fallbackMonth, DateTime(2027, 1));
    });

    test('totalPaylaterAvailableCredit sums remaining headroom across limited wallets', () {
      final w1 = _wallet(
        id: 1,
        name: 'Tiktok',
        balance: -2000000,
        creditLimit: 7000000,
      );
      final w2 = _wallet(
        id: 2,
        name: 'Shopee',
        balance: -1000000,
        creditLimit: 5000000,
      );
      final wNoLimit = _wallet(id: 3, name: 'NoLimit', balance: -500000);
      expect(totalPaylaterAvailableCredit([w1, w2, wNoLimit]), 9000000);
      expect(totalPaylaterAvailableCredit([wNoLimit]), isNull);
    });

    test('upcomingBillEntriesForBucket returns sorted entries with isNextPayable', () {
      final now = DateTime(2026, 12, 27);
      final w = _wallet(id: 1, name: 'Tiktok', balance: -1000000, dueDay: 2);
      final p = _plan(
        id: 10,
        walletId: 1,
        name: 'Shoes',
        totalAmount: 1000000,
        installmentAmount: 500000,
        totalCount: 2,
        createdAt: DateTime(2026, 12, 5),
      );
      final walletsById = {1: w};
      final buckets = buildUpcomingBillsForecast([p], walletsById, now);
      expect(buckets, hasLength(2));

      final janEntries = upcomingBillEntriesForBucket(
        buckets[0],
        [p],
        walletsById,
        now,
      );
      expect(janEntries, hasLength(1));
      expect(janEntries.first.isNextPayable, isTrue);
      expect(janEntries.first.amount, 500000);

      final febEntries = upcomingBillEntriesForBucket(
        buckets[1],
        [p],
        walletsById,
        now,
      );
      expect(febEntries, hasLength(1));
      expect(febEntries.first.isNextPayable, isFalse);
    });
  });

  group('PaylaterDashboardScreen improvements', () {
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> teardown(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets(
      'upcoming bill card opens breakdown sheet and insufficient payer warns before paying',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);

        final paylaterId = await db.createWallet(
          accountId: 1,
          name: 'Tiktok Paylater',
          kind: 'paylater',
          initialAmount: 0,
        );
        await (db.update(db.wallets)..where((w) => w.id.equals(paylaterId)))
            .write(
              const WalletsCompanion(
                dueDay: Value(2),
                creditLimit: Value(5000000),
              ),
            );
        await db.createWallet(
          accountId: 1,
          name: 'Low Bank',
          kind: 'bank',
          initialAmount: 100000,
        );
        final catId = await db
            .into(db.categories)
            .insert(CategoriesCompanion.insert(name: 'Shopping', kind: 'expense'));
        await db.addPlanWithPurchase(
          walletId: paylaterId,
          name: 'Desk Lamp',
          totalAmount: 600000,
          installmentAmount: 300000,
          totalCount: 2,
          categoryId: catId,
        );

        await AppPrefs.setBalanceHidden(true);
        addTearDown(() => AppPrefs.setBalanceHidden(false));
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

        // Per-provider "Pay bill" button is shown.
        expect(find.text('Pay bill'), findsOneWidget);

        // Tapping the first upcoming bill bucket opens the breakdown sheet.
        await tester.tap(find.text('1 bill').first);
        await settle(tester);
        expect(find.text('Desk Lamp'), findsWidgets);
        expect(find.textContaining('Installment 1 of 2'), findsOneWidget);

        // Tap Pay bill inside the breakdown sheet -> opens payer picker with warning.
        await tester.tap(find.text('Pay bill').last);
        await settle(tester);
        expect(find.text('Insufficient balance'), findsOneWidget);

        // Selecting the low-balance wallet asks for confirmation.
        await tester.tap(find.text('Low Bank'));
        await settle(tester);
        expect(find.text('Pay anyway'), findsOneWidget);

        // Confirm payment -> snackbar masks the amount because privacy mode is ON.
        await tester.tap(find.text('Pay anyway'));
        await settle(tester);
        expect(find.textContaining(formatMoney(300000)), findsNothing);
        expect(
          find.textContaining(maskMoneyText(formatMoney(300000))),
          findsWidgets,
        );

        await teardown(tester);
      },
    );
  });
}
