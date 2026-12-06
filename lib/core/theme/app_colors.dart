import 'package:flutter/material.dart';

/// Design tokens taken from the 2026 dark-first mockup.
abstract final class AppColors {
  // ---- Dark theme surfaces ----
  static const bgBase = Color(0xFF0C0C0C);
  static const bgSurface = Color(0xFF141414);
  static const bgRaised = Color(0xFF1F1F23);
  static const hairline = Color(0xFF2A2A2E);
  static const textPrimary = Color(0xFFF5F5F4);
  static const textMuted = Color(0xFFA1A1AA);

  // ---- Light theme surfaces ----
  static const lightBg = Color(0xFFFAFAF8);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightRaised = Color(0xFFF1EFEA);
  static const lightInk = Color(0xFF101828);
  static const lightMuted = Color(0xFF667085);
  static const lightHairline = Color(0xFFE7E5E0);
  static const brandBlue = Color(0xFF2563EB);

  // ---- Brand accents ----
  static const lime = Color(0xFFC6FF4A);
  static const violet = Color(0xFFA78BFA);

  // ---- Semantics: always paired with a +/- sign or arrow glyph,
  // never conveyed by color alone (colorblind-safe) ----
  static const income = Color(0xFF22C55E);
  static const expense = Color(0xFFF04444);
  static const warning = Color(0xFFF5C518);
  static const lightIncome = Color(0xFF15803D);
  static const lightExpense = Color(0xFFDC2626);
  static const lightWarning = Color(0xFFB45309);
}

/// Theme-aware colors for widget code. These adapt to light/dark mode —
/// prefer them over the raw [AppColors] constants above, which are
/// dark-mode values and turn invisible on light surfaces.
extension AdaptiveColors on BuildContext {
  bool get _isDark => Theme.of(this).brightness == Brightness.dark;

  /// Primary text and icons on surfaces.
  Color get textPrimary => Theme.of(this).colorScheme.onSurface;

  /// Secondary text and icons.
  Color get textMuted => Theme.of(this).colorScheme.onSurfaceVariant;

  /// Card and sheet backgrounds.
  Color get surface => Theme.of(this).colorScheme.surface;

  /// Raised elements: chips, inputs, icon tiles, tooltips, dropdowns.
  Color get raised => Theme.of(this).colorScheme.surfaceContainerHighest;

  /// Hairline dividers and borders.
  Color get hairline => Theme.of(this).colorScheme.outline;

  /// Base scaffold background.
  Color get base => Theme.of(this).scaffoldBackgroundColor;

  /// Positive money / income / paid semantic color.
  Color get income => _isDark ? AppColors.income : AppColors.lightIncome;

  /// Negative money / expense / overdue semantic color.
  Color get expense => _isDark ? AppColors.expense : AppColors.lightExpense;

  /// Caution / due-soon warning semantic color.
  Color get warning => _isDark ? AppColors.warning : AppColors.lightWarning;
}
