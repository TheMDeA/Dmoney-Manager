import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/wallets/wallets_screen.dart';
import 'package:dmoney_manager/state/providers.dart';

/// Regression test for the wallet card stack redesign.
///
/// Covers the three defects Miko reported from screenshots:
/// 1. Focus switches must animate (stable ValueKeys directly on the
///    AnimatedPositioned, no keyless Builder in between that would destroy
///    and recreate the positioned widgets on reorder).
/// 2. The fan's visible strip must be each card's TOP (compact header), not
///    a slice through the middle of the card content.
/// 3. Tucked cards must stay fully opaque (dimmed overlapping cards blend
///    their text into an unreadable jumble).
void main() {
  testWidgets('wallet stack fans, focuses, and animates cleanly',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
    await initializeDateFormatting();
    final db = AppDatabase.forTesting(NativeDatabase.memory());

    final ids = <int>[];
    for (final (name, kind, balance, color) in [
      ('Cash', 'cash', 30832739, '#00E5A0'),
      ('BCA', 'bank', 195774928, '#1E5EFF'),
      ('GoPay', 'ewallet', 18877420, '#00AED6'),
      ('Jago', 'bank', 0, '#FFB300'),
    ]) {
      ids.add(
        await db.addWallet(
          WalletsCompanion.insert(
            accountId: 1,
            name: name,
            kind: kind,
            balance: Value(balance),
            initialAmount: Value(balance),
            colorHex: Value(color),
          ),
        ),
      );
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(localizationsDelegates: AppLocalizations.localizationsDelegates, supportedLocales: AppLocalizations.supportedLocales, home: WalletsScreen()),
      ),
    );
    await tester.pump();
    // Let streams emit and the entrance animation finish.
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);

    // Rendered geometry (the widget's top/height are animation targets).
    // Measured as card-to-card differences so the stack's screen offset
    // cancels out.
    double renderedTop(int id) => tester.getTopLeft(find.byKey(ValueKey(id))).dy;
    double renderedHeight(int id) => tester.getSize(find.byKey(ValueKey(id))).height;

    // Fan geometry: card i sits 104px below card 0, all 136 tall.
    expect(renderedTop(ids[1]) - renderedTop(ids[0]), 104);
    expect(renderedTop(ids[2]) - renderedTop(ids[0]), 208);
    expect(renderedTop(ids[3]) - renderedTop(ids[0]), 312);
    for (final id in ids) {
      expect(renderedHeight(id), 136);
    }

    // No dimming on any card in the stack: cards must stay opaque.
    for (final id in ids) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey(id)),
          matching: find.byType(AnimatedOpacity),
        ),
        findsNothing,
      );
    }

    // Tap the second card's header (visible strip is the card top).
    await tester.tap(find.text('BCA'));
    await tester.pump();
    // Stagger delays (up to 2*45ms here) must fire before cards move.
    await tester.pump(const Duration(milliseconds: 120));
    // Mid-animation the card must be BETWEEN fan and focused geometry:
    // animating, not jumping.
    await tester.pump(const Duration(milliseconds: 200));
    // BCA travels from +104 (fan) to -272 (focused, above Cash): mid-flight
    // it must be strictly between, proving it animates instead of jumping.
    final midTop = renderedTop(ids[1]) - renderedTop(ids[0]);
    expect(midTop, lessThan(104));
    expect(midTop, greaterThan(-272));
    final midHeight = renderedHeight(ids[1]);
    expect(midHeight, greaterThan(136));
    expect(midHeight, lessThan(256));

    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    // Focused card expanded dynamically to 256px (0 transactions); others
    // tucked below as compact 116px headers with 10px gaps, in fan order.
    expect(renderedTop(ids[1]) - renderedTop(ids[0]), lessThan(0));
    expect(renderedHeight(ids[1]), 256);
    expect(renderedTop(ids[0]) - renderedTop(ids[1]), 256 + 16);
    expect(renderedTop(ids[2]) - renderedTop(ids[1]), 256 + 16 + 126);
    expect(renderedTop(ids[3]) - renderedTop(ids[1]), 256 + 16 + 252);
    expect(renderedHeight(ids[0]), 116);
    expect(renderedHeight(ids[2]), 116);
    expect(renderedHeight(ids[3]), 116);

    // Switching focus to another card animates too (keys stay stable
    // across the reorder): GoPay's height must be mid-flight, not jumped.
    await tester.ensureVisible(find.text('GoPay'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('GoPay'));
    await tester.pump();
    // Stagger delays first, then measure mid-flight.
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 200));
    final midHeight2 = renderedHeight(ids[2]);
    expect(midHeight2, greaterThan(116));
    expect(midHeight2, lessThan(256));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(renderedHeight(ids[2]), 256);
    expect(renderedHeight(ids[1]), 116);

    // Stagger: tapping Cash (index 0) moves Cash first; GoPay (index 2,
    // tucked) must still be at its focused height right after Cash starts.
    await tester.ensureVisible(find.text('Cash'));
    await tester.tap(find.text('Cash'));
    await tester.pump();
    // 0ms/45ms timers fire; Cash + neighbor start. GoPay (90ms) hasn't.
    await tester.pump(const Duration(milliseconds: 60));
    // Let the started animations progress; GoPay's timer fires now.
    await tester.pump(const Duration(milliseconds: 50));
    // Cash (distance 0) is mid-flight growing from tucked 116;
    // GoPay (distance 2) only just started shrinking from 256.
    expect(renderedHeight(ids[0]), greaterThan(116));
    expect(renderedHeight(ids[2]), 256);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    await db.close();
  });
}
