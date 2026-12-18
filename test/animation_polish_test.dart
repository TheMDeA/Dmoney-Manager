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

  group('CountUpBalance count-up & privacy toggle', () {
    testWidgets(
      'counts up on balance changes and counts down to dot mask when hidden',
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

        expect(find.text('Rp 103.011.647'), findsOneWidget);

        // Delta animates cleanly mid-flight and settles on new balance.
        setHostState(() => amount = 102961647);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(find.text('Rp 102.961.647'), findsOneWidget);

        // Hiding counts down to 0 and lands on the dot mask.
        setHostState(() => hidden = true);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.text('${currentCurrency.symbol} ••••••••'), findsOneWidget);

        // Revealing counts back up to the balance.
        setHostState(() => hidden = false);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.text('Rp 102.961.647'), findsOneWidget);
      },
    );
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
