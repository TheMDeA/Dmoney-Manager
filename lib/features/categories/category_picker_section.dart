import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/category_icons.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/widgets/app_page_route.dart';
import '../../core/widgets/form_sheet.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import 'select_category_screen.dart';

/// Moves the category with [id] to the front of [cats] when it is present
/// but not already first. Used for the smart suggestion and the selection
/// so the interesting tile is always visible in the quick-pick grid.
void moveCategoryToFront(List<Category> cats, int? id) {
  if (id == null) return;
  final i = cats.indexWhere((c) => c.id == id);
  if (i > 0) {
    cats.insert(0, cats.removeAt(i));
  }
}

/// Compact category section for the form sheets: a two-column quick-pick
/// grid with the first few top-level categories plus an "All" shortcut
/// that opens the full-screen [SelectCategoryScreen]. Selecting there also
/// reports the category's kind, so sheets like the transaction form can
/// follow it.
///
/// When [suggestedId] is set (smart category suggestions), that category
/// moves to the front of the grid and gets a sparkle badge.
/// The selected category likewise always stays visible: if it isn't among
/// the quick picks, it takes the first slot (the explicit choice wins over
/// the suggestion).
class CategoryPickerSection extends ConsumerWidget {
  const CategoryPickerSection({
    super.key,
    required this.kind,
    required this.selectedId,
    required this.onSelected,
    this.label = 'Category',
    this.quickPickCount = 7,
    this.lockKind = false,
    this.suggestedId,
  });

  final String kind;
  final int? selectedId;
  final ValueChanged<Category> onSelected;
  final String label;

  /// How many categories appear as quick-pick tiles. The grid always has
  /// two columns; the last cell is the "All" shortcut.
  final int quickPickCount;
  final bool lockKind;

  /// Category id the smart suggester currently recommends, if any. It is
  /// moved to the front of the grid and badged.
  final int? suggestedId;

  Future<void> _openFullList(BuildContext context) async {
    final picked = await Navigator.of(context).push<Category>(
      AppPageRoute(
        builder: (_) => SelectCategoryScreen(
          initialKind: kind,
          selectedId: selectedId,
          lockKind: lockKind,
        ),
      ),
    );
    if (picked != null) onSelected(picked);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    // The const default label can't carry a locale; translate the
    // default value here so the section header follows the app language.
    // An explicit label passed by a caller is used as-is.
    final sectionLabel = label == 'Category' ? l10n.categorySectionLabel : label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FormSectionLabel(sectionLabel),
        StreamBuilder<List<int>>(
          stream: db.watchFrequentCategoryIds(kind),
          builder: (context, freqSnap) {
            final freqIds = freqSnap.data ?? const <int>[];
            final rankById = <int, int>{
              for (var i = 0; i < freqIds.length; i++) freqIds[i]: i,
            };
            return StreamBuilder<List<Category>>(
              stream: db.watchCategories(kind: kind, topLevelOnly: true),
              builder: (context, snap) {
                final cats = (snap.data ?? const <Category>[]).toList();
                if (rankById.isNotEmpty) {
                  cats.sort((a, b) {
                    final ra = rankById[a.id];
                    final rb = rankById[b.id];
                    if (ra != null && rb != null) return ra.compareTo(rb);
                    if (ra != null) return -1;
                    if (rb != null) return 1;
                    final byOrder = a.sortOrder.compareTo(b.sortOrder);
                    return byOrder != 0 ? byOrder : a.name.compareTo(b.name);
                  });
                }
                // Suggested category jumps to the front so it's always visible.
                moveCategoryToFront(cats, suggestedId);
                // Selected category stays visible too. Applied after the
                // suggestion move so the explicit choice wins.
                moveCategoryToFront(cats, selectedId);
                final picks = cats.take(quickPickCount).toList();
                return GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 3.4,
                  children: [
                    for (final c in picks) _categoryTile(context, c),
                    _allTile(context),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }

  Widget _categoryTile(BuildContext context, Category c) {
    final l10n = AppLocalizations.of(context)!;
    final selected = c.id == selectedId;
    final suggested = c.id == suggestedId && !selected;
    final color = colorFromHex(c.colorHex);
    final accent = context.accent;
    return InkWell(
      onTap: () {
        Haptics.light();
        onSelected(c);
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.14)
              : context.raised,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? accent : context.hairline,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
              child: Icon(iconForKey(c.iconKey),
                  color: onAccent(color), size: 16),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                c.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight:
                      selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? accent : null,
                ),
              ),
            ),
            if (selected)
              Icon(Icons.check_circle, size: 18, color: accent)
            else if (suggested)
              Tooltip(
                message: l10n.categorySuggestedTooltip,
                child: Icon(Icons.auto_awesome,
                    size: 18, color: accent),
              ),
          ],
        ),
      ),
    );
  }

  Widget _allTile(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final accent = context.accent;
    return InkWell(
      onTap: () {
        Haptics.light();
        // Unfocus the focused node directly (see FormDatePill): the
        // scope-level unfocus() can be a silent no-op.
        FocusManager.instance.primaryFocus?.unfocus();
        _openFullList(context);
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: accent.withValues(alpha: 0.35),
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.grid_view_rounded,
                  color: accent, size: 16),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l10n.commonAll,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: accent),
          ],
        ),
      ),
    );
  }
}
