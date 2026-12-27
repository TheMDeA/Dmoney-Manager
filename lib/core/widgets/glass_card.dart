import 'dart:ui';

import 'package:flutter/material.dart';

import 'pressable.dart';

/// Frosted "liquid glass" card used for hero surfaces.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.borderRadius = 24,
    this.onTap,
    this.glowColor,
    this.blur = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final VoidCallback? onTap;

  /// Optional accent glow washed from the top of the card, e.g. the
  /// home balance hero. Null keeps the plain frosted look.
  final Color? glowColor;

  /// Whether to apply a GPU [BackdropFilter] blur. Defaults to `false` so
  /// scrollable screens (Stats, Settings, Budgets, Wallets, Paylater) stay
  /// smooth without per-frame saveLayer blur passes over the smooth
  /// AmbientGlow gradient.
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = isDark
        ? Colors.white.withValues(alpha: blur ? 0.06 : 0.07)
        : Colors.white.withValues(alpha: blur ? 0.65 : 0.82);
    final radius = BorderRadius.circular(borderRadius);
    final inner = Padding(padding: padding, child: child);
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        gradient: glowColor == null
            ? null
            : RadialGradient(
                center: const Alignment(0, -0.7),
                radius: 1.6,
                colors: [glowColor!.withValues(alpha: 0.16), base],
              ),
        color: glowColor == null ? base : null,
        borderRadius: radius,
        border: Border.all(
          color:
              glowColor?.withValues(alpha: 0.28) ??
              (isDark
                  ? Colors.white.withValues(alpha: 0.09)
                  : Colors.black.withValues(alpha: 0.06)),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? inner
            : InkWell(borderRadius: radius, onTap: onTap, child: inner),
      ),
    );
    final card = ClipRRect(
      borderRadius: radius,
      child: blur
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: surface,
            )
          : surface,
    );
    if (onTap != null) {
      return Pressable(pressedScale: 0.98, child: card);
    }
    return card;
  }
}
