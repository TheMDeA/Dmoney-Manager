import 'package:flutter/material.dart';

/// Pinned header wrapper that stays airy at rest and lifts cleanly with a
/// soft diffused shadow and hairline divider once the body beneath it scrolls.
class PinnedHeaderSurface extends StatelessWidget {
  const PinnedHeaderSurface({
    super.key,
    required this.child,
    required this.elevated,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final bool elevated;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(padding: padding, child: child);
  }
}

/// Softly feathers the top edge of a scrollable viewport and casts a smooth
/// diffused downward shadow strictly below the header when scrolled, with no
/// hard hairline seam in either light or dark mode.
class ScrollEdgeFade extends StatelessWidget {
  const ScrollEdgeFade({
    super.key,
    required this.child,
    required this.active,
    this.fadeHeight = 14,
  });

  final Widget child;
  final bool active;
  final double fadeHeight;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Keep ShaderMask permanently in the tree so toggling [active] mid-scroll
    // never unmounts/remounts the child ScrollView or resets its scroll offset.
    return Stack(
      children: [
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            if (!active || bounds.height <= 0) {
              return const LinearGradient(
                colors: [Colors.white, Colors.white],
              ).createShader(bounds);
            }
            final stop = (fadeHeight / bounds.height).clamp(0.0, 0.12);
            return LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [Colors.transparent, Colors.white, Colors.white],
              stops: [0.0, stop, 1.0],
            ).createShader(bounds);
          },
          child: ClipRect(child: child),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 22,
          child: IgnorePointer(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              opacity: active ? 1.0 : 0.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.25, 0.6, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: isDark ? 0.30 : 0.065),
                      Colors.black.withValues(alpha: isDark ? 0.14 : 0.030),
                      Colors.black.withValues(alpha: isDark ? 0.04 : 0.008),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
