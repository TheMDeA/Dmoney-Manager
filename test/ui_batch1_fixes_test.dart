import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/theme/app_accents.dart';
import 'package:dmoney_manager/core/theme/app_colors.dart';
import 'package:dmoney_manager/core/theme/app_theme.dart';
import 'package:dmoney_manager/core/utils/formatters.dart';
import 'package:dmoney_manager/core/widgets/form_sheet.dart';
import 'package:dmoney_manager/core/widgets/screen_header.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/calendar/calendar_screen.dart';
import 'package:dmoney_manager/features/debts/debts_screen.dart';
import 'package:dmoney_manager/features/settings/settings_screen.dart';
import 'package:dmoney_manager/features/transactions/add_transaction_sheet.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
    await initializeDateFormatting();
    PackageInfo.setMockInitialValues(
      appName: 'Dmoney Manager',
      packageName: 'com.dmoney.manager',
      version: '3.0.9',
      buildNumber: '96',
      buildSignature: '',
    );
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump();
  }

  Future<void> disposeTrap(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    await db.close();
  }

  group('contrast & adaptive semantic colors', () {
    test('onAccent picks WCAG-compliant foreground for every fixed accent', () {
      for (final accent in appAccents) {
        final base = accent.color;
        if (base == null) continue;
        expect(onAccent(base), Colors.black, reason: '${accent.id} dark fill');
        expect(
          _contrastRatio(base, onAccent(base)),
          greaterThanOrEqualTo(4.5),
          reason: '${accent.id} dark contrast',
        );

        final light = lightPrimary(base);
        expect(
          onAccent(light),
          Colors.white,
          reason: '${accent.id} light primary fill',
        );
        expect(
          _contrastRatio(light, onAccent(light)),
          greaterThanOrEqualTo(4.5),
          reason: '${accent.id} light primary contrast',
        );
      }
    });

    testWidgets('AdaptiveColors income/expense/warning meet 4.5:1 in light mode',
        (tester) async {
      late Color income;
      late Color expense;
      late Color warning;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(AppColors.lime),
          home: Builder(
            builder: (context) {
              income = context.income;
              expense = context.expense;
              warning = context.warning;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(_contrastRatio(income, Colors.white), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(expense, Colors.white), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(warning, Colors.white), greaterThanOrEqualTo(4.5));
    });
  });

  group('CalendarScreen privacy & compact viewport', () {
    testWidgets('masks day-cell figures when hidden and avoids Week 6 overflow',
        (tester) async {
      await AppPrefs.setBalanceHidden(true);
      addTearDown(() => AppPrefs.setBalanceHidden(false));

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final walletId = await db.createWallet(
        accountId: 1,
        name: 'Cash',
        kind: 'cash',
      );
      final cats = await db.select(db.categories).get();
      final now = DateTime.now();
      await db.addTransaction(
        TransactionsCompanion.insert(
          walletId: walletId,
          categoryId: cats.first.id,
          kind: 'expense',
          amount: 123456,
          date: DateTime(now.year, now.month, 1, 12),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MediaQuery(
            // Simulate a compact 360x700 viewport minus BottomAppBar height.
            data: const MediaQueryData(size: Size(360, 620)),
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const CalendarScreen(),
            ),
          ),
        ),
      );
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('123.456'), findsNothing);
      expect(find.text('-123.456'), findsNothing);
      expect(find.text('-•••'), findsOneWidget);
      // Expense-only days omit the redundant net line.
      expect(find.text('•••'), findsNothing);

      await disposeTrap(tester, db);
    });
  });

  group('AddTransactionSheet future date picker', () {
    testWidgets('opening date picker on a future initialDate does not assert',
        (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final walletId = await db.createWallet(
        accountId: 1,
        name: 'Cash',
        kind: 'cash',
      );
      final futureDate = DateTime.now().add(const Duration(days: 5));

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
                initialDate: futureDate,
              ),
            ),
          ),
        ),
      );
      await settle(tester);

      final dateLabel = formatDate(futureDate);
      await tester.ensureVisible(find.text(dateLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.text(dateLabel));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);

      // Dismiss dialog before teardown.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await disposeTrap(tester, db);
    });
  });

  group('SettingsScreen language picker', () {
    testWidgets('dismissing dialog does not reset English back to System',
        (tester) async {
      SharedPreferences.setMockInitialValues({'languageCode': 'en'});
      await AppPrefs.init();
      final db = AppDatabase.forTesting(NativeDatabase.memory());

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: Builder(
            builder: (context) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: const SettingsScreen(),
              );
            },
          ),
        ),
      );
      await settle(tester);

      final list = find.byType(ListView);
      await tester.scrollUntilVisible(
        find.text('Language'),
        300,
        scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Language'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      // Barrier dismiss (tap outside the dialog).
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(container.read(appLocaleProvider), 'en');
      expect(AppPrefs.languageCode, 'en');

      await disposeTrap(tester, db);
    });
  });

  group('DebtsScreen directional swipe & Undo', () {
    testWidgets('restricts swipe direction by paid status and supports Undo',
        (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final unpaidId = await db.createDebt(
        person: 'Alice',
        note: '',
        amount: 50000,
        direction: 'payable',
      );
      final paidId = await db.createDebt(
        person: 'Bob',
        note: '',
        amount: 25000,
        direction: 'payable',
      );
      await db.setDebtPaid(paidId, true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DebtsScreen(),
          ),
        ),
      );
      await settle(tester);

      final unpaidFinder = find.byWidgetPredicate(
        (w) => w is Dismissible && w.key == ValueKey(unpaidId),
      );
      final paidFinder = find.byWidgetPredicate(
        (w) => w is Dismissible && w.key == ValueKey(paidId),
      );
      final unpaidDismiss = tester.widget<Dismissible>(unpaidFinder);
      final paidDismiss = tester.widget<Dismissible>(paidFinder);
      expect(unpaidDismiss.direction, DismissDirection.startToEnd);
      expect(paidDismiss.direction, DismissDirection.endToStart);

      // Swipe unpaid debt right to mark it paid.
      await tester.drag(unpaidFinder, const Offset(400, 0));
      await settle(tester);

      expect((await db.getDebtById(unpaidId))!.isPaid, isTrue);
      expect(find.text('Undo'), findsOneWidget);

      // Tap Undo and verify it reverts to unpaid.
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect((await db.getDebtById(unpaidId))!.isPaid, isFalse);

      await disposeTrap(tester, db);
    });
  });

  group('FormSheet keyboard inset & ScreenHeader initState', () {
    testWidgets('FormSheet gets room above keyboard without overflow',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 800),
              viewInsets: EdgeInsets.only(bottom: 300),
            ),
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showFormSheet(
                    context,
                    (_) => FormSheet(
                      title: 'Title',
                      actionLabel: 'Save',
                      onAction: () {},
                      children: const [SizedBox(height: 220)],
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final sheetSize = tester.getSize(find.byType(FormSheet));
      // Before the fix, Padding(bottom: 300) sat inside the 75% (600) cap,
      // leaving only 300px total height (including header+CTA+padding) so a
      // 220px child was forced to scroll; now FormSheet reaches ~398px.
      expect(sheetSize.height, greaterThan(350));
    });

    testWidgets('ScreenHeader mounted on active tab 0 does not throw',
        (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ScreenHeader(title: 'Home', tabIndex: 0),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 18; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final shown = tester
          .widgetList<Opacity>(
            find.descendant(
              of: find.byType(ScreenHeader),
              matching: find.byType(Opacity),
            ),
          )
          .map((o) => o.opacity)
          .toList();
      expect(shown, isNotEmpty);
      expect(shown.every((o) => o == 1), isTrue);
    });
  });
}
