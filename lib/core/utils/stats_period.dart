import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:intl/intl.dart';

import 'app_locale.dart';

/// Granularity options for the Stats screen date filter.
enum StatsPeriodKind {
  daily,
  weekly,
  monthly,
  quarterly,
  yearly,
  all,
  custom,
}

/// Immutable date-range selection for Stats and Structure screens.
///
/// Supports Daily, Weekly (Mon–Sun), Monthly, Quarterly (Q1–Q4), Yearly,
/// All transactions, and Custom date ranges.
class StatsPeriod {
  const StatsPeriod._({
    required this.kind,
    required this.anchor,
    this.customStart,
    this.customEnd,
  });

  factory StatsPeriod.daily(DateTime day) => StatsPeriod._(
    kind: StatsPeriodKind.daily,
    anchor: DateTime(day.year, day.month, day.day),
  );

  /// ISO week starting on Monday (weekday == 1).
  factory StatsPeriod.weekly(DateTime day) {
    final normalized = DateTime(day.year, day.month, day.day);
    final monday = normalized.subtract(Duration(days: normalized.weekday - 1));
    return StatsPeriod._(kind: StatsPeriodKind.weekly, anchor: monday);
  }

  factory StatsPeriod.monthly(DateTime month) => StatsPeriod._(
    kind: StatsPeriodKind.monthly,
    anchor: DateTime(month.year, month.month),
  );

  factory StatsPeriod.quarterly(DateTime date) {
    final qMonth = ((date.month - 1) ~/ 3) * 3 + 1;
    return StatsPeriod._(
      kind: StatsPeriodKind.quarterly,
      anchor: DateTime(date.year, qMonth),
    );
  }

  factory StatsPeriod.yearly(DateTime date) => StatsPeriod._(
    kind: StatsPeriodKind.yearly,
    anchor: DateTime(date.year),
  );

  factory StatsPeriod.all() => StatsPeriod._(
    kind: StatsPeriodKind.all,
    anchor: DateTime(1970, 1, 1),
  );

  factory StatsPeriod.custom(DateTime start, DateTime end) {
    var s = DateTime(start.year, start.month, start.day);
    var e = DateTime(end.year, end.month, end.day);
    if (e.isBefore(s)) {
      final tmp = s;
      s = e;
      e = tmp;
    }
    return StatsPeriod._(
      kind: StatsPeriodKind.custom,
      anchor: s,
      customStart: s,
      customEnd: e,
    );
  }

  /// Creates a period of [kind] centered on [reference] (defaulting to now).
  factory StatsPeriod.forKind(StatsPeriodKind kind, [DateTime? reference]) {
    final ref = reference ?? DateTime.now();
    return switch (kind) {
      StatsPeriodKind.daily => StatsPeriod.daily(ref),
      StatsPeriodKind.weekly => StatsPeriod.weekly(ref),
      StatsPeriodKind.monthly => StatsPeriod.monthly(ref),
      StatsPeriodKind.quarterly => StatsPeriod.quarterly(ref),
      StatsPeriodKind.yearly => StatsPeriod.yearly(ref),
      StatsPeriodKind.all => StatsPeriod.all(),
      StatsPeriodKind.custom => StatsPeriod.custom(
        DateTime(ref.year, ref.month, 1),
        DateTime(ref.year, ref.month, ref.day),
      ),
    };
  }

  final StatsPeriodKind kind;
  final DateTime anchor;
  final DateTime? customStart;
  final DateTime? customEnd;

  /// Inclusive start of this period (`00:00:00`).
  DateTime get from {
    return switch (kind) {
      StatsPeriodKind.daily => anchor,
      StatsPeriodKind.weekly => anchor,
      StatsPeriodKind.monthly => DateTime(anchor.year, anchor.month),
      StatsPeriodKind.quarterly => DateTime(anchor.year, anchor.month),
      StatsPeriodKind.yearly => DateTime(anchor.year, 1, 1),
      StatsPeriodKind.all => DateTime(1970, 1, 1),
      StatsPeriodKind.custom => customStart ?? anchor,
    };
  }

  /// Inclusive end of this period (`23:59:59`).
  DateTime get to {
    return switch (kind) {
      StatsPeriodKind.daily => DateTime(
        anchor.year,
        anchor.month,
        anchor.day,
        23,
        59,
        59,
      ),
      StatsPeriodKind.weekly => DateTime(
        anchor.year,
        anchor.month,
        anchor.day + 6,
        23,
        59,
        59,
      ),
      StatsPeriodKind.monthly => DateTime(
        anchor.year,
        anchor.month + 1,
      ).subtract(const Duration(seconds: 1)),
      StatsPeriodKind.quarterly => DateTime(
        anchor.year,
        anchor.month + 3,
      ).subtract(const Duration(seconds: 1)),
      StatsPeriodKind.yearly => DateTime(
        anchor.year + 1,
        1,
        1,
      ).subtract(const Duration(seconds: 1)),
      StatsPeriodKind.all => DateTime(2100, 1, 1),
      StatsPeriodKind.custom => DateTime(
        (customEnd ?? anchor).year,
        (customEnd ?? anchor).month,
        (customEnd ?? anchor).day,
        23,
        59,
        59,
      ),
    };
  }

  /// Whether `<` and `>` chevrons can step this period backward/forward.
  bool get canShift => kind != StatsPeriodKind.all;

