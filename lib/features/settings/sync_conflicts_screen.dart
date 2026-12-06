import 'dart:convert';

import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/sync_conflicts_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/empty_state.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';

/// "Sync conflicts" (Settings): rows another device overwrote
/// with a newer change, kept here so the overwritten version can
/// be restored. Restore applies the kept copy as a new local edit
/// — it then pushes as the newest change. Dismiss drops the kept
/// copy without restoring it.
class SyncConflictsScreen extends ConsumerWidget {
  const SyncConflictsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.syncConflictsTitle)),
      body: StreamBuilder<List<SyncConflict>>(
        stream: db.watchSyncConflicts(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final conflicts = snapshot.data!;
          if (conflicts.isEmpty) {
            return EmptyState(
              icon: Icons.check_circle_outline,
              title: l10n.syncConflictsTitle,
              message: l10n.syncConflictsEmpty,
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
            itemCount: conflicts.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) => _ConflictTile(
              key: ValueKey(conflicts[index].id),
              conflict: conflicts[index],
            ),
          );
        },
      ),
    );
  }
}

class _ConflictTile extends ConsumerStatefulWidget {
  const _ConflictTile({super.key, required this.conflict});

  final SyncConflict conflict;

  @override
  ConsumerState<_ConflictTile> createState() => _ConflictTileState();
}

class _ConflictTileState extends ConsumerState<_ConflictTile> {
  bool _busy = false;
  late Future<Map<String, dynamic>?> _currentFuture;

  @override
  void initState() {
    super.initState();
    _currentFuture = SyncConflictService(
      ref.read(databaseProvider),
    ).loadCurrentRow(widget.conflict);
  }

