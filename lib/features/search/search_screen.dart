import 'dart:async';

import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/app_prefs.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/skeleton.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import '../accounts/active_account_banner.dart';
import '../transactions/widgets/transaction_tile.dart';

/// Search records by keyword, formatted amount, date, or transaction type.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _ctrl = TextEditingController();
  String _filter = 'all';
  late List<String> _recent = List<String>.from(AppPrefs.recentSearches);

  /// Debounced query actually used for filtering. The field updates
  /// immediately for responsive typing, but the (potentially large)
  /// in-memory filter only re-runs 300ms after the user stops typing.
  String _query = '';
  bool _hasText = false;
  Timer? _debounce;

  Stream<List<TransactionWithDetails>>? _stream;
  AppDatabase? _lastDb;
  int? _lastAccountId;

  Stream<List<TransactionWithDetails>> _streamFor(
    AppDatabase db,
    int? accountId,
  ) {
    if (_stream == null ||
        !identical(_lastDb, db) ||
        _lastAccountId != accountId) {
      _lastDb = db;
      _lastAccountId = accountId;
      _stream = db.watchTransactions(accountId: accountId);
    }
    return _stream!;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String v) {
    final hasText = v.isNotEmpty;
    if (hasText != _hasText) setState(() => _hasText = hasText);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _query = v.trim().toLowerCase());
    });
  }

  void _clearQuery() {
    _debounce?.cancel();
    _ctrl.clear();
    setState(() {
      _hasText = false;
      _query = '';
    });
  }

  Future<void> _saveRecent(String query) async {
    await AppPrefs.addRecentSearch(query);
    if (mounted) {
      setState(() => _recent = List<String>.from(AppPrefs.recentSearches));
    }
  }

  Future<void> _removeRecent(String query) async {
    await AppPrefs.removeRecentSearch(query);
    if (mounted) {
      setState(() => _recent = List<String>.from(AppPrefs.recentSearches));
    }
  }

  Future<void> _clearRecent() async {
    await AppPrefs.clearRecentSearches();
    if (mounted) {
      setState(() => _recent = List<String>.from(AppPrefs.recentSearches));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final accountId = ref.watch(selectedAccountProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.commonSearch)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              decoration: InputDecoration(
                hintText: l10n.searchHint,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _hasText
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: _clearQuery,
                      )
                    : null,
              ),
              onChanged: _onQueryChanged,
              onSubmitted: (v) {
                final q = v.trim();
                _debounce?.cancel();
                setState(() {
                  _hasText = q.isNotEmpty;
                  _query = q.toLowerCase();
                });
                if (q.isNotEmpty) {
                  unawaited(_saveRecent(q));
                }
              },
            ),
          ),
          const ActiveAccountBanner(),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (final f in [
                  ('all', l10n.commonAll),
                  ('expense', l10n.txExpense),
                  ('income', l10n.txIncome),
                  ('transfer', l10n.txTransfer),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f.$2),
                      selected: _filter == f.$1,
                      onSelected: (_) => setState(() => _filter = f.$1),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: StreamBuilder<List<TransactionWithDetails>>(
              stream: _streamFor(db, accountId),
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const SkeletonTransactionList();
                }
                final all = snap.data!;
                final q = _query;

                if (q.isEmpty && _filter == 'all') {
                  if (_recent.isEmpty) {
                    return EmptyState(
                      icon: Icons.search,
                      message: l10n.searchEmptyHint,
                    );
                  }
                  return ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              l10n.searchRecent,
                              style: TextStyle(
                                color: context.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            TextButton(
                              onPressed: _clearRecent,
                              child: Text(l10n.commonClear),
                            ),
                          ],
                        ),
                      ),
                      for (final r in _recent)
                        ListTile(
                          leading: const Icon(Icons.history),
                          title: Text(r),
                          trailing: IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () => _removeRecent(r),
                          ),
                          onTap: () {
                            _debounce?.cancel();
                            _ctrl.text = r;
                            _ctrl.selection = TextSelection.collapsed(
                              offset: r.length,
                            );
                            setState(() {
                              _hasText = true;
                              _query = r.toLowerCase();
                            });
                            unawaited(_saveRecent(r));
                          },
                        ),
                    ],
                  );
                }

                final qDigits = q.replaceAll(RegExp(r'[^0-9]'), '');
                final results = all.where((d) {
                  final t = d.transaction;
                  if (_filter != 'all' && t.kind != _filter) return false;
                  if (q.isEmpty) return true;
                  return t.note.toLowerCase().contains(q) ||
                      t.memo.toLowerCase().contains(q) ||
                      d.category.name.toLowerCase().contains(q) ||
                      d.wallet.name.toLowerCase().contains(q) ||
                      t.amount.toString().contains(q) ||
                      (qDigits.isNotEmpty &&
                          t.amount.toString().contains(qDigits)) ||
                      formatDate(t.date).toLowerCase().contains(q);
                }).toList();

                if (results.isEmpty) {
                  return EmptyState(
                    icon: Icons.search_off_outlined,
                    message: l10n.searchNoMatch,
                  );
                }

                int total = 0;
                for (final d in results) {
                  final t = d.transaction;
                  if (_filter != 'all') {
                    total += t.amount;
                  } else if (t.kind == 'income') {
                    total += t.amount;
                  } else if (t.kind == 'expense') {
                    total -= t.amount;
                  }
                }
                final totalLabel = hidden
                    ? maskMoneyText(formatMoney(total.abs()))
                    : (_filter == 'all' && total > 0
                        ? '+${formatMoney(total)}'
                        : _filter == 'all' && total < 0
                            ? '-${formatMoney(-total)}'
                            : formatMoney(total));
                final totalColor = switch (_filter) {
                  'income' => context.income,
                  'expense' => context.expense,
                  'transfer' => context.textPrimary,
                  _ => total >= 0 ? context.income : context.expense,
                };

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            l10n.searchResultCount(results.length),
                            style: TextStyle(
                              fontSize: 12,
                              color: context.textMuted,
                            ),
                          ),
                          Text(
                            totalLabel,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: totalColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        itemCount: results.length,
                        itemBuilder: (_, i) => TransactionTile(
                          details: results[i],
                          showDate: true,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
