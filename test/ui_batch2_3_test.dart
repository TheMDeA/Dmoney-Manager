import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/services/sync_conflicts_service.dart';
import 'package:dmoney_manager/core/services/sync_orchestrator.dart';
import 'package:dmoney_manager/core/services/sync_pull_service.dart';
import 'package:dmoney_manager/core/services/sync_push_service.dart';
import 'package:dmoney_manager/core/theme/app_colors.dart';
import 'package:dmoney_manager/core/theme/app_theme.dart';
import 'package:dmoney_manager/core/utils/expression.dart';
import 'package:dmoney_manager/core/widgets/calculator_sheet.dart';
import 'package:dmoney_manager/core/widgets/form_sheet.dart';
import 'package:dmoney_manager/core/widgets/sliding_segmented.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/accounts/active_account_banner.dart';
import 'package:dmoney_manager/features/home/home_screen.dart';
import 'package:dmoney_manager/features/search/search_screen.dart';
import 'package:dmoney_manager/features/settings/sync_conflicts_screen.dart';
import 'package:dmoney_manager/features/transactions/add_transaction_sheet.dart';
import 'package:dmoney_manager/features/transactions/transfer_sheet.dart';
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

AppDatabase openTestDb() => AppDatabase.forTesting(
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
      version: '3.0.9',
      buildNumber: '96',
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

  Future<({int accountId, int cashId, int bankId, int paylaterId, int foodId})>
  seedBasicDb(AppDatabase db) async {
    final accountId = await db.addAccount(
      AccountsCompanion.insert(name: 'Personal', kind: 'personal'),
    );
    final cashId = await db.createWallet(
      accountId: accountId,
      name: 'Cash',
      kind: 'cash',
      initialAmount: 500000,
    );
    final bankId = await db.createWallet(
      accountId: accountId,
      name: 'Bank BCA',
      kind: 'bank',
      initialAmount: 1000000,
    );
    final paylaterId = await db.createWallet(
      accountId: accountId,
      name: 'SPayLater',
      kind: 'paylater',
      initialAmount: -120000,
    );
    final cats = await db.select(db.categories).get();
    final food = cats.firstWhere((c) => c.kind == 'expense');
    return (
      accountId: accountId,
      cashId: cashId,
      bankId: bankId,
      paylaterId: paylaterId,
      foodId: food.id,
    );
  }

  group('1. evaluateExpression postfix %', () {
    test('handles tax/discount/fraction/standalone percentages', () {
      expect(evaluateExpression('100000+11%'), closeTo(111000, 1e-6));
      expect(evaluateExpression('100000-20%'), closeTo(80000, 1e-6));
      expect(evaluateExpression('100000*11%'), closeTo(11000, 1e-6));
      expect(evaluateExpression('50%'), closeTo(0.5, 1e-6));
    });
  });

  group('2. CalculatorSheet enhancements', () {
    testWidgets('% and 000 keys, in-place first =, and tappable preview',
        (tester) async {
      int? applied;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(AppColors.lime),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  applied = await showCalculatorSheet(context);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      Future<void> tapKey(String key) async {
        await tester.tap(find.text(key).last);
        await tester.pump();
      }

      // Case A: 100 + 000 + 10% preview -> 110.000
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tapKey('1');
      await tapKey('0');
      await tapKey('0');
      await tapKey('000');
      await tapKey('+');
      await tapKey('1');
      await tapKey('0');
      await tapKey('%');
      expect(find.text('= 110.000'), findsOneWidget);

      // First '=' evaluates compound expression in place without popping.
      await tapKey('=');
      expect(applied, isNull);
      expect(find.text('110.000'), findsOneWidget);

      // Second '=' pops 110000.
      await tapKey('=');
      await tester.pumpAndSettle();
      expect(applied, 110000);

      // Case B: negative expression blocks '=' and keeps sheet open
      applied = null;
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tapKey('1');
      await tapKey('0');
      await tapKey('0');
      await tapKey('−');
      await tapKey('5');
      await tapKey('0');
      await tapKey('0');
      expect(find.text('= -400'), findsOneWidget);

      await tester.tap(find.text('=').last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(applied, isNull);
      expect(find.text('= -400'), findsOneWidget);

      // Case C: clear, enter 100+50, tap live preview '= 150' to pop immediately
      await tapKey('C');
      await tapKey('1');
      await tapKey('0');
      await tapKey('0');
      await tapKey('+');
      await tapKey('5');
      await tapKey('0');
      await tester.tap(find.text('= 150'));
      await tester.pumpAndSettle();
      expect(applied, 150);
    });
  });

  group('3. AddTransactionSheet faster logging', () {
    testWidgets(
      'optional description, lastWalletId persistence, inline Transfer switch',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2600);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);

        final db = openTestDb();
        final seeded = await seedBasicDb(db);

        final expCats =
            await (db.select(db.categories)
                  ..where((c) => c.kind.equals('expense') & c.parentId.isNull())
                  ..orderBy([
                    (c) => OrderingTerm.asc(c.sortOrder),
                    (c) => OrderingTerm.asc(c.name),
                  ]))
                .get();
        final targetCat = expCats.first;

        // Open AddTransactionSheet inside a ScaffoldMessenger host.
        await tester.pumpWidget(
          wrapApp(
            db: db,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    onPressed: () => showSnackSheet(
                      ctx,
                      (_) => const AddTransactionSheet(),
                    ),
                    child: const Text('Add'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Add'));
        await settle(tester);

        // Save & add button is removed; Save saves with blank description.
        expect(find.text('Save & add'), findsNothing);
        await tester.enterText(find.byType(TextField).first, '25000');
        await tester.pump();
        final catTile = find.text(targetCat.name).first;
        await tester.ensureVisible(catTile);
        await tester.tap(catTile);
        await tester.pump();
        final bankChip = find.text('Bank BCA');
        await tester.ensureVisible(bankChip);
        await tester.tap(bankChip);
        await tester.pump();

        final saveBtn = find.widgetWithText(FilledButton, 'Save');
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await settle(tester);
        await tester.pump(const Duration(milliseconds: 500));
        await settle(tester);

        ScaffoldMessenger.of(
          tester.element(find.text('Add')),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // lastWalletId persisted to Bank BCA; reopening auto-selects Bank BCA.
        expect(AppPrefs.lastWalletId, seeded.bankId);
        await tester.tap(find.text('Add'));
        await settle(tester);
        await tester.enterText(find.byType(TextField).first, '15000');
        await tester.pump();
        final catTile2 = find.text(targetCat.name).first;
        await tester.ensureVisible(catTile2);
        await tester.tap(catTile2);
        await tester.pump();
        final saveBtn2 = find.widgetWithText(FilledButton, 'Save');
        await tester.ensureVisible(saveBtn2);
        await tester.tap(saveBtn2);
        await settle(tester);
        await tester.pump(const Duration(milliseconds: 500));
        await settle(tester);

        // Verify both transactions saved with blank note on Bank BCA.
        final allTx = await db.select(db.transactions).get();
        final bankBlank = allTx
            .where((t) => t.walletId == seeded.bankId && t.note.isEmpty)
            .toList();
        expect(bankBlank.length, 2);
        expect(bankBlank.map((t) => t.amount), containsAll([25000, 15000]));

        // Reopen sheet -> switching segmented control to Transfer embeds TransferSheet
        // and animates the sliding pill in both directions.
        await tester.tap(find.text('Add'));
        await settle(tester);
        double pillLeft() => tester
            .widget<Positioned>(
              find.descendant(
                of: find.byType(SlidingSegmented<String>),
                matching: find.byType(Positioned),
              ),
            )
            .left!;
        expect(pillLeft(), 0.0);
        await tester.tap(
          find.descendant(
            of: find.byType(SlidingSegmented<String>),
            matching: find.text('Transfer'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final midToTransfer = pillLeft();
        await settle(tester);
        final settledTransferLeft = pillLeft();
        expect(find.byType(TransferSheet), findsOneWidget);
        expect(midToTransfer, greaterThan(0.0));
        expect(midToTransfer, lessThan(settledTransferLeft));

        await tester.tap(
          find.descendant(
            of: find.byType(SlidingSegmented<String>),
            matching: find.text('Expense'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final midBack = pillLeft();
        await settle(tester);
        expect(midBack, greaterThan(0.0));
        expect(midBack, lessThan(settledTransferLeft));
        expect(pillLeft(), 0.0);

        await closeDb(tester, db);
      },
    );
  });

  group('4. updateTransfer & TransferSheet', () {
    test('updateTransfer updates wallets, amount, note, date, and fee rows accurately',
        () async {
      final db = openTestDb();
      final s = await seedBasicDb(db);

      final transferId = await db.addTransfer(
        fromWalletId: s.cashId,
        toWalletId: s.bankId,
        amount: 100000,
        note: 'Initial',
        date: DateTime(2026, 5, 1),
        fee: 5000,
      );
      expect((await db.getWalletById(s.cashId))!.balance, 395000);
      expect((await db.getWalletById(s.bankId))!.balance, 1100000);

      // Edit transfer: swap direction Bank -> Cash, change amount & fee
      await db.updateTransfer(
        id: transferId,
        fromWalletId: s.bankId,
        toWalletId: s.cashId,
        amount: 200000,
        note: 'Updated transfer',
        date: DateTime(2026, 5, 2),
        fee: 2500,
      );
      expect((await db.getWalletById(s.cashId))!.balance, 700000);
      expect((await db.getWalletById(s.bankId))!.balance, 797500);
      final feesAfterUpdate = await db.transferFeeRows(transferId);
      expect(feesAfterUpdate.single.amount, 2500);
      expect(feesAfterUpdate.single.walletId, s.bankId);

      // Edit transfer again with fee removed (fee: 0)
      await db.updateTransfer(
        id: transferId,
        fromWalletId: s.bankId,
        toWalletId: s.cashId,
        amount: 150000,
        note: 'No fee',
        date: DateTime(2026, 5, 3),
        fee: 0,
      );
      expect((await db.getWalletById(s.cashId))!.balance, 650000);
      expect((await db.getWalletById(s.bankId))!.balance, 850000);
      expect(await db.transferFeeRows(transferId), isEmpty);

      await db.close();
    });

    testWidgets('PayLater 1-tap Pay full chip fills owed amount',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);

      final db = openTestDb();
      await seedBasicDb(db);

      await tester.pumpWidget(
        wrapApp(
          db: db,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () =>
                    showSnackSheet(ctx, (_) => const TransferSheet()),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await settle(tester);

      // Select SPayLater as To wallet
      final dropdowns = find.byType(DropdownButtonFormField<int>);
      await tester.ensureVisible(dropdowns.at(1));
      await tester.tap(dropdowns.at(1));
      await settle(tester);
      await tester.tap(find.textContaining('SPayLater').last);
      await settle(tester);

      final chip = find.textContaining('Pay full');
      expect(chip, findsOneWidget);
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await tester.pump();

      final amountField = tester.widget<TextField>(find.byType(TextField).first);
      expect(amountField.controller?.text, '120.000');

      await closeDb(tester, db);
    });
  });

  group('5. SearchScreen & ActiveAccountBanner', () {
    testWidgets(
      'SearchScreen filters Transfer on empty query, matches formatted digits, shows summary, persists/manages recents',
      (tester) async {
        final db = openTestDb();
        final s = await seedBasicDb(db);

        await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: s.cashId,
            categoryId: s.foodId,
            kind: 'expense',
            amount: 50000,
            note: const Value('Lunch ramen'),
            date: DateTime(2026, 5, 4),
          ),
        );
        await db.addTransfer(
          fromWalletId: s.cashId,
          toWalletId: s.bankId,
          amount: 100000,
          note: 'ATM move',
          date: DateTime(2026, 5, 5),
        );

        await tester.pumpWidget(wrapApp(db: db, home: const SearchScreen()));
        await settle(tester);

        // Tap Transfer chip with empty query -> shows transfer row + 1 results summary.
        await tester.tap(find.text('Transfer'));
        await settle(tester);
        expect(find.text('1 results'), findsOneWidget);
        expect(find.text('ATM move'), findsOneWidget);
        expect(find.text('Lunch ramen'), findsNothing);

        // Reset to All and search formatted "50.000", then submit to save recent.
        await tester.tap(find.text('All'));
        await settle(tester);
        await tester.enterText(find.byType(TextField), '50.000');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await settle(tester);
        expect(find.text('Lunch ramen'), findsOneWidget);
        expect(find.text('1 results'), findsOneWidget);
        expect(AppPrefs.recentSearches, contains('50.000'));

        // Clear text -> Recent searches shows with remove & clear buttons.
        await tester.tap(find.byIcon(Icons.clear));
        await settle(tester);
        expect(find.text('Recent searches'), findsOneWidget);
        expect(find.text('50.000'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.close).first);
        await settle(tester);
        expect(AppPrefs.recentSearches, isEmpty);

        // Submit another and clear all.
        await tester.enterText(find.byType(TextField), 'ramen');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await settle(tester);
        await tester.tap(find.byIcon(Icons.clear));
        await settle(tester);
        expect(find.text('ramen'), findsOneWidget);
        await tester.tap(find.text('Clear'));
        await settle(tester);
        expect(AppPrefs.recentSearches, isEmpty);

        await closeDb(tester, db);
      },
    );

    testWidgets('ActiveAccountBanner hides on All and resets account on X tap',
        (tester) async {
      final db = openTestDb();
      final s = await seedBasicDb(db);

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: Builder(
              builder: (context) {
                container = ProviderScope.containerOf(context);
                return const Scaffold(body: ActiveAccountBanner());
              },
            ),
          ),
        ),
      );
      await settle(tester);

      // Null account -> hidden.
      expect(find.text('Personal'), findsNothing);

      // Select account -> shows banner.
      container.read(selectedAccountProvider.notifier).select(s.accountId);
      await settle(tester);
      expect(find.text('Personal'), findsOneWidget);

      // Tap X -> resets to null.
      await tester.tap(find.byIcon(Icons.close));
      await settle(tester);
      expect(container.read(selectedAccountProvider), isNull);
      expect(find.text('Personal'), findsNothing);

      await closeDb(tester, db);
    });
  });

  group('6. HomeScreen pull-to-refresh & account pill', () {
    testWidgets(
      'HomeScreen pull-to-refresh calls syncNow and account pill opens switcher',
      (tester) async {
        final db = openTestDb();
        final s = await seedBasicDb(db);
        // Add second account so switcher pill renders with chevron.
        await db.addAccount(
          AccountsCompanion.insert(name: 'Business', kind: 'business'),
        );
        final fakeSync = _FakeSyncOrchestrator(db);

        await tester.pumpWidget(
          wrapApp(
            db: db,
            syncOrchestrator: fakeSync,
            home: const HomeScreen(),
          ),
        );
        await settle(tester);

        // Select Personal account so account pill displays 'Personal'.
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeScreen)),
        );
        container.read(selectedAccountProvider.notifier).select(s.accountId);
        await settle(tester);

        expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
        expect(find.text('Personal'), findsOneWidget);

        // Pull to refresh triggers syncNow().
        await tester.fling(
          find.byType(SingleChildScrollView).first,
          const Offset(0, 450),
          1000,
        );
        await settle(tester);
        expect(fakeSync.syncCalls, 1);

        // Tapping account pill opens AccountSwitcherSheet.
        await tester.tap(find.text('Personal'));
        await settle(tester);
        expect(find.text('Business'), findsOneWidget);

        await closeDb(tester, db);
      },
    );
  });

  group('7. SyncConflictService & SyncConflictsScreen', () {
    testWidgets(
      'shows Current vs Overwritten diff, handles deleted rows, and Undo restores dismissed conflict',
      (tester) async {
        final db = openTestDb();
        final s = await seedBasicDb(db);

        final txId = await db.addTransaction(
          TransactionsCompanion.insert(
            walletId: s.cashId,
            categoryId: s.foodId,
            kind: 'expense',
            amount: 75000,
            note: const Value('Winner dinner'),
            date: DateTime(2026, 5, 1),
          ),
        );
        final txRow = await (db.select(db.transactions)
              ..where((t) => t.id.equals(txId)))
            .getSingle();

        final losingPayload = jsonEncode({
          'sync_id': txRow.syncId,
          'amount': 45000,
          'note': 'Overwritten dinner',
          'memo': '',
          'kind': 'expense',
          'date': txRow.date.toIso8601String(),
        });
        await db.recordSyncConflict(
          targetTable: 'transactions',
          syncId: txRow.syncId,
          losingJson: losingPayload,
          winningDevice: 'Device B',
        );

        final conflicts = await db.select(db.syncConflicts).get();
        expect(conflicts.length, 1);

        final service = SyncConflictService(db);
        final currentMap = await service.loadCurrentRow(conflicts.first);
        expect(currentMap, isNotNull);
        expect(currentMap!['amount'], 75000);

        await tester.pumpWidget(
          wrapApp(db: db, home: const SyncConflictsScreen()),
        );
        await settle(tester);

        expect(find.textContaining('Current: Rp 75.000'), findsOneWidget);
        expect(find.textContaining('Overwritten: Rp 45.000'), findsOneWidget);

        // Dismiss -> Undo snackbar -> tap Undo -> conflict row restored.
        await tester.tap(find.byIcon(Icons.close));
        await settle(tester);
        expect(find.text('Conflict dismissed'), findsOneWidget);
        expect(await db.select(db.syncConflicts).get(), isEmpty);

        await tester.tap(find.text('Undo'));
        await settle(tester);
        final restored = await db.select(db.syncConflicts).get();
        expect(restored.length, 1);

        // Deleting underlying transaction makes loadCurrentRow return null.
        await db.deleteTransaction(txId);
        expect(await service.loadCurrentRow(restored.first), isNull);

        await closeDb(tester, db);
      },
    );
  });
}
