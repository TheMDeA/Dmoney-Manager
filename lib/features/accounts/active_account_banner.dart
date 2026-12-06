import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../data/database/app_database.dart';
import '../../l10n/app_localizations.dart';
import '../../state/providers.dart';
import 'account_switcher_sheet.dart';

/// Compact indicator shown on scoped screens (Transactions, Calendar, Search)
/// whenever a specific account filter is active, so filtered views never look
/// like missing records. Tapping switches accounts; tapping X returns to All.
class ActiveAccountBanner extends ConsumerWidget {
  const ActiveAccountBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedId = ref.watch(selectedAccountProvider);
    if (selectedId == null) return const SizedBox.shrink();
    final accounts =
        ref.watch(accountsStreamProvider).asData?.value ?? const <Account>[];
    Account? selected;
    for (final a in accounts) {
      if (a.id == selectedId) {
        selected = a;
        break;
      }
    }
    if (selected == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final color = colorFromHex(selected.colorHex);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Material(
        color: color.withValues(alpha: 0.12),
        shape: StadiumBorder(
          side: BorderSide(color: color.withValues(alpha: 0.4)),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () {
            Haptics.select();
            showAccountSwitcherSheet(context);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    selected.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.keyboard_arrow_down,
                  size: 16,
                  color: context.textMuted,
                ),
                IconButton(
                  tooltip: l10n.accountAll,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.close, size: 16, color: context.textMuted),
                  onPressed: () {
                    Haptics.light();
                    ref.read(selectedAccountProvider.notifier).select(null);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
