import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/services/sync_orchestrator.dart';
import 'package:dmoney_manager/core/services/sync_pull_service.dart';
import 'package:dmoney_manager/core/services/sync_push_service.dart';
import 'package:dmoney_manager/core/theme/app_colors.dart';
import 'package:dmoney_manager/core/theme/app_theme.dart';
import 'package:dmoney_manager/core/utils/formatters.dart';
import 'package:dmoney_manager/core/widgets/glass_card.dart';
import 'package:dmoney_manager/core/widgets/screen_header.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/accounts/active_account_banner.dart';
import 'package:dmoney_manager/features/budgets/budgets_screen.dart';
import 'package:dmoney_manager/features/stats/stats_screen.dart';
import 'package:dmoney_manager/features/transactions/transaction_detail_screen.dart';
import 'package:dmoney_manager/features/wallets/wallets_screen.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';

class _FakeSyncOrchestrator extends SyncOrchestrator {
  _FakeSyncOrchestrator(AppDatabase db)
    : super(db: db, currentUserId: () => 'test-user');

  int syncCalls = 0;

  @override
  Future<SyncCycleResult> syncNow({bool skipPull = false}) async {
    syncCalls++;
    return const SyncCycleResult(
      push: SyncPushResult(),
      pull: SyncPullResult(),
    );
  }
}

