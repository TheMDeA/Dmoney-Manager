import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import '../../core/services/sync_refresh.dart';
import '../../core/theme/app_motion.dart';
import '../../core/widgets/coin_refresh_indicator.dart';
import '../../core/widgets/entrance.dart';
import '../../core/widgets/app_page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/ambient_glow.dart';
import '../../core/widgets/screen_header.dart';
import '../../core/widgets/scroll_edge_fade.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/paylater.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/count_up_money.dart';
import '../../core/widgets/glass_card.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import '../transactions/add_transaction_sheet.dart';
import '../transactions/transfer_sheet.dart';
import '../../core/widgets/form_sheet.dart';
import 'arrange_wallets_screen.dart';
import 'paylater_dashboard_screen.dart';
import 'wallet_brands.dart';
import 'wallet_detail_screen.dart';
import 'wallet_form_sheet.dart';
import 'widgets/wallet_badge.dart';

/// Wallets grouped under a Personal / Work / Family account switcher,
/// rendered as a fanned card stack. Tapping a card focuses it: it slides
/// to the front and expands with quick actions and recent transactions.
class WalletsScreen extends ConsumerStatefulWidget {
  const WalletsScreen({super.key});

  @override
  ConsumerState<WalletsScreen> createState() => _WalletsScreenState();
}

class _WalletsScreenState extends ConsumerState<WalletsScreen> {
  final _scrollController = ScrollController();
  bool _scrolled = false;

  void _onScroll() {
    final next = _scrollController.hasClients && _scrollController.offset > 4;
    if (next != _scrolled) setState(() => _scrolled = next);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final selectedAccount = ref.watch(selectedAccountProvider);
    final hidden = ref.watch(balanceHiddenProvider);

    ref.listen<({int tab, int seq})>(tabReselectProvider, (_, next) {
      if (next.tab == 1 && _scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: AppMotion.normal,
          curve: AppMotion.enter,
        );
      }
    });

