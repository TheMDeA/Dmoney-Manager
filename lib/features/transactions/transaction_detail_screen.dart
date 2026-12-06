import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import '../../core/widgets/app_page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/services/app_prefs.dart';
import '../../core/services/budget_alerts.dart';
import '../../core/services/category_suggester.dart';
import '../../core/services/paylater_reminder_sync.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/category_icons.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/paylater.dart';
import '../../core/widgets/empty_state.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import 'photo_viewer_screen.dart';
import 'transaction_actions.dart';

/// Record detail screen with duplicate / edit / delete actions
/// and attachable receipt photos ("Save Photos").
///
/// [iconKey]/[colorHex]/[title] describe the header and are passed in so it
/// — including the hero icon shared with the transaction row — renders
/// synchronously without waiting for the record to load.
class TransactionDetailScreen extends ConsumerStatefulWidget {
  const TransactionDetailScreen({
    super.key,
    required this.transactionId,
    required this.iconKey,
    required this.colorHex,
    required this.title,
  });

  final int transactionId;
  final String iconKey;
  final String colorHex;
  final String title;

  @override
  ConsumerState<TransactionDetailScreen> createState() =>
      _TransactionDetailScreenState();
}

class _TransactionDetailScreenState
    extends ConsumerState<TransactionDetailScreen> {
  late Future<({TransactionWithDetails? details, int fee})> _future;
  late String _iconKey = widget.iconKey;
  late String _colorHex = widget.colorHex;
  late String _title = widget.title;

  @override
  void initState() {
    super.initState();
    _future = _load(ref.read(databaseProvider));
  }

  Future<void> _refresh() async {
    final loaded = await _load(ref.read(databaseProvider));
    final d = loaded.details;
    if (!mounted) return;
    setState(() {
      _future = Future.value(loaded);
      // Keep the hoisted header in sync after edits.
      if (d != null) {
        _iconKey = d.category.iconKey;
        _colorHex = d.category.colorHex;
        _title = d.transaction.note.isEmpty
            ? d.category.name
            : d.transaction.note;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.txRecord),
        actions: [
          IconButton(
            tooltip: l10n.txDuplicate,
            onPressed: () {
              Haptics.select();
              _duplicate(context, ref);
            },
            icon: const Icon(Icons.copy_outlined),
          ),
          IconButton(
            tooltip: l10n.commonEdit,
            onPressed: () async {
              Haptics.select();
              final d = (await _future).details;
              if (!context.mounted || d == null) return;
              if (await editTransaction(context, d)) _refresh();
            },
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: l10n.commonDelete,
            onPressed: () async {
              final d = (await _future).details;
              if (!context.mounted || d == null) return;
              await deleteTransactionFlow(context, ref, d,
                  afterDelete: () => Navigator.of(context).pop());
            },
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Synchronous header (hero icon + title) so the shared-element
          // transition has its destination on the first frame.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Row(
              children: [
                Hero(
                  tag: 'tx-icon-${widget.transactionId}',
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color:
                          colorFromHex(_colorHex).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Icon(iconForKey(_iconKey),
                        color: colorFromHex(_colorHex), size: 30),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    _title,
                    style: AppTextStyles.displaySection,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<({TransactionWithDetails? details, int fee})>(
              future: _future,
              builder: (context, snap) {
          final d = snap.data?.details;
          final fee = snap.data?.fee ?? 0;
          if (d == null) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            // The record is gone — deleted elsewhere, or a stale list
            // pushed a dead id. Show a way back instead of spinning
            // forever on a dead screen.
            return EmptyState(
              icon: Icons.receipt_long_outlined,
              title: l10n.txRecordNotFound,
              message: l10n.txRecordNotFoundBody,
              actionLabel: l10n.commonClose,
              onAction: () => Navigator.of(context).pop(),
            );
          }
          final t = d.transaction;
          final c = d.category;
          final isIncome = t.kind == 'income';
          final isTransfer = t.kind == 'transfer';
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (t.debtId != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: context.raised,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.handshake_outlined, size: 18),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.txLinkedDebt,
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                _row(context, l10n.txCategory, c.name),
                _row(
                  context,
                  l10n.txAmount,
                  isTransfer
                      ? formatMoney(t.amount)
                      : formatSignedMoney(t.amount, isIncome: isIncome),
                  valueColor: isTransfer
                      ? null
                      : (isIncome ? context.income : context.expense),
                ),
                if (isTransfer && fee > 0)
                  _row(
                    context,
                    l10n.txFee,
                    '-${formatMoney(fee)}',
                    valueColor: context.expense,
                  ),
                _row(context, l10n.txDate, formatDateTime(t.date)),
                if (isTransfer)
                  _transferWalletRow(context, db, t, l10n)
                else
                  _row(context, l10n.txWallet, d.wallet.name),
                _row(context, l10n.txType,
                    isTransfer ? l10n.txTransfer : (isIncome ? l10n.txIncome : l10n.txExpense)),
                if (t.memo.isNotEmpty) _row(context, l10n.txMemoLabel, t.memo),
                const SizedBox(height: 24),
                Text(l10n.txReceiptPhotos,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                _photoStrip(context, ref, db),
              ],
            ),
          );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<({TransactionWithDetails? details, int fee})> _load(
    AppDatabase db,
  ) async {
    final details = await db.getTransactionDetailById(widget.transactionId);
    var fee = 0;
    if (details != null && details.transaction.kind == 'transfer') {
      for (final f in await db.transferFeeRows(details.transaction.id)) {
        fee += f.amount;
      }
    }
    return (details: details, fee: fee);
  }

  Widget _transferWalletRow(
      BuildContext context, AppDatabase db, Transaction t, AppLocalizations l10n) {
    if (t.toWalletId == null) return _row(context, l10n.txWallet, '');
    return FutureBuilder<Wallet?>(
      future: db.getWalletById(t.toWalletId!),
      builder: (context, snap) {
        final to = snap.data?.name ?? '…';
        return FutureBuilder<Wallet?>(
          future: db.getWalletById(t.walletId),
          builder: (context, fromSnap) {
            final from = fromSnap.data?.name ?? '…';
            return _row(context, l10n.txWallet, '$from → $to');
          },
        );
      },
    );
  }

  Widget _row(BuildContext context, String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(label,
                style: TextStyle(
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.55))),
          ),
          Expanded(
            child: Text(
              value,
              style: AppTextStyles.amount(size: 16).copyWith(color: valueColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _photoStrip(BuildContext context, WidgetRef ref, AppDatabase db) {
    return SizedBox(
      height: 120,
      child: StreamBuilder<List<TransactionPhoto>>(
        stream: db.watchPhotos(widget.transactionId),
        builder: (context, snap) {
          final photos = snap.data ?? const <TransactionPhoto>[];
          return ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var i = 0; i < photos.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.push(
                      context,
                      AppPageRoute(
                        builder: (_) => PhotoViewerScreen(
                          transactionId: widget.transactionId,
                          initialIndex: i,
                        ),
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Image.file(File(photos[i].path),
                          width: 120,
                          height: 120,
                          // Decode a downscaled copy: the source can be a
                          // multi-megapixel camera photo, far larger than
                          // this 120px thumbnail.
                          cacheWidth: 240,
                          cacheHeight: 240,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                                width: 120,
                                height: 120,
                                color: context.raised,
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  color: context.textMuted,
                                ),
                              )),
                    ),
                  ),
                ),
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => _addPhoto(context, ref),
                child: Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.25),
                    ),
                  ),
                  child: const Icon(Icons.add_a_photo_outlined),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _addPhoto(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    Haptics.select();
    try {
      final picked =
          await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked != null) {
        await ref
            .read(databaseProvider)
            .addPhoto(widget.transactionId, picked.path);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.txCouldNotAddPhoto('$e'))),
        );
      }
    }
  }

  Future<void> _duplicate(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    final d = await db.getTransactionDetailById(widget.transactionId);
    if (d == null) return;
    final t = d.transaction;
    if (t.debtId != null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.txDebtDuplicate)),
        );
      }
      return;
    }
    // A duplicated paylater purchase is new paylater spending, so the
    // freeze gate applies — duplicating must not be a back door around
    // the lock the user set.
    InstallmentPlan? plan;
    if (t.kind == 'expense' && t.planId != null) {
      plan = await db.getInstallmentPlan(t.planId!);
    }
    if (plan != null) {
      final wallet = await db.getWalletById(t.walletId);
      if (wallet != null &&
          isPaylaterSpendBlocked(
            frozen: AppPrefs.paylaterFrozen,
            walletKind: wallet.kind,
            isNewExpense: true,
          )) {
        if (!context.mounted) return;
        final unfreeze = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.txPaylaterFrozen),
            content: Text(l10n.txPaylaterFrozenBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.commonCancel),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l10n.txUnfreezeAndSave),
              ),
            ],
          ),
        );
        if (unfreeze != true) return;
        await AppPrefs.setPaylaterFrozen(false);
      }
    }
    if (t.kind == 'transfer' && t.toWalletId != null) {
      // A duplicated payment is a plain transfer: it moves money
      // again, but it must not silently advance the plan — paying an
      // installment is the dashboard's job.
      var fee = 0;
      for (final f in await db.transferFeeRows(t.id)) {
        fee += f.amount;
      }
      await db.addTransfer(
        fromWalletId: t.walletId,
        toWalletId: t.toWalletId!,
        amount: t.amount,
        note: t.note,
        fee: fee,
      );
    } else {
      final newId = await db.addTransaction(TransactionsCompanion.insert(
        walletId: t.walletId,
        categoryId: t.categoryId,
        kind: t.kind,
        amount: t.amount,
        note: Value(t.note),
        memo: Value(t.memo),
        date: DateTime.now(),
      ));
      for (final photo in await db.watchPhotos(t.id).first) {
        await db.addPhoto(newId, photo.path);
      }
      if (plan != null) {
        // The copy is a new purchase with the same terms: a fresh
        // unpaid plan, anchored to today, linked to the new row.
        final planId = await db.addInstallmentPlan(
          walletId: t.walletId,
          name: plan.name,
          totalAmount: t.amount,
          installmentAmount: plan.installmentAmount,
          totalCount: plan.totalCount,
          createdAt: DateTime.now(),
        );
        await db.setTransactionPlan(newId, planId);
      }
    }
    // The copy is a real new record: reminders, budget alerts and the
    // suggester all treat it like a fresh save.
    await syncPaylaterReminder(db, t.walletId);
    if (t.toWalletId != null) await syncPaylaterReminder(db, t.toWalletId!);
    await checkBudgetAlerts(ref);
    if (AppPrefs.smartSuggestions) {
      unawaited(
        CategorySuggester(db).learn(note: t.note, categoryId: t.categoryId),
      );
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.txRecordDuplicated)));
      Navigator.of(context).pop();
    }
  }


}
