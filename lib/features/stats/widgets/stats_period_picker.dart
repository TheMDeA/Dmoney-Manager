import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_accents.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/utils/haptics.dart';
import '../../../core/utils/stats_period.dart';

/// Opens the date-filter bottom sheet matching the 7 period modes:
/// Daily (1), Weekly (7), Monthly (31), Quarterly (90), Yearly (12),
/// All (∞), and Custom (date range picker).
///
/// Returns the newly chosen [StatsPeriod], or null if dismissed/cancelled.
Future<StatsPeriod?> showStatsPeriodSheet(
  BuildContext context, {
  required StatsPeriod current,
}) async {
  final pickedKind = await showModalBottomSheet<StatsPeriodKind>(
    context: context,
    isScrollControlled: true,
    sheetAnimationStyle: AppMotion.sheetAnimationStyle,
    builder: (_) => _StatsPeriodSheet(selected: current.kind),
  );
  if (pickedKind == null || !context.mounted) return null;

  if (pickedKind == StatsPeriodKind.custom) {
    return showStatsCustomRangePicker(context, current: current);
  }
  return StatsPeriod.forKind(pickedKind);
}

/// Opens Flutter's date range picker for [StatsPeriodKind.custom].
Future<StatsPeriod?> showStatsCustomRangePicker(
  BuildContext context, {
  required StatsPeriod current,
}) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final initialStart = current.kind == StatsPeriodKind.custom
      ? current.from
      : DateTime(today.year, today.month, 1);
  final initialEnd = current.kind == StatsPeriodKind.custom
      ? DateTime(current.to.year, current.to.month, current.to.day)
      : today;
  final lastDate = DateTime(now.year + 5, 12, 31);
  final clampedEnd = initialEnd.isAfter(lastDate) ? lastDate : initialEnd;
  final clampedStart = initialStart.isAfter(clampedEnd)
      ? clampedEnd
      : initialStart;

  final range = await showDateRangePicker(
    context: context,
    firstDate: DateTime(2000, 1, 1),
    lastDate: lastDate,
    initialDateRange: DateTimeRange(start: clampedStart, end: clampedEnd),
  );
  if (range == null) return null;
  return StatsPeriod.custom(range.start, range.end);
}

/// Calendar icon with the period badge (`1`, `7`, `31`, `90`, `12`, `∞`)
/// or edit pencil for Custom.
class StatsPeriodBadgeIcon extends StatelessWidget {
  const StatsPeriodBadgeIcon({
    super.key,
    required this.kind,
    this.size = 24,
    this.color,
  });

  final StatsPeriodKind kind;
  final double size;
  final Color? color;

