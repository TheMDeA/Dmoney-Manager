import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import '../utils/formatters.dart';

/// Total-balance display with per-digit rolling odometer transitions
/// and a clean flip into the dot mask when privacy mode toggles.
///
/// Unchanged digits stay steady while changed columns roll vertically
/// in the direction of the change; hiding switches straight to the dot
/// mask without flashing intermediate numbers.
class CountUpBalance extends StatefulWidget {
  const CountUpBalance({
    super.key,
    required this.amount,
    required this.hidden,
    this.style,
  });

  final int amount;
  final bool hidden;
  final TextStyle? style;

  @override
  State<CountUpBalance> createState() => _CountUpBalanceState();
}

class _CountUpBalanceState extends State<CountUpBalance> {
  bool _goingUp = true;

  @override
  void didUpdateWidget(covariant CountUpBalance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.amount != widget.amount) {
      _goingUp = widget.amount >= oldWidget.amount;
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = MediaQuery.disableAnimationsOf(context);
    final formatted = formatMoney(widget.amount);
    final maskedText = '${currentCurrency.symbol} ••••••••';
    final effectiveStyle = (widget.style ?? DefaultTextStyle.of(context).style)
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

    Widget buildVisible() {
      if (disabled) {
        return Text(
          formatted,
          key: const ValueKey('visible-static'),
          style: effectiveStyle,
        );
      }
      final chars = formatted.split('');
      return FittedBox(
        key: const ValueKey('visible-odometer'),
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < chars.length; i++)
              _buildChar(chars[i], chars.length - 1 - i, effectiveStyle),
          ],
        ),
      );
    }

    return Semantics(
      label: widget.hidden ? maskedText : formatted,
      excludeSemantics: true,
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: disabled ? Duration.zero : AppMotion.fast,
          switchInCurve: AppMotion.enter,
          switchOutCurve: AppMotion.exit,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.centerLeft,
            children: [...previousChildren, ?currentChild],
          ),
          transitionBuilder: (child, animation) {
            final isMasked = child.key == const ValueKey('masked');
            final incoming = isMasked == widget.hidden;
            final beginOffset = incoming
                ? Offset(0, widget.hidden ? -0.25 : 0.25)
                : Offset(0, widget.hidden ? 0.25 : -0.25);
            return SlideTransition(
              position: Tween<Offset>(
                begin: beginOffset,
                end: Offset.zero,
              ).animate(animation),
              child: FadeTransition(opacity: animation, child: child),
            );
          },
          child: widget.hidden
              ? Text(
                  maskedText,
                  key: const ValueKey('masked'),
                  style: effectiveStyle,
                )
              : buildVisible(),
        ),
      ),
    );
  }

  Widget _buildChar(String ch, int posFromRight, TextStyle style) {
    final code = ch.codeUnitAt(0);
    final isDigit = code >= 48 && code <= 57;
    if (!isDigit) {
      return Text(ch, key: ValueKey('sym-$posFromRight-$ch'), style: style);
    }
    return _RollingDigit(
      key: ValueKey('digit-$posFromRight'),
      char: ch,
      goingUp: _goingUp,
      style: style,
    );
  }
}

class _RollingDigit extends StatelessWidget {
  const _RollingDigit({
    super.key,
    required this.char,
    required this.goingUp,
    required this.style,
  });

  final String char;
  final bool goingUp;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedSwitcher(
        duration: AppMotion.normal,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.center,
          children: [...previousChildren, ?currentChild],
        ),
        transitionBuilder: (child, animation) {
          final isCurrent = child.key == ValueKey(char);
          final dir = goingUp ? 1.0 : -1.0;
          final begin = isCurrent ? Offset(0, dir) : Offset(0, -dir);
          final curve = isCurrent ? AppMotion.enter : AppMotion.exit;
          final curved = animation.drive(CurveTween(curve: curve));
          return SlideTransition(
            position: curved.drive(
              Tween<Offset>(begin: begin, end: Offset.zero),
            ),
            child: FadeTransition(opacity: curved, child: child),
          );
        },
        child: Text(char, key: ValueKey(char), style: style),
      ),
    );
  }
}
