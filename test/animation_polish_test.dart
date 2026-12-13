import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/utils/formatters.dart';
import 'package:dmoney_manager/core/widgets/count_up_balance.dart';
import 'package:dmoney_manager/core/widgets/glass_card.dart';
import 'package:dmoney_manager/core/widgets/pressable.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/shell/app_shell.dart';
import 'package:dmoney_manager/features/transactions/widgets/month_selector.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
    await initializeDateFormatting();
  });

  group('CountUpBalance odometer & privacy flip', () {
    testWidgets(
      'rolls changed digits via odometer and masks directly without counting through zero',
      (tester) async {
        var amount = 103011647;
        var hidden = false;
        late void Function(VoidCallback) setHostState;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  setHostState = setState;
                  return CountUpBalance(amount: amount, hidden: hidden);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.bySemanticsLabel('Rp 103.011.647'), findsOneWidget);
        expect(find.byKey(const ValueKey('visible-odometer')), findsOneWidget);

        // Delta rolls cleanly mid-flight and settles on new balance.
        setHostState(() => amount = 102961647);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Rp 102.961.647'), findsOneWidget);

        // Hiding switches straight to dot mask without counting down to Rp 0.
        setHostState(() => hidden = true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.bySemanticsLabel('${currentCurrency.symbol} ••••••••'), findsOneWidget);
        expect(find.text('Rp 0'), findsNothing);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('masked')), findsOneWidget);
        expect(find.text('${currentCurrency.symbol} ••••••••'), findsOneWidget);
      },
    );

    testWidgets('honors disableAnimations by rendering static text', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: CountUpBalance(amount: 500000, hidden: false),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('visible-static')), findsOneWidget);
      expect(find.byKey(const ValueKey('visible-odometer')), findsNothing);
      expect(find.bySemanticsLabel('Rp 500.000'), findsOneWidget);
    });
  });

  group('GlassCard & Pressable', () {
    testWidgets('wraps tappable GlassCard in Pressable and respects reduced motion', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                GlassCard(onTap: () {}, child: const Text('Tappable card')),
                const GlassCard(child: Text('Static card')),
              ],
            ),
          ),
        ),
      );

      expect(
        find.descendant(
          of: find.byType(GlassCard).first,
          matching: find.byType(Pressable),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(GlassCard).last,
          matching: find.byType(Pressable),
        ),
        findsNothing,
      );

      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(body: Pressable(child: Text('Reduced'))),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(Pressable),
          matching: find.byType(Transform),
        ),
        findsNothing,
      );
    });
  });

  group('MonthSelector directional transition', () {
    testWidgets('slides forward and backward and respects disableAnimations', (
      tester,
    ) async {
      var month = DateTime(2026, 12);
      late void Function(VoidCallback) setHostState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return MonthSelector(
                  month: month,
                  onShift: (d) =>
                      setState(() => month = DateTime(month.year, month.month + d)),
                  onPick: () {},
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dec 2026'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(find.text('Jan 2027'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
      expect(find.text('Dec 2026'), findsOneWidget);

      // With animations disabled, transitions snap immediately.
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  setHostState = setState;
                  return MonthSelector(
                    month: month,
                    onShift: (d) => setHostState(
                      () => month = DateTime(month.year, month.month + d),
                    ),
                    onPick: () {},
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pump();
      expect(find.text('Nov 2026'), findsOneWidget);
    });
  });

  group('AppShell non-adjacent tab jump', () {
    testWidgets(
      'cross-fades non-adjacent jump directly without lighting intermediate nav tabs',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2600);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        await db.addAccount(
          AccountsCompanion.insert(name: 'Personal', kind: 'personal'),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AppShell(),
            ),
          ),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);

        // Jump from Home (0) to Settings (5).
        await tester.tap(find.text('Settings').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Intermediate tab icon (Wallets active filled icon) stays inactive
        // while Settings fades in directly.
        final walletsActiveOpacity = tester.widget<Opacity>(
          find.ancestor(
            of: find.byIcon(Icons.wallet),
            matching: find.byType(Opacity),
          ),
        );
        final settingsActiveOpacity = tester.widget<Opacity>(
          find.ancestor(
            of: find.byIcon(Icons.settings),
            matching: find.byType(Opacity),
          ),
        );
        expect(walletsActiveOpacity.opacity, 0.0);
        expect(settingsActiveOpacity.opacity, greaterThan(0.0));

        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);
        expect(find.text('Categories'), findsOneWidget);

        // Adjacent jump (5 -> 4) also works cleanly via PageView slide.
        await tester.tap(find.text('Budgets').last);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
        await db.close();
      },
    );
  });
}