  String get _badge => switch (kind) {
    StatsPeriodKind.daily => '1',
    StatsPeriodKind.weekly => '7',
    StatsPeriodKind.monthly => '31',
    StatsPeriodKind.quarterly => '90',
    StatsPeriodKind.yearly => '12',
    StatsPeriodKind.all => '∞',
    StatsPeriodKind.custom => '',
  };

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? Theme.of(context).colorScheme.onSurface;
    if (kind == StatsPeriodKind.custom) {
      return Icon(Icons.edit_outlined, size: size, color: effectiveColor);
    }
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size.square(size),
            painter: _CalendarFramePainter(color: effectiveColor),
          ),
          Positioned(
            bottom: size * 0.14,
            child: Text(
              _badge,
              style: TextStyle(
                color: effectiveColor,
                fontSize: kind == StatsPeriodKind.all
                    ? size * 0.46
                    : _badge.length > 1
                    ? size * 0.36
                    : size * 0.40,
                fontWeight: FontWeight.w700,
                height: 1.0,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CalendarFramePainter extends CustomPainter {
  const _CalendarFramePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.075).clamp(1.4, 2.2)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final left = size.width * 0.12;
    final right = size.width * 0.88;
    final top = size.height * 0.22;
    final bottom = size.height * 0.90;
    final radius = Radius.circular(size.width * 0.14);

    // Outer calendar body
    canvas.drawRRect(
      RRect.fromLTRBR(left, top, right, bottom, radius),
      stroke,
    );

    // Top divider line
    final barY = size.height * 0.40;
    canvas.drawLine(Offset(left, barY), Offset(right, barY), stroke);

    // Left & right binding lugs
    final lugTop = size.height * 0.10;
    final lugBottom = size.height * 0.27;
    canvas.drawLine(
      Offset(size.width * 0.33, lugTop),
      Offset(size.width * 0.33, lugBottom),
      stroke,
    );
    canvas.drawLine(
      Offset(size.width * 0.67, lugTop),
      Offset(size.width * 0.67, lugBottom),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _CalendarFramePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Circular header action button that shows the active period badge icon and
/// opens the date-filter bottom sheet.
class StatsPeriodFilterButton extends StatelessWidget {
  const StatsPeriodFilterButton({
    super.key,
    required this.kind,
    required this.onTap,
  });

  final StatsPeriodKind kind;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final accent = context.accent;
    final isFiltered = kind != StatsPeriodKind.monthly;
    return Tooltip(
      message: l10n.statsPeriodFilterTooltip,
      child: Material(
        color: isFiltered
            ? accent.withValues(alpha: 0.14)
            : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.65,
              ),
        shape: CircleBorder(
          side: BorderSide(
            color: isFiltered
                ? accent.withValues(alpha: 0.45)
                : context.hairline,
          ),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () {
            Haptics.select();
            onTap();
          },
          child: SizedBox(
            width: 38,
            height: 38,
            child: Center(
              child: StatsPeriodBadgeIcon(
                kind: kind,
                size: 20,
                color: isFiltered
                    ? accent
                    : Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "< Dec 2026 >" / "< All transactions >" — directional period selector bar
/// pinned beneath the Stats header.
class StatsPeriodSelector extends StatefulWidget {
  const StatsPeriodSelector({
    super.key,
    required this.period,
    required this.onShift,
    required this.onPick,
  });

  final StatsPeriod period;
  final ValueChanged<int> onShift;
  final VoidCallback onPick;

  @override
  State<StatsPeriodSelector> createState() => _StatsPeriodSelectorState();
}

class _StatsPeriodSelectorState extends State<StatsPeriodSelector> {
  int _slideDir = 1;

  @override
  void didUpdateWidget(covariant StatsPeriodSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.period != widget.period) {
      if (oldWidget.period.kind == widget.period.kind) {
        _slideDir = widget.period.from.isAfter(oldWidget.period.from) ? 1 : -1;
      } else {
        _slideDir = 1;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final disabled = MediaQuery.disableAnimationsOf(context);
    final label = widget.period.label(l10n);
    final canShift = widget.period.canShift;
    final mutedColor = context.textMuted.withValues(alpha: 0.35);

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
              onPressed: canShift
                  ? () {
                      Haptics.select();
                      widget.onShift(-1);
                    }
                  : null,
              icon: Icon(
                Icons.chevron_left,
                size: 20,
                color: canShift ? null : mutedColor,
              ),
            ),
            Flexible(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Haptics.select();
                  widget.onPick();
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 112),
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
                          final incoming = child.key == ValueKey(widget.period);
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
                        child: Padding(
                          key: ValueKey(widget.period),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              padding: EdgeInsets.zero,
              onPressed: canShift
                  ? () {
                      Haptics.select();
                      widget.onShift(1);
                    }
                  : null,
              icon: Icon(
                Icons.chevron_right,
                size: 20,
                color: canShift ? null : mutedColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsPeriodSheet extends StatelessWidget {
  const _StatsPeriodSheet({required this.selected});

  final StatsPeriodKind selected;

  String _labelFor(StatsPeriodKind kind, AppLocalizations l10n) =>
      switch (kind) {
        StatsPeriodKind.daily => l10n.statsPeriodDaily,
        StatsPeriodKind.weekly => l10n.statsPeriodWeekly,
        StatsPeriodKind.monthly => l10n.statsPeriodMonthly,
        StatsPeriodKind.quarterly => l10n.statsPeriodQuarterly,
        StatsPeriodKind.yearly => l10n.statsPeriodYearly,
        StatsPeriodKind.all => l10n.statsPeriodAll,
        StatsPeriodKind.custom => l10n.statsPeriodCustom,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final accent = context.accent;
    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : Colors.black;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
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
            const SizedBox(height: 10),
            for (final kind in StatsPeriodKind.values)
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  Haptics.select();
                  Navigator.of(context).pop(kind);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      StatsPeriodBadgeIcon(
                        kind: kind,
                        size: 24,
                        color: kind == selected
                            ? accent
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Text(
                          _labelFor(kind, l10n),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: kind == selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: kind == selected
                                ? Theme.of(context).colorScheme.onSurface
                                : Theme.of(
                                    context,
                                  ).colorScheme.onSurface.withValues(alpha: 0.9),
                          ),
                        ),
                      ),
                      AnimatedContainer(
                        duration: AppMotion.fast,
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: kind == selected ? accent : Colors.transparent,
                          border: Border.all(
                            color: kind == selected
                                ? accent
                                : context.textMuted.withValues(alpha: 0.45),
                            width: 1.8,
                          ),
                        ),
                        child: kind == selected
                            ? Icon(Icons.check, size: 15, color: onAccent)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
