import 'package:flutter/material.dart';
import '../../core/services/receipt_ocr.dart';
import '../../core/services/sync_refresh.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/widgets/ambient_glow.dart';
import '../../core/widgets/scroll_edge_fade.dart';
import '../../core/widgets/app_page_route.dart';
import '../../core/widgets/coin_refresh_indicator.dart';
import '../../core/widgets/entrance.dart';
import '../../core/widgets/form_sheet.dart';
import '../../core/widgets/section_header.dart';
import '../../core/widgets/sliding_segmented.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/database/app_database.dart';
import '../../l10n/app_localizations.dart';
import '../../state/providers.dart';
import '../accounts/account_switcher_sheet.dart';
import '../debts/add_debt_sheet.dart';
import '../search/search_screen.dart';
import '../transactions/add_transaction_sheet.dart';
import '../transactions/transfer_sheet.dart';
import '../transactions/transactions_screen.dart';
import '../transactions/widgets/transaction_tile.dart';
import 'widgets/ai_insight_card.dart';
import 'widgets/balance_card.dart';
import 'widgets/goal_spotlight_card.dart';
import 'widgets/quick_actions.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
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
    final range = ref.watch(dateRangeProvider);
    final accountId = ref.watch(selectedAccountProvider);
    // Global privacy flag: the eye on the balance card flips it for
    // every menu, not just Home (see [balanceHiddenProvider]).
    final balanceHidden = ref.watch(balanceHiddenProvider);

    ref.listen<({int tab, int seq})>(tabReselectProvider, (_, next) {
      if (next.tab == 0 && _scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: AppMotion.normal,
          curve: AppMotion.enter,
        );
      }
    });

    return Scaffold(
      body: AmbientGlow(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PinnedHeaderSurface(
                elevated: _scrolled,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: _header(context, l10n),
              ),
              Expanded(
                child: ScrollEdgeFade(
                  active: _scrolled,
                  child: CoinRefreshIndicator(
                    onRefresh: () => runPullToRefreshSync(context, ref),
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 112),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          BalanceCard(
                            balanceHidden: balanceHidden,
                            onToggleHidden: () {
                              Haptics.light();
                              ref.read(balanceHiddenProvider.notifier).toggle();
                            },
                          ),
                          const SizedBox(height: 12),
                          _rangeSwitcher(context, range, l10n),
                          const SizedBox(height: 16),
                          QuickActions(
                            onTransfer: () => showSnackSheet(
                              context,
                              (_) => const TransferSheet(),
                            ),
                            onTopUp: () => showSnackSheet(
                              context,
                              (_) => const AddTransactionSheet(
                                initialKind: 'income',
                              ),
                            ),
                            onScan: () => _scanReceipt(l10n),
                            onDebt: () => showFormSheet(
                              context,
                              (_) => const AddDebtSheet(),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const GoalSpotlightCard(),
                          const AiInsightCard(),
                          SectionHeader(
                            title: l10n.homeRecentTransactions,
                            action: TextButton(
                              onPressed: () {
                                Haptics.select();
                                Navigator.of(context).push(
                                  AppPageRoute(
                                    builder: (_) => const TransactionsScreen(),
                                  ),
                                );
                              },
                              child: Text(l10n.homeViewAll),
                            ),
                          ),
                          StreamBuilder<List<TransactionWithDetails>>(
                            stream: db.watchTransactions(
                              limit: 8,
                              accountId: accountId,
                            ),
                            builder: (context, snap) {
                              final items =
                                  snap.data ?? const <TransactionWithDetails>[];
                              if (items.isEmpty) {
                                return Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Center(
                                    child: Text(l10n.homeNoTransactionsYet),
                                  ),
                                );
                              }
                              return Column(
                                children: [
                                  for (var i = 0; i < items.length; i++)
                                    Entrance(
                                      key: ValueKey(items[i].transaction.id),
                                      delay: Duration(
                                        milliseconds: (i * 60).clamp(0, 300),
                                      ),
                                      child: TransactionTile(
                                        details: items[i],
                                        showDate: true,
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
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

  Future<void> _scanReceipt(AppLocalizations l10n) async {
    try {
      // Let the user pick camera or an existing photo.
      final source = await showModalBottomSheet<ImageSource>(
        context: context,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: Text(l10n.homeTakePhoto),
                onTap: () => Navigator.of(context).pop(ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: Text(l10n.homeChooseFromGallery),
                onTap: () => Navigator.of(context).pop(ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
      if (source == null || !mounted) return;
      final picked = await ImagePicker().pickImage(source: source);
      if (picked == null || !mounted) return;
      // Run on-device OCR while showing progress; falls back to manual
      // entry when nothing useful is read.
      ReceiptScan? scan;
      try {
        scan = await _readReceipt(picked.path, l10n);
      } on ReceiptOcrException catch (e) {
        // Text recognition itself broke — tell the user instead of
        // failing silently, then continue with manual entry.
        // The raw details stay in the log; the snackbar stays readable.
        debugPrint('Receipt OCR failed: ${e.message}');
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(l10n.homeReceiptUnreadable)));
        }
      }
      if (!mounted) return;
      await showSnackSheet(
        context,
        (_) => AddTransactionSheet(
          attachedPhotoPath: picked.path,
          initialAmount: scan?.total,
          initialNote: scan?.merchant,
          initialDate: scan?.date,
          ocrFilled: scan != null,
          ocrCandidates: scan?.candidates ?? const [],
          ocrRawText: scan?.rawText,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.homeCouldNotOpenCamera('$e'))),
        );
      }
    }
  }

  /// Shows a blocking "reading receipt" indicator while OCR runs.
  /// Returns the parsed scan, null when nothing useful was read.
  /// Throws [ReceiptOcrException] when recognition itself failed.
  /// The indicator stays up for at least ~700ms so it's always perceptible
  /// (a fast failure used to pop it before it ever painted).
  Future<ReceiptScan?> _readReceipt(String path, AppLocalizations l10n) async {
    if (!mounted) return null;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Text(l10n.homeReadingReceipt),
            ],
          ),
        ),
      ),
    );
    final shownAt = DateTime.now();
    try {
      return await ReceiptOcr.scan(path);
    } finally {
      // Keep the indicator visible briefly even on instant failure.
      final elapsed = DateTime.now().difference(shownAt);
      if (elapsed < const Duration(milliseconds: 700)) {
        await Future.delayed(const Duration(milliseconds: 700) - elapsed);
      }
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
  }

  Account? _accountById(List<Account> accounts, int? id) {
    if (id == null) return null;
    for (final a in accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  Widget _header(BuildContext context, AppLocalizations l10n) {
    final selectedAccountId = ref.watch(selectedAccountProvider);
    final db = ref.watch(databaseProvider);
    return Row(
      children: [
        Expanded(
          child: StreamBuilder<List<Account>>(
            stream: db.watchAccounts(),
            builder: (context, snap) {
              final accounts = snap.data ?? const <Account>[];
              final selected = _accountById(accounts, selectedAccountId);
              final ringColor = selected == null
                  ? null
                  : colorFromHex(selected.colorHex);
              final isDark = Theme.of(context).brightness == Brightness.dark;
              final pillColor = selected == null
                  ? context.raised
                  : colorFromHex(selected.colorHex).withValues(alpha: 0.18);
              final pillBorder = selected == null
                  ? context.hairline
                  : colorFromHex(selected.colorHex).withValues(alpha: 0.5);
              final pillText = selected == null
                  ? context.textMuted
                  : (isDark
                        ? colorFromHex(selected.colorHex)
                        : context.textPrimary);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Haptics.select();
                  showAccountSwitcherSheet(context);
                },
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            context.accent,
                            isDark
                                ? AppColors.violet
                                : lightPrimary(AppColors.violet),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(24),
                        border: ringColor == null
                            ? null
                            : Border.all(color: ringColor, width: 3),
                      ),
                      child: Icon(
                        Icons.person,
                        color: onAccent(context.accent),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _greeting(l10n),
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: context.textMuted),
                          ),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  ref.watch(displayNameProvider),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.displaySection.copyWith(
                                    fontSize: 18,
                                  ),
                                ),
                              ),
                              if (selected != null || accounts.length > 1)
                                Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: pillColor,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: pillBorder),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 110,
                                          ),
                                          child: Text(
                                            selected?.name ?? l10n.accountAll,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: pillText,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        Icon(
                                          Icons.keyboard_arrow_down,
                                          size: 14,
                                          color: pillText,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        IconButton(
          onPressed: () {
            Haptics.select();
            Navigator.of(
              context,
            ).push(AppPageRoute(builder: (_) => const SearchScreen()));
          },
          icon: const Icon(Icons.search),
        ),
        IconButton(
          onPressed: () {
            Haptics.select();
            if (ref.read(lockEnabledProvider)) {
              ref.read(lockedProvider.notifier).lock();
            } else {
              ref.read(tabIndexProvider.notifier).go(5);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(l10n.homeEnablePasswordLock)),
              );
            }
          },
          icon: const Icon(Icons.lock_outline),
        ),
      ],
    );
  }

  String _greeting(AppLocalizations l10n) {
    final h = DateTime.now().hour;
    if (h < 11) return l10n.homeGreetingMorning;
    if (h < 15) return l10n.homeGreetingAfternoon;
    if (h < 19) return l10n.homeGreetingEvening;
    return l10n.homeGreetingNight;
  }

  Widget _rangeSwitcher(
    BuildContext context,
    String range,
    AppLocalizations l10n,
  ) {
    return Center(
      child: SlidingSegmented<String>(
        values: const ['day', 'week', 'month'],
        labels: [l10n.homeRangeDay, l10n.homeRangeWeek, l10n.homeRangeMonth],
        selected: range,
        onChanged: (v) {
          Haptics.select();
          ref.read(dateRangeProvider.notifier).set(v);
        },
      ),
    );
  }
}