    return Scaffold(
      body: AmbientGlow(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PinnedHeaderSurface(
              elevated: _scrolled,
              padding: const EdgeInsets.only(bottom: 4),
              child: ScreenHeader(
                title: l10n.walletTitle,
                tabIndex: 1,
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: l10n.walletArrangeWallets,
                      onPressed: () {
                        Haptics.select();
                        ArrangeWalletsScreen.open(context);
                      },
                      icon: const Icon(Icons.reorder),
                    ),
                    IconButton(
                      tooltip: l10n.walletAddWallet,
                      onPressed: () {
                        Haptics.select();
                        _addWalletDialog(context, ref);
                      },
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ScrollEdgeFade(
                active: _scrolled,
                child: StreamBuilder<List<Account>>(
                stream: db.watchAccounts(),
                builder: (context, accSnap) {
                  final accounts = accSnap.data ?? const <Account>[];
                  return StreamBuilder<List<Wallet>>(
                    stream: db.watchWallets(accountId: selectedAccount),
                    builder: (context, walSnap) {
                      final wallets = walSnap.data ?? const <Wallet>[];
                      // Paylater balances are liabilities, never assets:
                      // they are excluded from the combined total, and
                      // their wallets never appear in the stack below —
                      // they live in the paylater dashboard, reached
                      // through the summary card. The stack and the
                      // "N wallets" line count displayed wallets only.
                      final total = combinedBalance(wallets);
                      final displayed = stackWallets(wallets);
                      return StreamBuilder<List<TransactionWithDetails>>(
                        stream: db.watchTransactions(limit: 60),
                        builder: (context, txSnap) {
                          final recent =
                              txSnap.data ?? const <TransactionWithDetails>[];
                          final recentByWallet =
                              <int, List<TransactionWithDetails>>{};
                          for (final d in recent) {
                            final list = recentByWallet.putIfAbsent(
                              d.transaction.walletId,
                              () => [],
                            );
                            if (list.length < 3) list.add(d);
                          }
                          return CoinRefreshIndicator(
                            onRefresh: () =>
                                runPullToRefreshSync(context, ref),
                            child: ListView(
                              controller: _scrollController,
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                              children: [
                                if (accounts.length > 1) ...[
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        _accountChip(
                                          context,
                                          ref,
                                          null,
                                          l10n.commonAll,
                                          selectedAccount == null,
                                        ),
                                        for (final a in accounts)
                                          _accountChip(
                                            context,
                                            ref,
                                            a.id,
                                            a.name,
                                            selectedAccount == a.id,
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                GlassCard(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        l10n.walletCombinedBalance,
                                        style: TextStyle(
                                          color: context.textMuted,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      CountUpMoney(
                                        amount: total,
                                        hidden: hidden,
                                        style: AppTextStyles.displayBalance
                                            .copyWith(
                                              fontSize: 32,
                                              color: context.textPrimary,
                                            ),
                                      ),
                                      SizedBox(height: 4),
                                      Text(
                                        l10n.walletCountTapToFocus(
                                          displayed.length,
                                        ),
                                        style: TextStyle(
                                          color: context.textMuted,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                if (paylaterWallets(wallets).isNotEmpty) ...[
                                  _paylaterSummaryCard(
                                    context,
                                    db,
                                    wallets,
                                    hidden,
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                if (displayed.isEmpty &&
                                    paylaterWallets(wallets).isEmpty)
                                  EmptyState(
                                    icon: Icons.wallet_outlined,
                                    title: l10n.walletNoWallets,
                                    message: l10n.walletNoWalletsMessage,
                                    actionLabel: l10n.walletAddWallet,
                                    onAction: () =>
                                        _addWalletDialog(context, ref),
                                  )
                                else if (displayed.isNotEmpty)
                                  Entrance(
                                    child: _WalletStack(
                                      wallets: displayed,
                                      recentByWallet: recentByWallet,
                                    ),
                                  )
                                else
                                  // Only paylater wallets exist: the
                                  // summary card above is their entry
                                  // point, so the stack area stays empty.
                                  const SizedBox.shrink(),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  );
                },
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Summary card for the paylater feature. Sits below the Combined
  /// balance card — never replacing it, never swipeable — and only
  /// appears when at least one paylater wallet exists. Tapping it opens
  /// the full Paylater dashboard.
  Widget _paylaterSummaryCard(
    BuildContext context,
    AppDatabase db,
    List<Wallet> wallets,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    String m(int v) => hidden ? maskMoneyText(formatMoney(v)) : formatMoney(v);
    final outstanding = totalPaylaterOutstanding(wallets);
    final ratio = paylaterLimitUsedRatio(wallets);
    // The "Next due" line uses active plans so overdue installments
    // surface ahead of future wallets, and shows only the installments
    // due together on that date — falling back to full outstanding when
    // the wallet has no payable plan.
    final subtitle = StreamBuilder<List<InstallmentPlan>>(
      stream: db.watchInstallmentPlans(),
      builder: (context, snap) {
        final plans = snap.data ?? const <InstallmentPlan>[];
        final next = nextPaylaterDue(wallets, DateTime.now(), plans: plans);
        if (next == null) {
          return Text(
            [
              if (ratio != null) l10n.walletLimitUsed((ratio * 100).round()),
            ].join(' · '),
            style: TextStyle(color: context.textMuted, fontSize: 12),
          );
        }
        final group = dueInstallmentGroup(plans, next.wallet);
        final amount = group?.amount ?? paylaterOutstanding(next.wallet);
        final dueDate = group?.dueDate ?? next.dueDate;
        return Text(
          [
            if (ratio != null) l10n.walletLimitUsed((ratio * 100).round()),
            l10n.walletPaylaterNextDue(
              m(amount),
              formatDate(dueDate),
              next.wallet.name,
            ),
          ].join(' · '),
          style: TextStyle(color: context.textMuted, fontSize: 12),
        );
      },
    );
    return GestureDetector(
      onTap: () {
        Haptics.select();
        PaylaterDashboardScreen.open(context);
      },
      child: GlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  l10n.paylaterTitle,
                  style: TextStyle(color: context.textMuted, fontSize: 13),
                ),
                const Spacer(),
                Icon(
                  Icons.arrow_forward_ios,
                  size: 12,
                  color: context.textMuted,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              l10n.walletPaylaterOwe(m(outstanding)),
              style: AppTextStyles.displayBalance.copyWith(
                fontSize: 24,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            subtitle,
          ],
        ),
      ),
    );
  }

  Widget _accountChip(
    BuildContext context,
    WidgetRef ref,
    int? id,
    String label,
    bool selected,
  ) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        selectedColor: context.accent,
        labelStyle: TextStyle(
          color: selected
              ? onAccent(context.accent)
              : Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        onSelected: (_) =>
            ref.read(selectedAccountProvider.notifier).select(id),
      ),
    );
  }

  Future<void> _addWalletDialog(BuildContext context, WidgetRef ref) =>
      showWalletFormSheet(context, ref);
}

/// Fanned card stack of wallets. Tapping a card brings it to the front
/// and expands it with actions and recent transactions; tapping it
/// again (or another card) returns to / switches the focus.
class _WalletStack extends ConsumerStatefulWidget {
  const _WalletStack({required this.wallets, required this.recentByWallet});

  final List<Wallet> wallets;
  final Map<int, List<TransactionWithDetails>> recentByWallet;

  @override
  ConsumerState<_WalletStack> createState() => _WalletStackState();
}

class _WalletStackState extends ConsumerState<_WalletStack> {
  // Fan: each card shows a clean compact header in its visible strip.
  // The card is taller than the peek so it tucks behind the next one.
  static const _cardH = 188.0;
  static const _peek = 104.0;
  // Focused: the open card plus tucked headers below it. Tucked cards fit
  // the fan header (~81px) plus padding with margin.
  static const _focusedH = 480.0;
  static const _tuckH = 120.0;
  static const _tuckGap = 8.0;

  int? _focusedId;

  /// Rendered card geometry. Updated with a per-card stagger on focus
  /// changes so the cards cascade instead of moving all at once.
  /// Keyed by wallet id; always in sync with [_tops]/[_heights] targets
  /// after animations settle.
  final _tops = <int, double>{};
  final _heights = <int, double>{};

  /// Bumps on every focus change; stale delayed stagger callbacks check
  /// this and bail so rapid tapping can't leave cards stranded mid-flight.
  int _staggerGen = 0;

  /// Stagger delay between cards in the focus cascade.
  static const _staggerMs = 45;

  /// Computes target geometry for a focus state. Returns the per-card
  /// tops/heights, the stack height, paint order, and the cascade order
  /// (cards sorted by distance from the tapped card, tapped first).
  ({
    Map<int, double> tops,
    Map<int, double> heights,
    double stackH,
    List<int> paintOrder,
    List<int> cascadeOrder,
  })
  _geometry(int? focusedId) {
    final wallets = widget.wallets;
    final n = wallets.length;
    final focusedIndex = focusedId == null
        ? -1
        : wallets.indexWhere((w) => w.id == focusedId);
    final focused = focusedIndex >= 0;

    // Z-order: later cards paint in front, so every card's visible strip is
    // its TOP (the compact header) peeking out above the next card — never a
    // slice through the middle of its content.
    final tops = <int, double>{};
    final heights = <int, double>{};
    // Paint order: back cards first so the front card paints last.
    final paintOrder = <int>[];
    if (!focused) {
      for (var i = 0; i < n; i++) {
        final id = wallets[i].id;
        tops[id] = 8 + i * _peek;
        heights[id] = _cardH;
        paintOrder.add(id);
      }
    } else {
      var k = 0;
      for (var i = 0; i < n; i++) {
        if (i == focusedIndex) continue;
        final id = wallets[i].id;
        tops[id] = 8 + _focusedH + 16 + k * (_tuckH + _tuckGap);
        heights[id] = _tuckH;
        paintOrder.add(id);
        k++;
      }
      final fid = wallets[focusedIndex].id;
      tops[fid] = 8;
      heights[fid] = _focusedH;
      paintOrder.add(fid);
    }

    final stackH = focused
        ? 8 + _focusedH + 16 + (_tuckH + _tuckGap) * (n - 1) + 24
        : 8 + _cardH + _peek * (n - 1) + 24;

    // Cascade order: tapped card first, then neighbors rippling outward.
    // When unfocusing, ripple out from the previously focused card.
    final anchor = focusedIndex >= 0 ? focusedIndex : 0;
    final cascadeOrder = List<int>.generate(n, (i) => wallets[i].id)
      ..sort((a, b) {
        final ia = wallets.indexWhere((w) => w.id == a);
        final ib = wallets.indexWhere((w) => w.id == b);
        return (ia - anchor).abs().compareTo((ib - anchor).abs());
      });

    return (
      tops: tops,
      heights: heights,
      stackH: stackH,
      paintOrder: paintOrder,
      cascadeOrder: cascadeOrder,
    );
  }

  /// Focuses (or unfocuses) a card with a staggered cascade. The focused
  /// card leads; neighbors follow rippling outward.
  void _setFocus(int? id) {
    final gen = ++_staggerGen;
    final g = _geometry(id);
    // Content + tap logic switch immediately; geometry cascades below.
    setState(() => _focusedId = id);
    for (var i = 0; i < g.cascadeOrder.length; i++) {
      final cardId = g.cascadeOrder[i];
      Future.delayed(Duration(milliseconds: i * _staggerMs), () {
        if (!mounted || gen != _staggerGen) return;
        setState(() {
          _tops[cardId] = g.tops[cardId]!;
          _heights[cardId] = g.heights[cardId]!;
        });
      });
    }
  }

  @override
  void initState() {
    super.initState();
    // Initial geometry: unfocused fan, no animation on first build.
    final g = _geometry(null);
    _tops.addAll(g.tops);
    _heights.addAll(g.heights);
  }

  @override
  Widget build(BuildContext context) {
    final wallets = widget.wallets;
    final hidden = ref.watch(balanceHiddenProvider);

    // A focused id that is no longer in the displayed list (e.g. a
    // paylater wallet, which never renders in the stack) falls back
    // to the unfocused view instead of breaking geometry.
    final focusedId = wallets.any((w) => w.id == _focusedId)
        ? _focusedId
        : null;

    // Geometry per wallet id is rendered from [_tops]/[_heights], which
    // _setFocus updates with a stagger. The target layout (for the stack
    // height) comes from the current focus state. Cards added after the
    // last stagger fall back to the target geometry so they never sit at
    // 0,0.
    final g = _geometry(focusedId);
    for (final id in g.tops.keys) {
      _tops.putIfAbsent(id, () => g.tops[id]!);
      _heights.putIfAbsent(id, () => g.heights[id]!);
    }
    // Drop ids for wallets that no longer exist.
    _tops.removeWhere((id, _) => !g.tops.containsKey(id));
    _heights.removeWhere((id, _) => !g.heights.containsKey(id));

    return SizedBox(
      height: g.stackH,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          for (final id in g.paintOrder)
            AnimatedPositioned(
              // Stable keys directly on the AnimatedPositioned (no Builder
              // in between): keeps element identity across focus switches
              // so position/size changes animate instead of jumping.
              key: ValueKey(id),
              duration: AppMotion.slow,
              curve: AppMotion.enter,
              top: _tops[id],
              left: 0,
              right: 0,
              height: _heights[id],
              // Cards stay fully opaque: dimmed overlapping cards blend
              // their text into an unreadable jumble, so depth comes from
              // position alone.
              child: _stackCard(
                context,
                wallets.firstWhere((w) => w.id == id),
                id == focusedId,
                hidden,
              ),
            ),
        ],
      ),
    );
  }

  Widget _stackCard(BuildContext context, Wallet w, bool focused, bool hidden) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = colorFromHex(w.colorHex);
    final brand = walletBrandForWallet(
      logoTemplate: w.logoTemplate,
      kind: w.kind,
    );

    return GestureDetector(
      onTap: () {
        Haptics.select();
        // Cascades the card geometry; content fades in below.
        _setFocus(focused ? null : w.id);
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: color.withValues(alpha: isDark ? 0.38 : 0.3),
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [
                      Color.lerp(const Color(0xFF1D1F22), color, 0.16)!,
                      const Color(0xFF131416),
                    ]
                  : [Color.lerp(Colors.white, color, 0.14)!, Colors.white],
            ),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: isDark ? 0.28 : 0.2),
                blurRadius: 28,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Stack(
            children: [
              // Brand accent bar, like a card's edge stripe.
              Positioned(
                left: 0,
                top: 22,
                bottom: 22,
                child: Container(
                  width: 5,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(3),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.8),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 16, 18, 16),
                // No cross-fade here: the compact and expanded layouts
                // share the wallet name and balance, so fading one out
                // over the other doubles the text mid-animation (the
                // ghosting in the focus video). Only the incoming child
                // is rendered; it fades/scales in while the card shell
                // glides to its new size.
                child: AnimatedSwitcher(
                  duration: AppMotion.normal,
                  switchInCurve: AppMotion.enter,
                  layoutBuilder: (currentChild, _) =>
                      currentChild ?? const SizedBox.shrink(),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.97,
                        end: 1.0,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: focused
                      ? SingleChildScrollView(
                          key: ValueKey('focused-${w.id}'),
                          physics: const NeverScrollableScrollPhysics(),
                          child: _focusedContent(
                            context,
                            w,
                            brand,
                            color,
                            isDark,
                            hidden,
                          ),
                        )
                      : KeyedSubtree(
                          key: ValueKey('fan-${w.id}'),
                          child: _fanContent(
                            context,
                            w,
                            brand,
                            color,
                            isDark,
                            hidden,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Compact header for the fan (and the tucked strips): name + badge,
  /// balance, one meta line. Sized (~100px) to sit fully inside the peek
  /// strip so text is never sliced mid-glyph by the card above.
  Widget _fanContent(
    BuildContext context,
    Wallet w,
    WalletBrand brand,
    Color color,
    bool isDark,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final negative = w.balance < 0;
    final recent =
        widget.recentByWallet[w.id] ?? const <TransactionWithDetails>[];
    final last = recent.isNotEmpty ? recent.first : null;
    final meta = last != null
        ? '${last.transaction.note.isEmpty ? last.category.name : last.transaction.note} · ${formatDate(last.transaction.date)}'
        : l10n.walletNoTransactionsYet;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                w.name,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Hero(
              tag: 'wallet-${w.id}',
              child: WalletBadge(brand: brand, height: 28),
            ),
          ],
        ),
        const SizedBox(height: 6),
        CountUpMoney(
          amount: w.balance,
          hidden: hidden,
          style: AppTextStyles.amount(
            size: 23,
          ).copyWith(color: negative ? context.expense : context.textPrimary),
        ),
        const SizedBox(height: 3),
        Text(
          '${_kindLabel(l10n, w.kind)} · $meta',
          style: TextStyle(color: context.textMuted, fontSize: 11.5),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  /// Full card: header, big balance, actions, recent transactions.
  Widget _focusedContent(
    BuildContext context,
    Wallet w,
    WalletBrand brand,
    Color color,
    bool isDark,
    bool hidden,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final negative = w.balance < 0;
    final recent =
        widget.recentByWallet[w.id] ?? const <TransactionWithDetails>[];
    final last = recent.isNotEmpty ? recent.first : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          w.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 18,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      _editButton(w),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _kindLabel(l10n, w.kind),
                    style: TextStyle(color: context.textMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Hero(
              tag: 'wallet-${w.id}',
              child: WalletBadge(brand: brand),
            ),
          ],
        ),
        const SizedBox(height: 10),
        CountUpMoney(
          amount: w.balance,
          hidden: hidden,
          style: AppTextStyles.amount(
            size: 26,
          ).copyWith(color: negative ? context.expense : context.textPrimary),
        ),
        const SizedBox(height: 4),
        if (last != null)
          Text(
            '${last.transaction.note.isEmpty ? last.category.name : last.transaction.note} · ${formatDate(last.transaction.date)}',
            style: TextStyle(color: context.textMuted, fontSize: 11.5),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        else
          Text(
            l10n.walletNoTransactionsYet,
            style: TextStyle(color: context.textMuted, fontSize: 11.5),
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            _action(
              context,
              icon: Icons.swap_horiz,
              label: l10n.walletTransfer,
              onTap: () => _transfer(w),
            ),
            // No Top up on paylater cards: a paylater bill is paid via
            // Transfer, never topped up. The action stays for every
            // other kind.
            if (w.kind != 'paylater') ...[
              const SizedBox(width: 10),
              _action(
                context,
                icon: Icons.add_card_outlined,
                label: l10n.walletTopUp,
                onTap: () => _topUp(w),
              ),
            ],
            const SizedBox(width: 10),
            _action(
              context,
              icon: Icons.history,
              label: l10n.walletHistory,
              onTap: () => _history(w),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(height: 1, color: context.textMuted.withValues(alpha: 0.18)),
        const SizedBox(height: 4),
        for (final d in recent)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.transaction.note.isEmpty
                            ? d.category.name
                            : d.transaction.note,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        formatDate(d.transaction.date),
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  formatMoney(_signedAmount(d)),
                  style: AppTextStyles.amount(
                    size: 13.5,
                  ).copyWith(color: _amountColor(d)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _editButton(Wallet w) {
    return GestureDetector(
      onTap: () {
        Haptics.select();
        showWalletFormSheet(context, ref, existing: w);
      },
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(Icons.edit_outlined, size: 16, color: context.textMuted),
      ),
    );
  }

  Widget _action(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: () {
          Haptics.select();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: context.textMuted.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: context.textMuted.withValues(alpha: 0.14),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: context.accent),
              const SizedBox(height: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _transfer(Wallet w) {
    showSnackSheet(context, (_) => TransferSheet(initialFromWalletId: w.id));
  }

  void _topUp(Wallet w) {
    showSnackSheet(
      context,
      (_) => AddTransactionSheet(initialKind: 'income', initialWalletId: w.id),
    );
  }

  void _history(Wallet w) {
    Navigator.of(
      context,
    ).push(AppPageRoute(builder: (_) => WalletDetailScreen(walletId: w.id)));
  }

  int _signedAmount(TransactionWithDetails d) {
    final a = d.transaction.amount;
    return d.transaction.kind == 'expense' ? -a : a;
  }

  Color _amountColor(TransactionWithDetails d) {
    return switch (d.transaction.kind) {
      'expense' => context.expense,
      'income' => context.income,
      _ => context.textPrimary,
    };
  }

  String _kindLabel(AppLocalizations l10n, String kind) => switch (kind) {
    'cash' => l10n.walletKindCash,
    'bank' => l10n.walletKindBank,
    'ewallet' => l10n.walletKindEwallet,
    'credit' => l10n.walletKindCredit,
    'paylater' => l10n.walletKindPaylater,
    _ => kind,
  };
}
