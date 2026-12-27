import 'package:drift/drift.dart' hide Column, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/stats/stats_screen.dart';
import 'package:dmoney_manager/core/widgets/glass_card.dart';
import 'package:dmoney_manager/state/providers.dart';

/// Smoke test for the Stats stream restructure (audit #1): the screen
/// hoists its query streams into state and shares two of them between
/// sections (broadcast). This pumps the real screen over an in-memory
/// DB, then shifts the month — which rebinds every stream — and makes
/// sure everything renders without a double-subscription or a crash.
///
/// The month shift is invoked through the button's onPressed rather
/// than a gesture tap: in this sandbox the gesture + haptics path
/// stalls the fake-async test zone after a stream rebind.
void main() {
  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final account = await db.addAccount(AccountsCompanion.insert(
        name: 'Personal', kind: 'personal', colorHex: const Value('#FF0000')));
    final walletId = await db.createWallet(
        accountId: account, name: 'Bank', kind: 'bank', initialAmount: 100000);
    final expenseCat = await (db.select(db.categories)
          ..where((c) => c.kind.equals('expense'))
          ..limit(1))
        .getSingle();
    await db.addTransaction(TransactionsCompanion.insert(
      walletId: walletId,
      categoryId: expenseCat.id,
      kind: 'expense',
      amount: 25000,
      date: DateTime.now(),
    ));
  });

  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('stats renders all sections and survives a month shift',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MaterialApp(localizationsDelegates: AppLocalizations.localizationsDelegates, supportedLocales: AppLocalizations.supportedLocales, home: StatsScreen()),
    ));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Balance'), findsOneWidget);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Spending by category'), findsOneWidget);
    expect(find.text('Net worth'), findsOneWidget);

    // Month shift rebinds every stream (new month key) — must not throw
    // and must keep rendering.
    tester
        .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.chevron_right))
        .onPressed!();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Spending by category'), findsOneWidget);

    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left))
        .onPressed!();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Net worth'), findsOneWidget);

    // Unmount inside the test and pump once: disposing a StreamBuilder
    // makes drift schedule a zero-duration cleanup timer, and the
    // harness fails the test if any timer is still pending when IT
    // disposes the tree after the body.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('net worth: unique month labels, pill names its baseline',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MaterialApp(localizationsDelegates: AppLocalizations.localizationsDelegates, supportedLocales: AppLocalizations.supportedLocales, home: StatsScreen()),
    ));
    await settle(tester);
    expect(tester.takeException(), isNull);

    final card = find.ancestor(
      of: find.text('Total net worth'),
      matching: find.byType(GlassCard),
    );
    expect(card, findsOneWidget);
    Finder inCard(Finder f) => find.descendant(of: card, matching: f);

    // The fixture: balance 100.000 until this month's 25.000 expense.
    // Net worth's first window month is 5 months back; the old half-step
    // axis printed its label twice ("Jun Jun").
    final now = DateTime.now();
    String short(DateTime d) => DateFormat.MMM('en').format(d);
    final firstLabel = short(DateTime(now.year, now.month - 5));
    expect(inCard(find.text(firstLabel)), findsOneWidget);
    expect(inCard(find.text(short(now))), findsOneWidget);

    // Delta is last vs first month of the window (-25.000 on 100.000)
    // and the pill says so, with the English decimal point.
    expect(inCard(find.textContaining('-25.0%')), findsOneWidget);
    expect(inCard(find.textContaining('vs $firstLabel')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('net worth pill never overflows at phone width',
      (tester) async {
    // A 400dp-wide surface (typical phone) and magnitudes mirroring a
    // real report: 8-digit total, 7-digit negative delta. The pill used
    // to be pushed off the card's right edge in a plain Row.
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final account = await (db.select(db.accounts)..limit(1)).getSingle();
    final expenseCat = await (db.select(db.categories)
          ..where((c) => c.kind.equals('expense'))
          ..limit(1))
        .getSingle();
    final big = await db.createWallet(
      accountId: account.id,
      name: 'Big',
      kind: 'bank',
      initialAmount: 93238663,
    );
    await db.addTransaction(TransactionsCompanion.insert(
      walletId: big,
      categoryId: expenseCat.id,
      kind: 'expense',
      amount: 1389067,
      date: DateTime.now(),
    ));

    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MaterialApp(localizationsDelegates: AppLocalizations.localizationsDelegates, supportedLocales: AppLocalizations.supportedLocales, home: StatsScreen()),
    ));
    await settle(tester);

    await tester.ensureVisible(find.text('Total net worth'));
    await settle(tester);
    // Any RenderFlex overflow in the header row lands here as an error.
    expect(tester.takeException(), isNull);

    // The full pill text, baseline included, is present and unclipped.
    // Combined with the fixture wallet: total 91.924.596, first window
    // month 93.338.663 -> delta -1.414.067 = -1.5%.
    final now = DateTime.now();
    final firstLabel =
        DateFormat.MMM('en').format(DateTime(now.year, now.month - 5));
    expect(find.textContaining('vs $firstLabel'), findsOneWidget);
    expect(find.textContaining('-1.5%'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets(
      'opening/ending balance match cash-basis non-paylater totals across months',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final account = await (db.select(db.accounts)..limit(1)).getSingle();
    final bank = (await db.select(db.wallets).get())
        .firstWhere((w) => w.kind == 'bank');
    final incomeCat = await (db.select(db.categories)
          ..where((c) => c.kind.equals('income'))
          ..limit(1))
        .getSingle();
    final expenseCat = await (db.select(db.categories)
          ..where((c) => c.kind.equals('expense'))
          ..limit(1))
        .getSingle();
    final paylaterId = await db.createWallet(
      accountId: account.id,
      name: 'SpayLater',
      kind: 'paylater',
      initialAmount: 0,
      dueDay: 15,
    );

    final now = DateTime.now();
    final txDate = DateTime(now.year, now.month, now.day);
    // +500.000 income on Bank
    await db.addTransaction(TransactionsCompanion.insert(
      walletId: bank.id,
      categoryId: incomeCat.id,
      kind: 'income',
      amount: 500000,
      date: txDate,
    ));
    // -300.000 purchase on Paylater (borrowing only, excluded from cash-basis)
    await db.addTransaction(TransactionsCompanion.insert(
      walletId: paylaterId,
      categoryId: expenseCat.id,
      kind: 'expense',
      amount: 300000,
      date: txDate,
    ));
    // -100.000 Paylater repayment from Bank -> Paylater (cash-basis expense)
    await db.addTransfer(
      fromWalletId: bank.id,
      toWalletId: paylaterId,
      amount: 100000,
      date: txDate,
    );

    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: StatsScreen(),
      ),
    ));
    await settle(tester);
    expect(tester.takeException(), isNull);

    final balanceCard = find.ancestor(
      of: find.text('Ending balance'),
      matching: find.byType(GlassCard),
    );
    final overviewCard = find.ancestor(
      of: find.text('Show more').first,
      matching: find.byType(GlassCard),
    );
    final netWorthCard = find.ancestor(
      of: find.text('Total net worth'),
      matching: find.byType(GlassCard),
    );

    // Cash-basis Overview: Income 500k, Expense 25k + 100k = 125k, Total 375k.
    expect(
      find.descendant(of: overviewCard, matching: find.text('Rp 500.000')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: overviewCard, matching: find.text('-Rp 125.000')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: overviewCard, matching: find.text('+Rp 375.000')),
      findsOneWidget,
    );

    // Cash-basis Balance card: Opening 100k + Total 375k = Ending 475k
    // (matches Bank's combinedBalance, excluding -200k Paylater debt).
    expect(
      find.descendant(of: balanceCard, matching: find.text('Rp 100.000')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: balanceCard, matching: find.text('Rp 475.000')),
      findsOneWidget,
    );

    // Net worth card still reflects total net worth (475k Bank - 200k Paylater = 275k).
    expect(
      find.descendant(of: netWorthCard, matching: find.text('Rp 275.000')),
      findsOneWidget,
    );

    // Shifting to previous month reconstructs both Opening & Ending as 100k
    // via cash-basis _afterStream (ignoring the -300k Paylater purchase).
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left))
        .onPressed!();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(of: balanceCard, matching: find.text('Rp 100.000')),
      findsNWidgets(2),
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
