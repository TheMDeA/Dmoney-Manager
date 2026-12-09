import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/services/auto_backup_listener.dart';
import 'core/utils/app_locale.dart';
import 'l10n/app_localizations.dart';
import 'core/services/quick_add.dart';
import 'core/theme/app_accents.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/app_navigator.dart';
import 'features/lock/lock_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/shell/app_shell.dart';
import 'state/providers.dart';

class MoneyManagerApp extends ConsumerWidget {
  const MoneyManagerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final lockEnabled = ref.watch(lockEnabledProvider);
    final locked = ref.watch(lockedProvider);
    final accounts = ref.watch(accountsStreamProvider);
    final onboardingRestoring = ref.watch(onboardingRestoringProvider);
    final accentId = ref.watch(accentProvider);
    final languageOverride = ref.watch(appLocaleProvider);

    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // Fixed accents ignore the dynamic schemes; Material You takes
        // the OS color, falling back to lime where dynamic is unavailable.
        Color resolve(ColorScheme? dynamicScheme) {
          final accent = accentById(accentId);
          return accent.color ??
              dynamicScheme?.primary ??
              appAccents.first.color!;
        }

        return MaterialApp(
          title: 'Dmoney Manager',
          debugShowCheckedModeBanner: false,
          locale: languageOverride == null ? null : Locale(languageOverride),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorKey: appNavigatorKey,
          theme: AppTheme.light(resolve(lightDynamic)),
          darkTheme: AppTheme.dark(resolve(darkDynamic)),
          themeMode: themeMode,
          // Screens without an AppBar (e.g. Home) get their status-bar
          // icon style from here; AppBar screens use the theme's
          // AppBarTheme.systemOverlayStyle instead.
          builder: (context, child) {
            // Keep context-free formatters (formatDate, month names) on
            // the resolved app locale. localeOf here is already resolved
            // to one of supportedLocales, never the raw device locale.
            appLocaleCode = Localizations.localeOf(context).languageCode;
            final hasAccounts =
                accounts.asData?.value.isNotEmpty ?? false;
            final showLockOverlay =
                !onboardingRestoring && hasAccounts && lockEnabled && locked;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: AppTheme.overlayStyle(Theme.of(context).brightness),
              // Binds the launcher-shortcut / Quick Settings tile channel,
              // runs Drive auto backups on app enter/exit, and locks on pause.
              child: QuickAddListener(
                child: AutoBackupListener(
                  child: AppLockLifecycle(
                    child: Stack(
                      children: [
                        child!,
                        if (showLockOverlay)
                          const Positioned.fill(
                            child: PopScope(
                              canPop: false,
                              child: LockScreen(),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
          home: onboardingRestoring
              ? const OnboardingScreen()
              : accounts.when(
                  // No accounts yet -> first-launch onboarding. Existing installs that
                  // already have (seeded) accounts skip straight to the app.
                  data: (list) => list.isEmpty
                      ? const OnboardingScreen()
                      : const AppShell(),
                  loading: () => const _BootSplash(),
                  // A database that fails to open must NEVER look like a
                  // loading screen: 3.0.0 showed the splash forever when
                  // the v17->v18 migration threw (2026-11-23). Surface the
                  // error with a retry instead.
                  error: (error, _) => _BootError(
                    error: error,
                    onRetry: () => ref.invalidate(accountsStreamProvider),
                  ),
                ),
        );
      },
    );
  }
}

/// Manages re-locking the app after it moves to the background.
///
/// When [lockTimeoutProvider] is `0` (default), locks immediately on
/// [AppLifecycleState.paused]. When > 0, records the first pause
/// timestamp and starts a background timer; on [AppLifecycleState.resumed],
/// cancels the timer and locks if elapsed wall-clock time meets or
/// exceeds the timeout (or is negative from a backwards clock jump).
class AppLockLifecycle extends ConsumerStatefulWidget {
  const AppLockLifecycle({
    super.key,
    required this.child,
    this.now = DateTime.now,
  });

  final Widget child;
  final DateTime Function() now;

  @override
  ConsumerState<AppLockLifecycle> createState() => _AppLockLifecycleState();
}

class _AppLockLifecycleState extends ConsumerState<AppLockLifecycle>
    with WidgetsBindingObserver {
  DateTime? _pausedAt;
  Timer? _lockTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _clearBackgroundState();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _clearBackgroundState() {
    _lockTimer?.cancel();
    _lockTimer = null;
    _pausedAt = null;
  }

  void _onBackgroundTimerExpired() {
    _lockTimer = null;
    final pausedAt = _pausedAt;
    if (!mounted || pausedAt == null) return;
    if (!ref.read(lockEnabledProvider) || ref.read(lockedProvider)) {
      _pausedAt = null;
      return;
    }
    final timeoutSeconds = ref.read(lockTimeoutProvider);
    final timeout = Duration(seconds: timeoutSeconds);
    final elapsed = widget.now().difference(pausedAt);
    if (timeoutSeconds <= 0 || elapsed.isNegative || elapsed >= timeout) {
      _pausedAt = null;
      ref.read(lockedProvider.notifier).lock();
    } else {
      _lockTimer = Timer(timeout - elapsed, _onBackgroundTimerExpired);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      if (!ref.read(lockEnabledProvider) || ref.read(lockedProvider)) {
        _clearBackgroundState();
        return;
      }
      final timeoutSeconds = ref.read(lockTimeoutProvider);
      if (timeoutSeconds <= 0) {
        _clearBackgroundState();
        ref.read(lockedProvider.notifier).lock();
        return;
      }
      // Keep the initial pause time if `paused` fires again before
      // `resumed`, so repeated pause callbacks cannot extend the window.
      _pausedAt ??= widget.now();
      _lockTimer ??= Timer(
        Duration(seconds: timeoutSeconds),
        _onBackgroundTimerExpired,
      );
    } else if (state == AppLifecycleState.resumed) {
      _lockTimer?.cancel();
      _lockTimer = null;
      final pausedAt = _pausedAt;
      _pausedAt = null;
      if (pausedAt == null ||
          !ref.read(lockEnabledProvider) ||
          ref.read(lockedProvider)) {
        return;
      }
      final timeoutSeconds = ref.read(lockTimeoutProvider);
      final elapsed = widget.now().difference(pausedAt);
      if (timeoutSeconds <= 0 ||
          elapsed.isNegative ||
          elapsed >= Duration(seconds: timeoutSeconds)) {
        ref.read(lockedProvider.notifier).lock();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(lockEnabledProvider, (_, enabled) {
      if (!enabled) _clearBackgroundState();
    });
    ref.listen<bool>(lockedProvider, (_, locked) {
      if (locked) _clearBackgroundState();
    });
    return widget.child;
  }
}

/// Minimal brand splash shown while the database opens.
class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Center(
        child: Text(
          'Dmoney',
          style: TextStyle(
            color: context.accent,
            fontSize: 32,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
        ),
      ),
    );
  }
}

/// Shown when the database fails to open (e.g. a migration throws):
/// the raw error, so the cause is visible, plus a retry. Never a
/// second splash — a failed open must not look like a slow one.
class _BootError extends StatelessWidget {
  const _BootError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Dmoney',
                style: TextStyle(
                  color: context.accent,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                "Couldn't open your books.",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                error.toString(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ),
    );
  }
}