AppDatabase _openTestDb() => AppDatabase.forTesting(
  DatabaseConnection(
    NativeDatabase.memory(),
    closeStreamsSynchronously: true,
  ),
);

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initializeDateFormatting();
    PackageInfo.setMockInitialValues(
      appName: 'Dmoney Manager',
      packageName: 'com.dmoney.manager',
      version: '3.1.2',
      buildNumber: '99',
      buildSignature: '',
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.pump();
  }

  Future<void> closeDb(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    await db.close();
  }

  Widget wrapApp({
    required AppDatabase db,
    required Widget home,
    SyncOrchestrator? syncOrchestrator,
  }) {
    return ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        if (syncOrchestrator != null)
          syncOrchestratorProvider.overrideWithValue(syncOrchestrator),
      ],
      child: MaterialApp(
        theme: AppTheme.light(AppColors.lime),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: home,
      ),
    );
  }

  group('1. GlassCard ink splashes & Material ancestor', () {
    testWidgets(
      'GlassCard renders transparent Material + InkWell and hosts ListTile cleanly',
      (tester) async {
        var cardTapped = false;
        var tileTapped = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(AppColors.lime),
            home: Scaffold(
              body: Column(
                children: [
                  GlassCard(
                    onTap: () => cardTapped = true,
                    child: const Text('Hero card'),
                  ),
                  GlassCard(
                    child: ListTile(
                      title: const Text('Settings tile'),
                      onTap: () => tileTapped = true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(
          find.descendant(
            of: find.byType(GlassCard),
            matching: find.byType(Material),
          ),
          findsNWidgets(2),
        );
        expect(
          find.descendant(
            of: find.byType(GlassCard).first,
            matching: find.byType(InkWell),
          ),
          findsOneWidget,
        );

        await tester.tap(find.text('Hero card'));
        await tester.pumpAndSettle();
        expect(cardTapped, isTrue);

        await tester.tap(find.text('Settings tile'));
        await tester.pumpAndSettle();
        expect(tileTapped, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('2. WalletsScreen single-account cleanup, real pull-to-refresh & scroll-to-top', () {
    testWidgets(
      'hides chips with 1 account, shows with 2, syncs on pull-to-refresh, and scrolls to top on tab 1 reselect',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1200);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);

        final db = _openTestDb();
        final fakeSync = _FakeSyncOrchestrator(db);
        final personalId = await db.addAccount(
          AccountsCompanion.insert(name: 'Personal', kind: 'personal'),
        );
        for (var i = 1; i <= 4; i++) {
          await db.createWallet(
            accountId: personalId,
            name: 'Wallet $i',
            kind: 'bank',
            initialAmount: i * 100000,
          );
        }

        await tester.pumpWidget(
          wrapApp(
            db: db,
            syncOrchestrator: fakeSync,
            home: const WalletsScreen(),
          ),
        );
        await settle(tester);

        // With 1 account, account filter ChoiceChips stay hidden.
        expect(
          find.descendant(
            of: find.byType(WalletsScreen),
            matching: find.byType(ChoiceChip),
          ),
          findsNothing,
        );

        // Add a 2nd account -> filter chips appear.
        await db.addAccount(
          AccountsCompanion.insert(name: 'Work', kind: 'work'),
        );
        await settle(tester);
        expect(find.widgetWithText(ChoiceChip, 'All'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Personal'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Work'), findsOneWidget);

        // Pull-to-refresh triggers real syncOrchestrator.syncNow().
        await tester.fling(
          find.byType(ListView).first,
          const Offset(0, 320),
          1000,
        );
        await settle(tester);
        expect(fakeSync.syncCalls, 1);

        // Scroll down and tap active tab 1 -> scrolls smoothly back to top.
        final listView = find.byType(ListView).first;
        await tester.drag(listView, const Offset(0, -300));
        await settle(tester);
        final controller = tester.widget<ListView>(listView).controller!;
        expect(controller.offset, greaterThan(0));

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WalletsScreen)),
        );
        container.read(tabReselectProvider.notifier).trigger(1);
        await settle(tester);
        expect(controller.offset, 0.0);

        await closeDb(tester, db);
      },
    );
  });

  group('3. StatsScreen ActiveAccountBanner, This month chip, double-tap drilldown & scroll-to-top', () {
    testWidgets(
      'shows ActiveAccountBanner, This month quick jump, double-tap category sheet, and tab 3 scroll-to-top',
      (tester) async {
        tester.view.physicalSize = const Size(900, 1400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);

        final db = _openTestDb();
        final accId = await db.addAccount(
          AccountsCompanion.insert(name: 'Personal', kind: 'personal'),
        );
        final walletId = await db.createWallet(
          accountId: accId,
          name: 'Cash',
          kind: 'cash',
          initialAmount: 500000,
        );
        final cat = await (db.select(db.categories)
              ..where((c) => c.kind.equals('expense'))
              ..limit(1))
            .getSingle();
        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: walletId,
            categoryId: cat.id,
            kind: 'expense',
            amount: 42000,
            note: const Value('Lunchbox'),
            date: DateTime.now(),
          ),
        );

        await tester.pumpWidget(wrapApp(db: db, home: const StatsScreen()));
        await settle(tester);

        // Activate tab 3 (so ScreenHeader entrance reveals header actions) and
        // activate account scope -> ActiveAccountBanner becomes visible.
        final container = ProviderScope.containerOf(
          tester.element(find.byType(StatsScreen)),
        );
        container.read(tabIndexProvider.notifier).go(3);
        await container.read(selectedAccountProvider.notifier).select(accId);
        await settle(tester);
        expect(find.byType(ActiveAccountBanner), findsOneWidget);
        expect(find.text('Personal'), findsOneWidget);

        // Shift to previous month -> "This month" HeaderPillButton appears;
        // tapping it returns to today's month.
        expect(find.byType(HeaderPillButton), findsNothing);
        expect(find.text('This month'), findsNothing);
        await tester.tap(find.widgetWithIcon(IconButton, Icons.chevron_left));
        await settle(tester);
        expect(find.byType(HeaderPillButton), findsOneWidget);
        expect(find.byType(ActionChip), findsNothing);
        expect(find.text('This month'), findsOneWidget);

        await tester.tap(find.byType(HeaderPillButton));
        await settle(tester);
        expect(find.byType(HeaderPillButton), findsNothing);
        expect(find.text('This month'), findsNothing);

        // Single-tap highlights category without opening sheet.
        final catRow = find.text(cat.name).last;
        await tester.ensureVisible(catRow);
        await tester.tap(catRow);
        await tester.pump(const Duration(milliseconds: 350));
        await settle(tester);
        expect(find.text('Lunchbox'), findsNothing);
        expect(find.text('100%'), findsOneWidget);

        // Double-tap opens the category transactions sheet showing Lunchbox.
        await tester.tap(catRow);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(catRow);
        await settle(tester);
        expect(find.text('Lunchbox'), findsOneWidget);

        // Close modal sheet.
        Navigator.of(tester.element(find.text('Lunchbox'))).pop();
        await settle(tester);
        expect(find.text('Lunchbox'), findsNothing);

        // Scroll down and reselect tab 3 -> scrolls back to 0.
        final scrollView = find.byWidgetPredicate(
          (w) => w is SingleChildScrollView && w.controller != null,
        );
        await tester.drag(scrollView.first, const Offset(0, -350));
        await settle(tester);
        final ctrl = tester
            .widget<SingleChildScrollView>(scrollView.first)
            .controller!;
        expect(ctrl.offset, greaterThan(0));

        container.read(tabReselectProvider.notifier).trigger(3);
        await settle(tester);
        expect(ctrl.offset, 0.0);

        await closeDb(tester, db);
      },
    );
  });

  group('4. BudgetsScreen ActiveAccountBanner & tab 4 scroll-to-top', () {
    testWidgets('shows ActiveAccountBanner and scrolls to top on tab 4 reselect',
        (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);

      final db = _openTestDb();
      final accId = await db.addAccount(
        AccountsCompanion.insert(name: 'Work', kind: 'work'),
      );
      final mk = monthKey(DateTime.now());
      final cats = await (db.select(db.categories)
            ..where((c) => c.kind.equals('expense'))
            ..limit(5))
          .get();
      for (final c in cats) {
        await db.addBudget(
          BudgetsCompanion.insert(categoryId: c.id, month: mk, limit: 500000),
        );
      }

      await tester.pumpWidget(wrapApp(db: db, home: const BudgetsScreen()));
      await settle(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(BudgetsScreen)),
      );
      await container.read(selectedAccountProvider.notifier).select(accId);
      await settle(tester);
      expect(find.byType(ActiveAccountBanner), findsOneWidget);
      expect(find.text('Work'), findsOneWidget);

      final scrollView = find.byWidgetPredicate(
        (w) => w is SingleChildScrollView && w.controller != null,
      );
      await tester.drag(scrollView.first, const Offset(0, -300));
      await settle(tester);
      final ctrl = tester
          .widget<SingleChildScrollView>(scrollView.first)
          .controller!;
      expect(ctrl.offset, greaterThan(0));

      container.read(tabReselectProvider.notifier).trigger(4);
      await settle(tester);
      expect(ctrl.offset, 0.0);

      await closeDb(tester, db);
    });
  });

  group('5. TransactionDetailScreen transfer fee display', () {
    testWidgets('shows Fee row when transfer has a fee and hides it when fee is 0',
        (tester) async {
      final db = _openTestDb();
      final accId = await db.addAccount(
        AccountsCompanion.insert(name: 'Personal', kind: 'personal'),
      );
      final w1 = await db.createWallet(
        accountId: accId,
        name: 'Cash',
        kind: 'cash',
        initialAmount: 500000,
      );
      final w2 = await db.createWallet(
        accountId: accId,
        name: 'Bank',
        kind: 'bank',
        initialAmount: 100000,
      );

      final withFeeId = await db.addTransfer(
        fromWalletId: w1,
        toWalletId: w2,
        amount: 50000,
        note: 'Top up',
        fee: 2500,
      );
      final noFeeId = await db.addTransfer(
        fromWalletId: w1,
        toWalletId: w2,
        amount: 30000,
        note: 'Free move',
        fee: 0,
      );

      await tester.pumpWidget(
        wrapApp(
          db: db,
          home: TransactionDetailScreen(
            key: ValueKey(withFeeId),
            transactionId: withFeeId,
            iconKey: 'swap_horiz',
            colorHex: '#22C55E',
            title: 'Top up',
          ),
        ),
      );
      await settle(tester);

      expect(find.text('Fee'), findsOneWidget);
      expect(find.text('-Rp 2.500'), findsOneWidget);

      await tester.pumpWidget(
        wrapApp(
          db: db,
          home: TransactionDetailScreen(
            key: ValueKey(noFeeId),
            transactionId: noFeeId,
            iconKey: 'swap_horiz',
            colorHex: '#22C55E',
            title: 'Free move',
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Fee'), findsNothing);

      await closeDb(tester, db);
    });
  });
}
