import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/app.dart';
import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/settings/settings_screen.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';

void main() {
  setUpAll(() {
    PackageInfo.setMockInitialValues(
      appName: 'Dmoney Manager',
      packageName: 'com.dmoney.manager',
      version: '3.1.5',
      buildNumber: '102',
      buildSignature: '',
    );
  });

  group('AppPrefs.lockTimeoutSeconds', () {
    test('defaults to 0, persists valid options, and falls back on invalid values', () async {
      SharedPreferences.setMockInitialValues({});
      await AppPrefs.init();
      expect(AppPrefs.lockTimeoutSeconds, 0);

      for (final seconds in AppPrefs.lockTimeoutOptions) {
        await AppPrefs.setLockTimeoutSeconds(seconds);
        expect(AppPrefs.lockTimeoutSeconds, seconds);
      }

      await AppPrefs.setLockTimeoutSeconds(-5);
      expect(AppPrefs.lockTimeoutSeconds, 0);

      await AppPrefs.setLockTimeoutSeconds(42);
      expect(AppPrefs.lockTimeoutSeconds, 0);

      SharedPreferences.setMockInitialValues({'lockTimeoutSeconds': 999});
      await AppPrefs.init();
      expect(AppPrefs.lockTimeoutSeconds, 0);
    });
  });

  group('AppLockLifecycle', () {
    Future<ProviderContainer> pumpLifecycle(
      WidgetTester tester, {
      required DateTime Function() now,
      bool lockEnabled = true,
      int timeoutSeconds = 0,
    }) async {
      SharedPreferences.setMockInitialValues({
        'lockEnabled': lockEnabled,
        'lockTimeoutSeconds': timeoutSeconds,
      });
      await AppPrefs.init();
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          child: Builder(
            builder: (context) {
              container = ProviderScope.containerOf(context);
              return AppLockLifecycle(
                now: now,
                child: const SizedBox.shrink(),
              );
            },
          ),
        ),
      );
      container.read(lockedProvider.notifier).unlock();
      await tester.pump();
      expect(container.read(lockedProvider), isFalse);
      return container;
    }

    testWidgets('locks immediately on paused when timeout is 0', (tester) async {
      final now = DateTime(2026, 12, 8, 12, 0, 0);
      final container = await pumpLifecycle(
        tester,
        now: () => now,
        timeoutSeconds: 0,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      expect(container.read(lockedProvider), isTrue);
    });

    testWidgets('does not lock on paused or resume before timeout expires', (tester) async {
      var now = DateTime(2026, 12, 8, 12, 0, 0);
      final container = await pumpLifecycle(
        tester,
        now: () => now,
        timeoutSeconds: 60,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(container.read(lockedProvider), isFalse);

      now = now.add(const Duration(seconds: 59));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(container.read(lockedProvider), isFalse);
    });

    testWidgets('locks on resume when wall-clock elapsed meets timeout even without timer tick', (tester) async {
      var now = DateTime(2026, 12, 8, 12, 0, 0);
      final container = await pumpLifecycle(
        tester,
        now: () => now,
        timeoutSeconds: 60,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(container.read(lockedProvider), isFalse);

      now = now.add(const Duration(seconds: 60));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(container.read(lockedProvider), isTrue);
    });

    testWidgets('background timer locks app once timeout duration elapses', (tester) async {
      var now = DateTime(2026, 12, 8, 12, 0, 0);
      final container = await pumpLifecycle(
        tester,
        now: () => now,
        timeoutSeconds: 30,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(container.read(lockedProvider), isFalse);

      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      expect(container.read(lockedProvider), isTrue);
    });

    testWidgets('repeated paused events do not extend the initial timeout window', (tester) async {
      var now = DateTime(2026, 12, 8, 12, 0, 0);
      final container = await pumpLifecycle(
        tester,
        now: () => now,
        timeoutSeconds: 30,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      now = now.add(const Duration(seconds: 20));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(container.read(lockedProvider), isFalse);

      now = now.add(const Duration(seconds: 15));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(container.read(lockedProvider), isTrue);
    });

    testWidgets('backwards clock jump fails closed and locks on resume', (tester) async {
      var now = DateTime(2026, 12, 8, 12, 0, 100);
      final container = await pumpLifecycle(
        tester,
        now: () => now,
        timeoutSeconds: 60,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(container.read(lockedProvider), isFalse);

      now = now.subtract(const Duration(seconds: 10));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(container.read(lockedProvider), isTrue);
    });

    testWidgets('never locks when lockEnabled is false', (tester) async {
      var now = DateTime(2026, 12, 8, 12, 0, 0);
      final container = await pumpLifecycle(
        tester,
        now: () => now,
        lockEnabled: false,
        timeoutSeconds: 30,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      now = now.add(const Duration(seconds: 120));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(container.read(lockedProvider), isFalse);
    });
  });

  group('SettingsScreen Auto-lock timeout picker', () {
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

    testWidgets('hides Auto-lock timeout when password protection is off', (tester) async {
      SharedPreferences.setMockInitialValues({'lockEnabled': false});
      await AppPrefs.init();
      final db = AppDatabase.forTesting(NativeDatabase.memory());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SettingsScreen(),
          ),
        ),
      );
      await settle(tester);

      final list = find.byType(ListView);
      await tester.scrollUntilVisible(
        find.text('Password protection'),
        300,
        scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Auto-lock timeout'), findsNothing);
      await disposeTrap(tester, db);
    });

    testWidgets('shows Auto-lock timeout when enabled and persists selected option', (tester) async {
      SharedPreferences.setMockInitialValues({'lockEnabled': true});
      await AppPrefs.init();
      final db = AppDatabase.forTesting(NativeDatabase.memory());

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: Builder(
            builder: (context) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(
                locale: Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: SettingsScreen(),
              );
            },
          ),
        ),
      );
      await settle(tester);

      final list = find.byType(ListView);
      await tester.scrollUntilVisible(
        find.text('Auto-lock timeout'),
        300,
        scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Auto-lock timeout'), findsOneWidget);
      expect(find.text('Immediately'), findsOneWidget);

      await tester.tap(find.text('Auto-lock timeout'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('5 minutes'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(AppPrefs.lockTimeoutSeconds, 300);
      expect(container.read(lockTimeoutProvider), 300);
      expect(find.text('5 minutes'), findsOneWidget);

      await disposeTrap(tester, db);
    });
  });
}
