import 'package:dmoney_manager/core/widgets/form_sheet.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/supabase_auth_service.dart';
import '../../core/services/update_service.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/utils/haptics.dart';
import '../../core/widgets/pressable.dart';
import '../budgets/budgets_screen.dart';
import '../calendar/calendar_screen.dart';
import '../home/home_screen.dart';
import '../settings/settings_screen.dart';
import '../settings/update_sheet.dart';
import '../stats/stats_screen.dart';
import '../transactions/add_transaction_sheet.dart';
import '../transactions/transfer_sheet.dart';
import '../tour/feature_tour_screen.dart';
import '../wallets/wallets_screen.dart';
import '../../core/services/app_prefs.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';

/// Bottom navigation with a center-docked FAB opening the add-transaction sheet.
///
/// Adjacent tab switches animate horizontally via [PageView], while
/// non-adjacent jumps (distance > 1) jump the controller and cross-fade/glide
/// the target page in directly without flashing intermediate tabs; external
/// jumps (e.g. goal spotlight → Budgets) animate through the same path.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with SingleTickerProviderStateMixin {
  /// Timestamp of the last back press on the Home tab, for the
  /// double-press-to-exit guard.
  DateTime? _lastBackPress;
  AppDatabase? _streamDb;
  late Stream<SyncStateData?> _syncStateStream;
  late Stream<List<SyncConflict>> _conflictsStream;
  late Stream<List<SyncDeadLetter>> _deadLettersStream;

  late final AnimationController _jumpCtrl = AnimationController(
    vsync: this,
    duration: AppMotion.normal,
    value: 1.0,
  )
    ..addListener(() {
      if (mounted) setState(() {});
    })
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _jumpFrom = null;
        _jumpTo = null;
      }
    });
  int? _jumpFrom;
  int? _jumpTo;
  int _jumpDir = 1;

  void _syncStreams(AppDatabase db) {
    if (identical(_streamDb, db)) return;
    _streamDb = db;
    _syncStateStream = db.watchSyncState();
    _conflictsStream = db.watchSyncConflicts();
    _deadLettersStream = db.watchDeadLetters();
  }

  static const _screens = <Widget>[
    _KeepAliveTab(child: HomeScreen()),
    _KeepAliveTab(child: WalletsScreen()),
    _KeepAliveTab(child: CalendarScreen()),
    _KeepAliveTab(child: StatsScreen()),
    _KeepAliveTab(child: BudgetsScreen()),
    _KeepAliveTab(child: SettingsScreen()),
  ];

  late final PageController _pageController;

  /// Continuous page position, driving the nav icon animations so they
  /// track the page (tap or swipe) instead of popping after it settles.
  double _page = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: ref.read(tabIndexProvider));
    _page = _pageController.initialPage.toDouble();
    _pageController.addListener(_onPageScroll);
    // Fresh installs land here right after onboarding -> show the tour once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (FeatureTourScreen.pendingFromOnboarding) {
        FeatureTourScreen.pendingFromOnboarding = false;
        if (mounted) FeatureTourScreen.show(context);
      }
      // Silent daily update check; a dismissible snackbar on new versions.
      _autoCheckUpdate();
    });
  }

  /// Runs the daily auto update check and surfaces a new version with a
  /// snackbar (never a blocking dialog). Failures stay silent.
  Future<void> _autoCheckUpdate() async {
    final info = await maybeAutoCheckUpdate();
    if (info == null || !mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final controller = ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.shellUpdateAvailable(info.version)),
        action: SnackBarAction(
          label: l10n.shellView,
          onPressed: () {
            if (mounted) showUpdateSheet(context, info);
          },
        ),
        duration: const Duration(seconds: 8),
        // Action snackbars persist by default; the snooze-on-timeout
        // logic below needs the timeout to actually happen.
        persist: false,
      ),
    );
    // Don't nag: swiping away or timing out snoozes this version.
    controller.closed.then((reason) {
      if (reason != SnackBarClosedReason.action) {
        AppPrefs.setDismissedUpdateVersion(info.version);
      }
    });
  }

  void _onPageScroll() {
    final p = _pageController.page;
    if (p != null && (p - _page).abs() > 0.0001) {
      setState(() => _page = p);
    }
  }

  @override
  void dispose() {
    _jumpCtrl.dispose();
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    if (!_pageController.hasClients) return;
    final current = _pageController.page?.round() ?? 0;
    if (current == index) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _jumpFrom = null;
      _jumpTo = null;
      _jumpCtrl.value = 1.0;
      _pageController.jumpToPage(index);
      return;
    }
    if ((index - current).abs() <= 1) {
      _jumpFrom = null;
      _jumpTo = null;
      _jumpCtrl.value = 1.0;
      _pageController.animateToPage(
        index,
        duration: AppMotion.normal,
        curve: AppMotion.enter,
      );
      return;
    }
    _jumpFrom = current;
    _jumpTo = index;
    _jumpDir = index > current ? 1 : -1;
    _pageController.jumpToPage(index);
    _jumpCtrl.forward(from: 0);
  }

  void _openQuickAddMenu(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    Haptics.medium();
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      sheetAnimationStyle: AppMotion.sheetAnimationStyle,
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                l10n.fabQuickActions,
                style: Theme.of(sheetCtx).textTheme.titleSmall?.copyWith(
                  color: sheetCtx.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          ListTile(
            leading: Icon(Icons.arrow_upward_rounded, color: sheetCtx.expense),
            title: Text(l10n.txAddExpense),
            onTap: () {
              Navigator.pop(sheetCtx);
              showSnackSheet(
                context,
                (_) => const AddTransactionSheet(initialKind: 'expense'),
              );
            },
          ),
          ListTile(
            leading: Icon(Icons.arrow_downward_rounded, color: sheetCtx.income),
            title: Text(l10n.txAddIncome),
            onTap: () {
              Navigator.pop(sheetCtx);
              showSnackSheet(
                context,
                (_) => const AddTransactionSheet(initialKind: 'income'),
              );
            },
          ),
          ListTile(
            leading: Icon(Icons.swap_horiz_rounded, color: sheetCtx.accent),
            title: Text(l10n.txTransfer),
            onTap: () {
              Navigator.pop(sheetCtx);
              showSnackSheet(context, (_) => const TransferSheet());
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    _syncStreams(db);
    // External tab jumps (quick actions, deep links) animate like taps.
    ref.listen<int>(tabIndexProvider, (_, next) => _goTo(next));

    final pageView = PageView(
      controller: _pageController,
      physics: const NeverScrollableScrollPhysics(),
      onPageChanged: (i) => ref.read(tabIndexProvider.notifier).go(i),
      children: _screens,
    );
    final jumpDone = _jumpCtrl.value >= 1.0;
    final jumpT = AppMotion.enter.transform(_jumpCtrl.value);
    final body = Opacity(
      opacity: jumpDone ? 1.0 : (0.25 + 0.75 * jumpT).clamp(0.0, 1.0),
      child: FractionalTranslation(
        translation: jumpDone
            ? Offset.zero
            : Offset(0.05 * _jumpDir * (1.0 - jumpT), 0),
        child: pageView,
      ),
    );

    // Double-press back to exit: back on a non-home tab returns to Home
    // first; on Home, the first press warns and the second (within
    // 2 seconds) exits. Pushed routes and sheets pop normally — this
    // only guards the root.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (ref.read(tabIndexProvider) != 0) {
          ref.read(tabIndexProvider.notifier).go(0);
          return;
        }
        final now = DateTime.now();
        if (_lastBackPress != null &&
            now.difference(_lastBackPress!) < const Duration(seconds: 2)) {
          SystemNavigator.pop();
        } else {
          _lastBackPress = now;
          Haptics.light();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(l10n.shellPressBackAgain),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      },
      child: Scaffold(
        body: body,
        // Hide the add-transaction FAB on Settings (tab 5) so it never
        // covers settings rows; keep the center Spacer in the BottomAppBar
        // so tab positions stay stable across tab switches.
        floatingActionButton: ref.watch(tabIndexProvider) == 5
            ? null
            : Pressable(
                pressedScale: 0.92,
                child: GestureDetector(
                  onLongPress: () => _openQuickAddMenu(context),
                  child: Builder(
                    builder: (ctx) {
                      final isDark =
                          Theme.of(ctx).brightness == Brightness.dark;
                      final scheme = Theme.of(ctx).colorScheme;
                      final ringColor = isDark
                          ? scheme.surfaceContainer
                          : Colors.white;
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: ringColor, width: 3),
                          boxShadow: [
                            BoxShadow(
                              color: ctx.accent.withValues(
                                alpha: isDark ? 0.28 : 0.36,
                              ),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.28 : 0.08,
                              ),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: FloatingActionButton(
                          elevation: 0,
                          focusElevation: 0,
                          hoverElevation: 0,
                          highlightElevation: 0,
                          tooltip: l10n.txAddTransaction,
                          onPressed: () {
                            Haptics.select();
                            showSnackSheet(
                              context,
                              (_) => const AddTransactionSheet(),
                            );
                          },
                          child: const Icon(Icons.add, size: 28),
                        ),
                      );
                    },
                  ),
                ),
              ),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
        bottomNavigationBar: StreamBuilder(
          stream: _syncStateStream,
          builder: (context, _) => StreamBuilder(
            stream: _conflictsStream,
            builder: (context, conflictsSnap) => StreamBuilder(
              stream: _deadLettersStream,
              builder: (context, deadSnap) {
                final hasSyncError =
                    SupabaseAuthService.isSignedIn &&
                    AppPrefs.syncFailureMode != null;
                final hasAttention =
                    (conflictsSnap.data?.isNotEmpty ?? false) ||
                    (deadSnap.data?.isNotEmpty ?? false);
                final Color? settingsBadgeColor = hasSyncError
                    ? context.expense
                    : hasAttention
                    ? context.warning
                    : null;
                final isSettingsTab = ref.watch(tabIndexProvider) == 5;
                final isDark =
                    Theme.of(context).brightness == Brightness.dark;
                final scheme = Theme.of(context).colorScheme;
                const navRadius = BorderRadius.vertical(
                  top: Radius.circular(24),
                );
                return DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: navRadius,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.34 : 0.08,
                        ),
                        blurRadius: 18,
                        offset: const Offset(0, -4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: navRadius,
                    child: BottomAppBar(
                      color: isDark ? scheme.surfaceContainer : Colors.white,
                      surfaceTintColor: Colors.transparent,
                      elevation: 0,
                      shape: isSettingsTab
                          ? null
                          : const CircularNotchedRectangle(),
                      notchMargin: 8,
                      padding: EdgeInsets.zero,
                      child: Row(
                        children: [
                          _navItem(
                            0,
                            Icons.home_outlined,
                            Icons.home,
                            l10n.shellHome,
                          ),
                          _navItem(
                            1,
                            Icons.wallet_outlined,
                            Icons.wallet,
                            l10n.shellWallets,
                          ),
                          _navItem(
                            2,
                            Icons.calendar_month_outlined,
                            Icons.calendar_month,
                            l10n.shellCalendar,
                          ),
                          const Spacer(),
                          _navItem(
                            3,
                            Icons.pie_chart_outline,
                            Icons.pie_chart,
                            l10n.shellStats,
                          ),
                          _navItem(
                            4,
                            Icons.savings_outlined,
                            Icons.savings,
                            l10n.shellBudgets,
                          ),
                          _navItem(
                            5,
                            Icons.settings_outlined,
                            Icons.settings,
                            l10n.shellSettings,
                            badgeColor: settingsBadgeColor,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(
    int index,
    IconData icon,
    IconData activeIcon,
    String label, {
    Color? badgeColor,
  }) {
    // 1 when this tab is the current page, fading to 0 one page away.
    // During a non-adjacent jump, cross-fade straight between source and
    // destination tabs so intermediate icons never flash in passing.
    final double t;
    if (_jumpFrom != null && _jumpTo != null && _jumpCtrl.isAnimating) {
      final curved = AppMotion.enter.transform(_jumpCtrl.value);
      if (index == _jumpTo) {
        t = curved;
      } else if (index == _jumpFrom) {
        t = 1.0 - curved;
      } else {
        t = 0.0;
      }
    } else {
      t = (1 - (_page - index).abs()).clamp(0.0, 1.0);
    }
    final scheme = Theme.of(context).colorScheme;
    final color = Color.lerp(
      scheme.onSurface.withValues(alpha: 0.5),
      scheme.primary,
      t,
    )!;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
        onTap: () {
          Haptics.select();
          if (ref.read(tabIndexProvider) == index) {
            ref.read(tabReselectProvider.notifier).trigger(index);
          } else {
            ref.read(tabIndexProvider.notifier).go(index);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.13 * t),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Transform.scale(
                  scale: 1 + 0.1 * t,
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Opacity(
                          opacity: 1 - t,
                          child: Icon(icon, color: color, size: 22),
                        ),
                        Opacity(
                          opacity: t,
                          child: Icon(activeIcon, color: color, size: 22),
                        ),
                        if (badgeColor != null)
                          Positioned(
                            right: -2,
                            top: -2,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: badgeColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: color,
                  fontWeight: t >= 0.5 ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeepAliveTab extends StatefulWidget {
  const _KeepAliveTab({required this.child});

  final Widget child;

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
