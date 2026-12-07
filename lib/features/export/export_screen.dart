import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/services/app_prefs.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_accents.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/section_header.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';

/// Export data to CSV / Excel for analysis, backup, or printing.
class ExportScreen extends ConsumerStatefulWidget {
  const ExportScreen({super.key});

  @override
  ConsumerState<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends ConsumerState<ExportScreen> {
  String _format = 'csv';
  String _range = 'month';
  bool _includeTransactions = true;
  bool _includeBudgets = true;
  bool _includeDebts = true;
  bool _exporting = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.exportTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SectionHeader(title: l10n.exportFormat),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'csv', label: Text('CSV')),
              ButtonSegment(value: 'excel', label: Text('Excel')),
            ],
            selected: {_format},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _format = s.first),
          ),
          SectionHeader(title: l10n.exportDateRange),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'month', label: Text(l10n.exportThisMonth)),
              ButtonSegment(
                value: 'quarter',
                label: Text(l10n.exportThreeMonths),
              ),
              ButtonSegment(value: 'all', label: Text(l10n.exportAllTime)),
            ],
            selected: {_range},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _range = s.first),
          ),
          SectionHeader(title: l10n.exportInclude),
          SwitchListTile(
            value: _includeTransactions,
            onChanged: (v) => setState(() => _includeTransactions = v),
            title: Text(l10n.exportTransactions),
          ),
          SwitchListTile(
            value: _includeBudgets,
            onChanged: (v) => setState(() => _includeBudgets = v),
            title: Text(l10n.exportBudgetsGoals),
          ),
          SwitchListTile(
            value: _includeDebts,
            onChanged: (v) => setState(() => _includeDebts = v),
            title: Text(l10n.exportDebts),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _exporting ? null : _export,
            icon: _exporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.file_download_outlined),
            label: Text(_exporting ? l10n.exportExporting : l10n.exportExport),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              backgroundColor: context.accent,
              foregroundColor: onAccent(context.accent),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.exportNote,
            style: TextStyle(color: context.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  (DateTime, DateTime) _bounds() {
    final now = DateTime.now();
    switch (_range) {
      case 'month':
        return (DateTime(now.year, now.month), now);
      case 'quarter':
        return (DateTime(now.year, now.month - 3, now.day), now);
      default:
        return (DateTime(2000), now);
    }
  }

  Future<void> _export() async {
    final l10n = AppLocalizations.of(context)!;
    if (!_includeTransactions && !_includeBudgets && !_includeDebts) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.exportSelectDataset)));
      return;
    }
    setState(() => _exporting = true);
    try {
      final db = ref.read(databaseProvider);
      final (from, to) = _bounds();
      final ext = _format == 'csv' ? 'csv' : 'xlsx';

      late final List<int> bytes;
      if (_format == 'csv') {
        // UTF-8, with the BOM so Excel detects the encoding — the old
        // `.codeUnits` wrote UTF-16 code units truncated to bytes,
        // corrupting any non-ASCII note or name in the file.
        bytes = utf8.encode('\uFEFF${await _buildCsv(db, from, to)}');
      } else {
        bytes = await _buildExcel(db, from, to);
      }

      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/money_manager_export_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      await file.writeAsBytes(bytes);

      if (mounted) {
        await SharePlus.instance.share(
          ShareParams(text: l10n.exportShareText, files: [XFile(file.path)]),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.exportReady)));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.exportFailed('$e'))));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<String> _buildCsv(AppDatabase db, DateTime from, DateTime to) async {
    final code = AppPrefs.currencyCode;
    final rows = <List<dynamic>>[];
    if (_includeTransactions) {
      final txs = await db.getTransactionsInRange(from, to);
      rows.add(['TRANSACTIONS']);
      rows.add([
        'Date',
        'Wallet',
        'Category',
        'Type',
        'Amount ($code)',
        'Description',
        'Memo',
      ]);
      for (final d in txs) {
        rows.add([
          formatDate(d.transaction.date),
          d.wallet.name,
          d.category.name,
          d.transaction.kind,
          d.transaction.amount,
          d.transaction.note,
          d.transaction.memo,
        ]);
      }
      rows.add([]);
    }
    if (_includeBudgets) {
      final budgets = await db.select(db.budgets).get();
      final cats = {
        for (final c in await db.select(db.categories).get()) c.id: c.name,
      };
      rows.add(['BUDGETS']);
      rows.add(['Month', 'Category', 'Limit ($code)']);
      for (final b in budgets) {
        rows.add([b.month, cats[b.categoryId] ?? '', b.limit]);
      }
      rows.add([]);
      final goals = await db.select(db.goals).get();
      rows.add(['SAVINGS GOALS']);
      rows.add(['Goal', 'Target ($code)', 'Saved ($code)']);
      for (final g in goals) {
        rows.add([g.name, g.target, g.saved]);
      }
      rows.add([]);
    }
    if (_includeDebts) {
      final debts = await db.select(db.debts).get();
      rows.add(['DEBTS']);
      rows.add(['Person', 'Note', 'Direction', 'Amount ($code)', 'Paid']);
      for (final d in debts) {
        rows.add([
          d.person,
          d.note,
          d.direction,
          d.amount,
          d.isPaid ? 'yes' : 'no',
        ]);
      }
    }
    return Csv().encode(rows);
  }

  Future<List<int>> _buildExcel(
    AppDatabase db,
    DateTime from,
    DateTime to,
  ) async {
    final code = AppPrefs.currencyCode;
    final excel = Excel.createExcel();
    excel.delete('Sheet1');

    if (_includeTransactions) {
      final txs = await db.getTransactionsInRange(from, to);
      final sheet = excel['Transactions'];
      sheet.appendRow([
        TextCellValue('Date'),
        TextCellValue('Wallet'),
        TextCellValue('Category'),
        TextCellValue('Type'),
        TextCellValue('Amount ($code)'),
        TextCellValue('Description'),
        TextCellValue('Memo'),
      ]);
      for (final d in txs) {
        sheet.appendRow([
          TextCellValue(formatDate(d.transaction.date)),
          TextCellValue(d.wallet.name),
          TextCellValue(d.category.name),
          TextCellValue(d.transaction.kind),
          IntCellValue(d.transaction.amount),
          TextCellValue(d.transaction.note),
          TextCellValue(d.transaction.memo),
        ]);
      }
    }
    if (_includeBudgets) {
      final budgets = await db.select(db.budgets).get();
      final cats = {
        for (final c in await db.select(db.categories).get()) c.id: c.name,
      };
      final sheet = excel['Budgets'];
      sheet.appendRow([
        TextCellValue('Month'),
        TextCellValue('Category'),
        TextCellValue('Limit ($code)'),
      ]);
      for (final b in budgets) {
        sheet.appendRow([
          TextCellValue(b.month),
          TextCellValue(cats[b.categoryId] ?? ''),
          IntCellValue(b.limit),
        ]);
      }
      final goals = await db.select(db.goals).get();
      final gSheet = excel['Goals'];
      gSheet.appendRow([
        TextCellValue('Goal'),
        TextCellValue('Target ($code)'),
        TextCellValue('Saved ($code)'),
      ]);
      for (final g in goals) {
        gSheet.appendRow([
          TextCellValue(g.name),
          IntCellValue(g.target),
          IntCellValue(g.saved),
        ]);
      }
    }
    if (_includeDebts) {
      final debts = await db.select(db.debts).get();
      final sheet = excel['Debts'];
      sheet.appendRow([
        TextCellValue('Person'),
        TextCellValue('Note'),
        TextCellValue('Direction'),
        TextCellValue('Amount ($code)'),
        TextCellValue('Paid'),
      ]);
      for (final d in debts) {
        sheet.appendRow([
          TextCellValue(d.person),
          TextCellValue(d.note),
          TextCellValue(d.direction),
          IntCellValue(d.amount),
          TextCellValue(d.isPaid ? 'yes' : 'no'),
        ]);
      }
    }
    return excel.save() ?? [];
  }
}