  @override
  void didUpdateWidget(covariant _ConflictTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conflict.id != widget.conflict.id ||
        oldWidget.conflict.losingJson != widget.conflict.losingJson) {
      _currentFuture = SyncConflictService(
        ref.read(databaseProvider),
      ).loadCurrentRow(widget.conflict);
    }
  }

  Future<void> _restore() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _busy = true);
    bool ok = false;
    try {
      ok = await SyncConflictService(
        ref.read(databaseProvider),
      ).restoreConflict(widget.conflict);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? l10n.syncConflictsRestored : l10n.syncConflictsRestoreFailed,
        ),
      ),
    );
  }

  Future<void> _dismiss() async {
    final l10n = AppLocalizations.of(context)!;
    final service = SyncConflictService(ref.read(databaseProvider));
    final conflict = widget.conflict;
    final messenger = ScaffoldMessenger.of(context);
    await service.dismissConflict(conflict.id);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.syncConflictsDismissed),
        action: SnackBarAction(
          label: l10n.txUndo,
          onPressed: () => service.reinsertConflict(conflict),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(widget.conflict.losingJson);
      payload = decoded is Map<String, dynamic>
          ? decoded
          : const <String, dynamic>{};
    } catch (_) {
      payload = const <String, dynamic>{};
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _summaryText(payload),
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_tableLabel(widget.conflict.targetTable)} • '
                        '${l10n.syncConflictsOverwritten(formatDate(widget.conflict.overwrittenAt))}',
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else ...[
                  TextButton(
                    onPressed: _restore,
                    child: Text(l10n.syncConflictsRestore),
                  ),
                  IconButton(
                    onPressed: _dismiss,
                    icon: const Icon(Icons.close),
                    tooltip: l10n.syncConflictsDismiss,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FutureBuilder<Map<String, dynamic>?>(
                future: _currentFuture,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const SizedBox(
                      height: 16,
                      width: 16,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    );
                  }
                  return _ConflictDiff(
                    kept: payload,
                    current: snap.data,
                    l10n: l10n,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConflictDiff extends StatelessWidget {
  const _ConflictDiff({
    required this.kept,
    required this.current,
    required this.l10n,
  });

  final Map<String, dynamic> kept;
  final Map<String, dynamic>? current;
  final AppLocalizations l10n;

  static const _ignoredKeys = {
    'id',
    'owner_id',
    'sync_id',
    'updated_at',
    'created_at',
    'client_updated_at',
    'deleted_at',
    'device_id',
  };

  static const _preferredKeys = [
    'amount',
    'limit',
    'total_amount',
    'target_amount',
    'saved_amount',
    'paid_amount',
    'installment_amount',
    'name',
    'person',
    'note',
    'memo',
    'keyword',
    'month',
    'date',
    'due_date',
  ];

  @override
  Widget build(BuildContext context) {
    final c = current;
    final keys = <String>[];
    if (c == null) {
      for (final k in _preferredKeys) {
        if (kept.containsKey(k) && kept[k] != null && '${kept[k]}'.isNotEmpty) {
          keys.add(k);
        }
      }
      if (keys.isEmpty) {
        for (final k in kept.keys) {
          if (!_ignoredKeys.contains(k) && kept[k] != null) keys.add(k);
        }
      }
    } else {
      final allKeys = {..._preferredKeys.where((k) => kept.containsKey(k) || c.containsKey(k)), ...kept.keys, ...c.keys};
      for (final k in allKeys) {
        if (_ignoredKeys.contains(k)) continue;
        if ('${kept[k] ?? ''}' != '${c[k] ?? ''}') {
          keys.add(k);
        }
      }
      if (keys.isEmpty) {
        for (final k in _preferredKeys) {
          if (kept.containsKey(k)) keys.add(k);
        }
      }
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.raised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (c == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                l10n.syncConflictsDeleted,
                style: TextStyle(
                  color: context.warning,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          for (final k in keys.take(5)) ...[
            if (c == null)
              _row(
                context,
                field: _fieldLabel(k),
                value: _formatValue(k, kept[k]),
                label: l10n.syncConflictsOverwrittenLabel,
                tint: context.textPrimary,
              )
            else ...[
              Text(
                _fieldLabel(k),
                style: TextStyle(
                  color: context.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${l10n.syncConflictsCurrent}: ${_formatValue(k, c[k])}',
                      style: TextStyle(color: context.textMuted, fontSize: 12),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${l10n.syncConflictsOverwrittenLabel}: ${_formatValue(k, kept[k])}',
                      style: TextStyle(
                        color: context.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
            if (k != keys.take(5).last) const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context, {
    required String field,
    required String label,
    required String value,
    required Color tint,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '$field ($label): $value',
            style: TextStyle(color: tint, fontSize: 12),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  static String _fieldLabel(String key) {
    final spaced = key.replaceAll('_', ' ');
    if (spaced.isEmpty) return key;
    return spaced[0].toUpperCase() + spaced.substring(1);
  }

  static String _formatValue(String key, Object? value) {
    if (value == null) return '—';
    const moneyKeys = {
      'amount',
      'limit',
      'total_amount',
      'target_amount',
      'saved_amount',
      'paid_amount',
      'installment_amount',
    };
    const dateKeys = {'date', 'due_date'};
    if (moneyKeys.contains(key) && value is num) {
      return formatMoney(value.toInt());
    }
    if (dateKeys.contains(key)) {
      if (value is String) {
        final dt = DateTime.tryParse(value);
        if (dt != null) return formatDate(dt.toLocal());
      } else if (value is int) {
        return formatDate(
          DateTime.fromMillisecondsSinceEpoch(value).toLocal(),
        );
      }
    }
    final text = '$value'.trim();
    return text.isEmpty ? '—' : text;
  }
}

/// One-line summary of the kept row: its most identifying text
/// (name, person, note, keyword, month) plus its amount when the
/// row carries one.
String _summaryText(Map<String, dynamic> payload) {
  final parts = <String>[];
  final title = _firstNonEmpty([
    payload['name'],
    payload['person'],
    payload['note'],
    payload['keyword'],
    payload['month'],
  ]);
  if (title != null) parts.add(title);
  final amount =
      payload['amount'] as num? ??
      payload['limit'] as num? ??
      payload['total_amount'] as num?;
  if (amount != null) parts.add(formatMoney(amount.toInt()));
  if (parts.isEmpty) return payload['sync_id'] as String? ?? '';
  return parts.join(' • ');
}

String? _firstNonEmpty(List<Object?> values) {
  for (final v in values) {
    if (v is String && v.isNotEmpty) return v;
  }
  return null;
}

/// Human label for a sync table name. The names are technical
/// identifiers, so they stay English — the surrounding chrome is
/// localised.
String _tableLabel(String table) => switch (table) {
  'accounts' => 'Account',
  'wallets' => 'Wallet',
  'categories' => 'Category',
  'transactions' => 'Transaction',
  'transaction_photos' => 'Receipt photo',
  'budgets' => 'Budget',
  'goals' => 'Goal',
  'debts' => 'Debt',
  'debt_payments' => 'Debt payment',
  'goal_deposits' => 'Goal deposit',
  'recurring_transactions' => 'Recurring rule',
  'transaction_templates' => 'Template',
  'category_keywords' => 'Keyword',
  'installment_plans' => 'Installment plan',
  _ => table,
};
