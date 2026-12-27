import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_accents.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/utils/app_locale.dart';
import '../../../core/utils/haptics.dart';

/// Opens the bottom-sheet month/year picker; returns the picked month or null.
Future<DateTime?> showMonthYearPicker(
    BuildContext context, DateTime initial) {
  return showModalBottomSheet<DateTime>(
    context: context,
    sheetAnimationStyle: AppMotion.sheetAnimationStyle,
    builder: (_) => MonthPicker(initial: initial),
  );
}

/// "< Oct 2026 >" — chevrons shift the month, tapping the label opens the
/// month/year picker. Shared by the transaction history and wallet screens.
class MonthSelector extends StatefulWidget {
  const MonthSelector({
    super.key,
    required this.month,
    required this.onShift,
    required this.onPick,
  });

  final DateTime month;
  final ValueChanged<int> onShift;
  final VoidCallback onPick;

  @override
  State<MonthSelector> createState() => _MonthSelectorState();
}

class _MonthSelectorState extends State<MonthSelector> {
  int _slideDir = 1;

  @override
  void didUpdateWidget(covariant MonthSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldKey = DateTime(oldWidget.month.year, oldWidget.month.month);
    final newKey = DateTime(widget.month.year, widget.month.month);
    if (newKey != oldKey) {
      _slideDir = newKey.isAfter(oldKey) ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = MediaQuery.disableAnimationsOf(context);
    final monthKey = DateTime(widget.month.year, widget.month.month);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.white.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: context.hairline),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              padding: EdgeInsets.zero,
              onPressed: () {
                Haptics.select();
                widget.onShift(-1);
              },
              icon: const Icon(Icons.chevron_left, size: 20),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Haptics.select();
                widget.onPick();
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 108),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: AnimatedSize(
                    duration: disabled
                        ? const Duration(milliseconds: 1)
                        : AppMotion.normal,
                    curve: AppMotion.enter,
                    alignment: Alignment.center,
                    child: ClipRect(
                      child: AnimatedSwitcher(
                        duration: disabled ? Duration.zero : AppMotion.normal,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              alignment: Alignment.center,
                              children: [
                                for (final prev in previousChildren)
                                  Positioned.fill(
                                    child: Center(child: prev),
                                  ),
                                ?currentChild,
                              ],
                            ),
                        transitionBuilder: (child, animation) {
                          final incoming = child.key == ValueKey(monthKey);
                          final begin = incoming
                              ? Offset(0.35 * _slideDir, 0)
                              : Offset(-0.35 * _slideDir, 0);
                          final curve = incoming
                              ? AppMotion.enter
                              : AppMotion.exit;
                          final curved = animation.drive(
                            CurveTween(curve: curve),
                          );
                          return SlideTransition(
                            position: curved.drive(
                              Tween<Offset>(begin: begin, end: Offset.zero),
                            ),
                            child: FadeTransition(opacity: curved, child: child),
                          );
                        },
                        child: Text(
                          DateFormat(
                            'MMM yyyy',
                            appLocaleCode,
                          ).format(widget.month),
                          key: ValueKey(monthKey),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              padding: EdgeInsets.zero,
              onPressed: () {
                Haptics.select();
                widget.onShift(1);
              },
              icon: const Icon(Icons.chevron_right, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom-sheet month/year picker. Future months are disabled.
class MonthPicker extends StatefulWidget {
  const MonthPicker({super.key, required this.initial});

  final DateTime initial;

  @override
  State<MonthPicker> createState() => _MonthPickerState();
}

class _MonthPickerState extends State<MonthPicker> {
  late int _year = widget.initial.year;
  int _yearDir = 1;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final disabled = MediaQuery.disableAnimationsOf(context);
    final names = monthAbbreviations();
    final now = DateTime.now();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: context.hairline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: () {
                    Haptics.select();
                    setState(() {
                      _yearDir = -1;
                      _year--;
                    });
                  },
                  icon: const Icon(Icons.chevron_left),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 64),
                  child: ClipRect(
                    child: AnimatedSwitcher(
                      duration: disabled ? Duration.zero : AppMotion.fast,
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        alignment: Alignment.center,
                        children: [...previousChildren, ?currentChild],
                      ),
                      transitionBuilder: (child, animation) {
                        final incoming = child.key == ValueKey(_year);
                        final begin = incoming
                            ? Offset(0.35 * _yearDir, 0)
                            : Offset(-0.35 * _yearDir, 0);
                        return SlideTransition(
                          position: Tween<Offset>(
                            begin: begin,
                            end: Offset.zero,
                          ).animate(animation),
                          child: FadeTransition(
                            opacity: animation,
                            child: child,
                          ),
                        );
                      },
                      child: Text(
                        '$_year',
                        key: ValueKey(_year),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _year < now.year
                      ? () {
                          Haptics.select();
                          setState(() {
                            _yearDir = 1;
                            _year++;
                          });
                        }
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            TextButton.icon(
              onPressed: () {
                Haptics.select();
                Navigator.of(context).pop(DateTime(now.year, now.month));
              },
              icon: const Icon(Icons.today_outlined, size: 16),
              label: Text(l10n.txCurrentMonth),
              style: TextButton.styleFrom(
                foregroundColor: context.accent,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(height: 4),
            const SizedBox(height: 8),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate:
                  const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 1.8,
              ),
              itemCount: 12,
              itemBuilder: (_, m) {
                final selected = _year == widget.initial.year &&
                    m + 1 == widget.initial.month;
                final future =
                    _year > now.year || (_year == now.year && m + 1 > now.month);
                return Material(
                  color: selected
                      ? context.accent
                      : context.raised,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: future
                        ? null
                        : () {
                            Haptics.select();
                            Navigator.of(context)
                                .pop(DateTime(_year, m + 1));
                          },
                    child: Center(
                      child: Text(
                        names[m],
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? onAccent(context.accent)
                              : future
                                  ? context.textMuted.withValues(alpha: 0.4)
                                  : context.textPrimary,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
