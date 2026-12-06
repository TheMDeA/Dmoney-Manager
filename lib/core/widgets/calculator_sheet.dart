import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'dart:math' show pi, sin;

import '../theme/app_accents.dart';
import '../theme/app_colors.dart';
import '../utils/expression.dart';
import '../utils/formatters.dart';
import '../utils/haptics.dart';
import 'pressable.dart';

/// Shows the calculator and completes with the chosen integer amount,
/// or `null` when dismissed.
Future<int?> showCalculatorSheet(BuildContext context,
    {int initialValue = 0}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => CalculatorSheet(initialValue: initialValue),
  );
}

/// Mini calculator keypad: builds an arithmetic expression with a live
/// result preview. First "=" on a compound expression evaluates in place
/// so you can keep calculating; tapping "=" on a finished value (or
/// tapping the preview result) pops with the non-negative rounded integer.
class CalculatorSheet extends StatefulWidget {
  const CalculatorSheet({super.key, this.initialValue = 0});

  final int initialValue;

  @override
  State<CalculatorSheet> createState() => _CalculatorSheetState();
}

class _CalculatorSheetState extends State<CalculatorSheet>
    with SingleTickerProviderStateMixin {
  var _expr = '';

  /// Shake for invalid "=" presses. Deliberate AppMotion exception: an
  /// oscillation needs its own timing, like the passcode shake.
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialValue > 0) {
      _expr = widget.initialValue.toString();
    }
  }

  double? get _result =>
      _expr.isEmpty ? null : evaluateExpression(_expr);

  bool _isOp(String c) => c == '+' || c == '-' || c == '*' || c == '/';

  bool _isDigitChar(String c) =>
      c.length == 1 && c.compareTo('0') >= 0 && c.compareTo('9') <= 0;

  void _input(String key) {
    setState(() {
      switch (key) {
        case 'C':
          _expr = '';
        case 'back':
          if (_expr.isNotEmpty) {
            _expr = _expr.substring(0, _expr.length - 1);
          }
        case '(':
          if (_expr.isEmpty ||
              _isOp(_expr[_expr.length - 1]) ||
              _expr[_expr.length - 1] == '(') {
            _expr += '(';
          }
        case ')':
          final open = '('.allMatches(_expr).length;
          final close = ')'.allMatches(_expr).length;
          if (open > close &&
              _expr.isNotEmpty &&
              !_isOp(_expr[_expr.length - 1]) &&
              _expr[_expr.length - 1] != '(') {
            _expr += ')';
          }
        case '%':
          if (_expr.isNotEmpty) {
            final last = _expr[_expr.length - 1];
            if (_isDigitChar(last) || last == ')') {
              _expr += '%';
            }
          }
        case '.':
          // One dot per number segment.
          final seg = _expr.split(RegExp(r'[+\-*/()%]')).last;
          if (!seg.contains('.') &&
              (_expr.isEmpty || _expr[_expr.length - 1] != '%')) {
            _expr += _expr.isEmpty || _isOp(_expr[_expr.length - 1]) ||
                    _expr[_expr.length - 1] == '('
                ? '0.'
                : '.';
          }
        case '+':
        case '-':
        case '*':
        case '/':
          if (_expr.isEmpty) {
            if (key == '-') _expr = '-'; // allow leading unary minus
          } else if (_isOp(_expr[_expr.length - 1])) {
            // Replace a trailing operator, but allow '(-' style sequences.
            if (key == '-' && _expr[_expr.length - 1] != '-') {
              _expr += '-';
            } else {
              _expr =
                  '${_expr.substring(0, _expr.length - 1)}$key';
            }
          } else if (_expr[_expr.length - 1] != '(') {
            _expr += key;
          } else if (key == '-') {
            _expr += '-';
          }
        case '000':
          if (_expr.isNotEmpty && _expr[_expr.length - 1] == '%') break;
          _expr += '000';
        default: // digits
          if (_expr.isNotEmpty && _expr[_expr.length - 1] == '%') break;
          _expr += key;
      }
    });
  }

  void _apply() {
    final r = _result;
    if (r == null || r < 0) {
      // Nothing valid (or negative total, which amounts can't hold) —
      // wiggle the display instead of popping a corrupted positive number.
      _shake.forward(from: 0);
      Haptics.medium();
      return;
    }
    final rounded = r.round();
    if (RegExp(r'[+\-*/%(]').hasMatch(_expr)) {
      Haptics.select();
      setState(() => _expr = rounded.toString());
      return;
    }
    Haptics.medium();
    Navigator.of(context).pop(rounded);
  }

  String _pretty(String expr) {
    final withOps = expr
        .replaceAll('*', '×')
        .replaceAll('/', '÷')
        .replaceAll('-', '−');
    // Group digit runs with the locale's thousand separator so big
    // amounts stay readable. Display only — [_expr] keeps raw digits.
    final sep = _groupSep;
    return withOps.replaceAllMapped(
      RegExp(r'\d[\d.]*'),
      (m) {
        final seg = m.group(0)!;
        final dot = seg.indexOf('.');
        final intPart = dot < 0 ? seg : seg.substring(0, dot);
        final fracPart = dot < 0 ? '' : seg.substring(dot);
        if (intPart.isEmpty) return seg;
        final buf = StringBuffer();
        for (var i = 0; i < intPart.length; i++) {
          if (i > 0 && (intPart.length - i) % 3 == 0) buf.write(sep);
          buf.write(intPart[i]);
        }
        return '${buf.toString()}$fracPart';
      },
    );
  }

  /// Locale's thousand separator (e.g. '.' for IDR), for the expression
  /// display grouping.
  String get _groupSep {
    try {
      return NumberFormat('#,##0', currentCurrency.locale).symbols.GROUP_SEP;
    } catch (_) {
      return '.';
    }
  }

  String _formatPreview(int rounded) => rounded < 0
      ? '-${formatAmountInput(-rounded)}'
      : formatAmountInput(rounded);

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final rounded = result?.round();
    final isNegative = rounded != null && rounded < 0;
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
            const SizedBox(height: 12),
            // Expression + live result. Wiggles on invalid "=".
            AnimatedBuilder(
              animation: _shake,
              builder: (context, child) {
                final t = _shake.value;
                final dx = 10 * sin(t * 4 * pi) * (1 - t);
                return Transform.translate(
                  offset: Offset(dx, 0),
                  child: child,
                );
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: context.raised,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      child: Text(
                        _pretty(_expr.isEmpty ? '0' : _expr),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 20,
                          color: context.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: rounded != null && rounded >= 0
                          ? () {
                              Haptics.medium();
                              Navigator.of(context).pop(rounded);
                            }
                          : null,
                      borderRadius: BorderRadius.circular(8),
                      child: Text(
                        rounded == null ? '' : '= ${_formatPreview(rounded)}',
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: rounded == null
                              ? context.textMuted
                              : isNegative
                                  ? context.expense
                                  : context.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _row(['C', '(', ')', '%', '÷'], isOpKey: (k) => k != 'C'),
            _row(['7', '8', '9', '×']),
            _row(['4', '5', '6', '−']),
            _row(['1', '2', '3', '+']),
            _row(['000', '0', '.', 'back', '=']),
          ],
        ),
      ),
    );
  }

  Widget _row(List<String> keys, {bool Function(String)? isOpKey}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          for (var i = 0; i < keys.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: _key(keys[i], isOpKey: isOpKey)),
          ],
        ],
      ),
    );
  }

  Widget _key(String key, {bool Function(String)? isOpKey}) {
    final onAccentColor = onAccent(context.accent);
    final opKey = (isOpKey?.call(key) ?? false) ||
        key == '×' ||
        key == '÷' ||
        key == '−' ||
        key == '+' ||
        key == '%' ||
        key == '=';
    final danger = key == 'C';
    Widget label;
    if (key == 'back') {
      label = const Icon(Icons.backspace_outlined, size: 22);
    } else {
      label = Text(
        key,
        style: TextStyle(
          fontSize: key == '000' ? 18 : 22,
          fontWeight: FontWeight.w600,
        ),
      );
    }
    return Pressable(
      pressedScale: 0.93,
      child: Material(
        color: key == '='
            ? context.accent
            : danger
                ? context.expense.withValues(alpha: 0.14)
                : context.raised,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            Haptics.select();
            if (key == '=') {
              _apply();
            } else {
              _input(switch (key) {
                '×' => '*',
                '÷' => '/',
                '−' => '-',
                _ => key,
              });
            }
          },
          // Long-press backspace clears the whole expression; long-press
          // 0 appends "00" — handy for large round amounts.
          onLongPress: key == 'back'
              ? () {
                  Haptics.medium();
                  setState(() => _expr = '');
                }
              : key == '0'
                  ? () {
                      Haptics.select();
                      setState(() => _expr += '00');
                    }
                  : null,
          child: Container(
            height: 56,
            alignment: Alignment.center,
            child: key == '='
                ? Theme(
                    data: Theme.of(context).copyWith(
                      iconTheme: IconThemeData(
                          color: onAccentColor, size: 22),
                    ),
                    child: DefaultTextStyle(
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: onAccentColor,
                      ),
                      child: label,
                    ),
                  )
                : IconTheme(
                    data: IconThemeData(
                      color: danger
                          ? context.expense
                          : opKey
                              ? context.accent
                              : context.textPrimary,
                    ),
                    child: DefaultTextStyle(
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                        color: danger
                            ? context.expense
                            : opKey
                                ? context.accent
                                : context.textPrimary,
                      ),
                      child: label,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