  /// Total calendar days covered by a bounded period (0 for [StatsPeriodKind.all]).
  int get totalDays {
    if (kind == StatsPeriodKind.all) return 0;
    final startDay = DateTime(from.year, from.month, from.day);
    final endDay = DateTime(to.year, to.month, to.day);
    return endDay.difference(startDay).inDays + 1;
  }

  /// Elapsed days in this period up to [now] (for daily pace insights).
  int elapsedDays([DateTime? now]) {
    if (kind == StatsPeriodKind.all) return 0;
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final startDay = DateTime(from.year, from.month, from.day);
    final endDay = DateTime(to.year, to.month, to.day);
    if (today.isBefore(startDay)) return 0;
    if (!today.isBefore(endDay)) return totalDays;
    return today.difference(startDay).inDays + 1;
  }

  /// True when this period represents the current day/week/month/quarter/year,
  /// or when it is `all`/`custom` (no "jump to current" pill needed).
  bool isCurrent([DateTime? now]) {
    if (kind == StatsPeriodKind.all || kind == StatsPeriodKind.custom) {
      return true;
    }
    return this == StatsPeriod.forKind(kind, now ?? DateTime.now());
  }

  /// Shifts this period by [delta] steps (`-1` previous, `+1` next).
  StatsPeriod shift(int delta) {
    if (delta == 0 || !canShift) return this;
    return switch (kind) {
      StatsPeriodKind.daily => StatsPeriod.daily(
        DateTime(anchor.year, anchor.month, anchor.day + delta),
      ),
      StatsPeriodKind.weekly => StatsPeriod.weekly(
        DateTime(anchor.year, anchor.month, anchor.day + delta * 7),
      ),
      StatsPeriodKind.monthly => StatsPeriod.monthly(
        DateTime(anchor.year, anchor.month + delta),
      ),
      StatsPeriodKind.quarterly => StatsPeriod.quarterly(
        DateTime(anchor.year, anchor.month + delta * 3),
      ),
      StatsPeriodKind.yearly => StatsPeriod.yearly(
        DateTime(anchor.year + delta),
      ),
      StatsPeriodKind.custom => StatsPeriod.custom(
        DateTime(from.year, from.month, from.day + delta * totalDays),
        DateTime(to.year, to.month, to.day + delta * totalDays),
      ),
      StatsPeriodKind.all => this,
    };
  }

  /// Immediately preceding period for comparison insights, or null for `all`.
  StatsPeriod? get previous => kind == StatsPeriodKind.all ? null : shift(-1);

  /// Representative month for screens that still take a month anchor.
  DateTime get representativeMonth {
    if (kind == StatsPeriodKind.all) {
      final now = DateTime.now();
      return DateTime(now.year, now.month);
    }
    return DateTime(from.year, from.month);
  }

  /// Human-readable label shown in the `< label >` selector bar.
  String label(AppLocalizations l10n) {
    final locale = appLocaleCode;
    return switch (kind) {
      StatsPeriodKind.daily => DateFormat('d MMM yyyy', locale).format(anchor),
      StatsPeriodKind.weekly => _formatRange(from, to, locale),
      StatsPeriodKind.monthly => DateFormat('MMM yyyy', locale).format(anchor),
      StatsPeriodKind.quarterly => _formatQuarter(anchor),
      StatsPeriodKind.yearly => '${anchor.year}',
      StatsPeriodKind.all => l10n.statsPeriodAllTransactions,
      StatsPeriodKind.custom => _formatRange(from, to, locale),
    };
  }

  /// Short label for the "jump to current period" header pill.
  String jumpToCurrentLabel(AppLocalizations l10n) {
    return switch (kind) {
      StatsPeriodKind.daily => l10n.commonToday,
      StatsPeriodKind.weekly => l10n.statsThisWeek,
      StatsPeriodKind.monthly => l10n.exportThisMonth,
      StatsPeriodKind.quarterly => l10n.statsThisQuarter,
      StatsPeriodKind.yearly => l10n.statsThisYear,
      StatsPeriodKind.all || StatsPeriodKind.custom => l10n.exportThisMonth,
    };
  }

  static String _formatQuarter(DateTime start) {
    final q = ((start.month - 1) ~/ 3) + 1;
    final names = monthAbbreviations();
    final first = names[start.month - 1];
    final last = names[start.month + 1];
    return 'Q$q ${start.year} ($first – $last)';
  }

  static String _formatRange(DateTime start, DateTime end, String locale) {
    final s = DateTime(start.year, start.month, start.day);
    final e = DateTime(end.year, end.month, end.day);
    if (s == e) {
      return DateFormat('d MMM yyyy', locale).format(s);
    }
    if (s.year == e.year && s.month == e.month) {
      final monthYear = DateFormat('MMM yyyy', locale).format(e);
      return '${s.day} – ${e.day} $monthYear';
    }
    if (s.year == e.year) {
      final sFmt = DateFormat('d MMM', locale).format(s);
      final eFmt = DateFormat('d MMM yyyy', locale).format(e);
      return '$sFmt – $eFmt';
    }
    final sFmt = DateFormat('d MMM yyyy', locale).format(s);
    final eFmt = DateFormat('d MMM yyyy', locale).format(e);
    return '$sFmt – $eFmt';
  }

  @override
  bool operator ==(Object other) =>
      other is StatsPeriod &&
      other.kind == kind &&
      other.anchor == anchor &&
      other.customStart == customStart &&
      other.customEnd == customEnd;

  @override
  int get hashCode => Object.hash(kind, anchor, customStart, customEnd);

  @override
  String toString() => 'StatsPeriod($kind, $from .. $to)';
}
