import 'dart:async';

import 'package:flutter/material.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/app_prefs.dart';
import '../../core/services/paylater_reminder_sync.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/paylater.dart';
import '../../core/widgets/form_sheet.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';

/// Bottom sheet for creating or editing a wallet-to-wallet transfer.
class TransferSheet extends ConsumerStatefulWidget {
  const TransferSheet({
    super.key,
    this.initialFromWalletId,
    this.existing,
    this.initialDate,
    this.topSlot,
  });

  /// Preselects the source wallet (e.g. the wallet card the user tapped
  /// Transfer on).
  final int? initialFromWalletId;

  /// Existing transfer to edit; null opens in create mode.
  final TransactionWithDetails? existing;

  /// Preselected date when opened from the combined add sheet or calendar.
  final DateTime? initialDate;

  /// Optional widget rendered at the top of the sheet body (used when
  /// embedded inside [AddTransactionSheet] to keep the mode switcher visible).
  final Widget? topSlot;

  @override
  ConsumerState<TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends ConsumerState<TransferSheet> {
  final _amountCtrl = TextEditingController();
  final _feeCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  // A Scaffold inside the sheet route registers with the root
  // ScaffoldMessenger, so snackbars render on the front layer, above
  // the sheet. (A bare nested ScaffoldMessenger has no Scaffold to
  // present through and silently swallows them.)

  void _snack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  int? _fromId;
  int? _toId;
  late DateTime _date;
  late TimeOfDay _time;
  bool _feeEnabled = false;
  int _swaps = 0; // drives the swap button's rotation animation
  bool _saving = false;
  bool _success = false;
  Completer<void>? _successGate;
  Offset? _successFrom;
  Offset? _successTo;
  final _stackKey = GlobalKey();
  final _fromKey = GlobalKey();
  final _toKey = GlobalKey();

  bool get _editing => widget.existing != null;

  DateTime get _dateTime => DateTime(
        _date.year,
        _date.month,
        _date.day,
        _time.hour,
        _time.minute,
      );

  bool get _isToday {
    final now = DateTime.now();
    return _date.year == now.year &&
        _date.month == now.month &&
        _date.day == now.day;
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing?.transaction;
    if (e != null) {
      _fromId = e.walletId;
      _toId = e.toWalletId;
      _amountCtrl.text = formatAmountInput(e.amount);
      _noteCtrl.text = e.note;
      _date = e.date;
      _time = TimeOfDay.fromDateTime(e.date);
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadExistingFee(e.id));
    } else {
      final initial = widget.initialDate ?? DateTime.now();
      _date = DateTime(initial.year, initial.month, initial.day);
      _time = TimeOfDay.now();
    }
  }

  Future<void> _loadExistingFee(int transferId) async {
    final db = ref.read(databaseProvider);
    final feeRows = await db.transferFeeRows(transferId);
    if (!mounted || feeRows.isEmpty) return;
    final totalFee = feeRows.fold<int>(0, (s, r) => s + r.amount);
    if (totalFee > 0) {
      setState(() {
        _feeEnabled = true;
        _feeCtrl.text = formatAmountInput(totalFee);
      });
    }
  }

  /// Center of the widget behind [key], in the sheet Stack's coordinates.
  /// Null when the layout isn't available (the overlay falls back).
  Offset? _centerOf(GlobalKey key) {
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null || box == null) return null;
    return stackBox.globalToLocal(
      box.localToGlobal(box.size.center(Offset.zero)),
    );
  }

  void _swapWallets() {
    if (_fromId == null || _toId == null) return;
    Haptics.select();
    setState(() {
      final t = _fromId;
      _fromId = _toId;
      _toId = t;
      _swaps++;
    });
  }

  void _completeSuccess() {
    final gate = _successGate;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  @override
  void dispose() {
    _completeSuccess();
    _amountCtrl.dispose();
    _feeCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final db = ref.watch(databaseProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    return Stack(
      key: _stackKey,
      children: [
        FormSheet(
          title: _editing ? l10n.txEditRecord : l10n.txTransfer,
          subtitle: _editing ? null : l10n.txMoveMoney,
          actionLabel: _editing ? l10n.commonSaveChanges : l10n.txTransfer,
          onAction: _save,
          busy: _saving,
          children: [
            if (widget.topSlot != null) widget.topSlot!,
            FormSectionLabel(l10n.txAmountLabel),
            FormAmountEntry(
              controller: _amountCtrl,
              autofocus: !_editing && widget.topSlot == null,
            ),
            const SizedBox(height: 16),
            FormSectionLabel(l10n.txWallets),
            StreamBuilder<List<Wallet>>(
              stream: db.watchWallets(),
              builder: (context, snap) {
                final wallets = snap.data ?? const <Wallet>[];
                _fromId ??=
                    wallets.any((w) => w.id == widget.initialFromWalletId)
                    ? widget.initialFromWalletId
                    : (wallets.isNotEmpty ? wallets.first.id : null);
                _toId ??= wallets.length > 1 ? wallets[1].id : null;
                if (_toId == _fromId && wallets.length > 1) {
                  _toId = wallets.firstWhere((w) => w.id != _fromId).id;
                }
                final fromValid = wallets.any((w) => w.id == _fromId);
                final toOptions =
                    wallets.where((w) => w.id != _fromId).toList();
                final toValid = toOptions.any((w) => w.id == _toId);
                Wallet? toWallet;
                for (final w in toOptions) {
                  if (w.id == _toId) toWallet = w;
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // The fields cross-fade with a directional slide when
                    // the wallets swap (From's new value drops in from
                    // above, To's rises from below), instead of the text
                    // just blinking to the new value.
                    AnimatedSwitcher(
                      key: _fromKey,
                      duration: AppMotion.normal,
                      switchInCurve: AppMotion.enter,
                      switchOutCurve: AppMotion.exit,
                      transitionBuilder: (child, animation) => SlideTransition(
                        position: animation.drive(
                          Tween(
                            begin: const Offset(0, -0.35),
                            end: Offset.zero,
                          ).chain(CurveTween(curve: AppMotion.enter)),
                        ),
                        child: FadeTransition(opacity: animation, child: child),
                      ),
                      child: DropdownButtonFormField<int>(
                        key: ValueKey('from-$_fromId'),
                        initialValue: fromValid ? _fromId : null,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: l10n.txFrom),
                        items: [
                          for (final w in wallets)
                            DropdownMenuItem(
                              value: w.id,
                              child: Text(
                                '${w.name} (${hidden ? maskMoneyText(formatMoney(w.balance)) : formatMoney(w.balance)})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() {
                          _fromId = v;
                          if (_toId == _fromId && wallets.length > 1) {
                            _toId = wallets
                                .firstWhere((w) => w.id != _fromId)
                                .id;
                          }
                        }),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Center(
                      child: Material(
                        shape: const CircleBorder(),
                        color: context.raised,
                        // A full 360° spin per press: the half-turn was
                        // invisible because Icons.swap_vert is vertically
                        // symmetric.
                        child: AnimatedRotation(
                          turns: _swaps.toDouble(),
                          duration: AppMotion.normal,
                          curve: AppMotion.enter,
                          child: IconButton(
                            tooltip: l10n.txSwapWallets,
                            icon: const Icon(Icons.swap_vert),
                            color: context.accent,
                            onPressed: (_fromId == null || _toId == null)
                                ? null
                                : _swapWallets,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    AnimatedSwitcher(
                      key: _toKey,
                      duration: AppMotion.normal,
                      switchInCurve: AppMotion.enter,
                      switchOutCurve: AppMotion.exit,
                      transitionBuilder: (child, animation) => SlideTransition(
                        position: animation.drive(
                          Tween(
                            begin: const Offset(0, 0.35),
                            end: Offset.zero,
                          ).chain(CurveTween(curve: AppMotion.enter)),
                        ),
                        child: FadeTransition(opacity: animation, child: child),
                      ),
                      child: DropdownButtonFormField<int>(
                        key: ValueKey('to-$_toId'),
                        initialValue: toValid ? _toId : null,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: l10n.txTo),
                        items: [
                          for (final w in toOptions)
                            DropdownMenuItem(
                              value: w.id,
                              child: Text(
                                '${w.name} (${hidden ? maskMoneyText(formatMoney(w.balance)) : formatMoney(w.balance)})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => _toId = v),
                      ),
                    ),
                    if (toWallet != null &&
                        toWallet.kind == 'paylater' &&
                        toWallet.balance < 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ActionChip(
                            avatar: Icon(
                              Icons.bolt_outlined,
                              size: 16,
                              color: context.accent,
                            ),
                            label: Text(
                              l10n.txPayFullOwed(
                                hidden
                                    ? maskMoneyText(
                                        formatMoney(-toWallet.balance),
                                      )
                                    : formatMoney(-toWallet.balance),
                              ),
                            ),
                            onPressed: () {
                              Haptics.select();
                              setState(() {
                                _amountCtrl.text = formatAmountInput(
                                  -toWallet!.balance,
                                );
                              });
                            },
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _noteCtrl,
              decoration: InputDecoration(
                labelText: l10n.txDescriptionOptional,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: FormSectionLabel(l10n.txDateTime)),
                if (!_isToday)
                  TextButton(
                    onPressed: () {
                      Haptics.select();
                      setState(() => _date = DateTime.now());
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(l10n.commonToday),
                  ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: FormDatePill(
                    date: _date,
                    placeholder: l10n.txPickDate,
                    onTap: () async {
                      Haptics.select();
                      final now = DateTime.now();
                      final minDate = DateTime(2020);
                      final firstDate = _date.isBefore(minDate)
                          ? _date
                          : minDate;
                      final lastDate = _date.isAfter(now) ? _date : now;
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: firstDate,
                        lastDate: lastDate,
                      );
                      if (picked != null) setState(() => _date = picked);
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FormDatePill(
                    date: _date,
                    placeholder: '',
                    icon: Icons.schedule_outlined,
                    text:
                        '${_time.hour.toString().padLeft(2, '0')}.${_time.minute.toString().padLeft(2, '0')}',
                    onTap: () async {
                      Haptics.select();
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: _time,
                      );
                      if (picked != null) setState(() => _time = picked);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: FormSectionLabel(l10n.txFee)),
                Switch(
                  value: _feeEnabled,
                  onChanged: (v) {
                    Haptics.select();
                    setState(() => _feeEnabled = v);
                  },
                ),
              ],
            ),
            if (_feeEnabled) ...[
              FormAmountEntry(controller: _feeCtrl),
              const SizedBox(height: 6),
              Text(
                l10n.txFeeCharged,
                style: TextStyle(color: context.textMuted, fontSize: 12),
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
        if (_success)
          _TransferSuccessOverlay(
            from: _successFrom,
            to: _successTo,
            onTap: _completeSuccess,
          ),
      ],
    );
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final amount = parseAmountInput(_amountCtrl.text);
    if (amount <= 0 || _fromId == null || _toId == null || _fromId == _toId) {
      _snack(l10n.txEnterAmountWallets);
      return;
    }
    final fee = _feeEnabled ? parseAmountInput(_feeCtrl.text) : 0;
    if (_feeEnabled && fee <= 0) {
      _snack(l10n.txEnterFee);
      return;
    }
    // Overpay warning for transfers into a paylater wallet: the fee is
    // a separate expense on the source wallet, so only [amount] lands
    // on the destination. Warn + confirm, never hard-block — the user
    // keeps agency. (The dashboard's Mark-as-paid path is exempt: it
    // already transfers exactly the outstanding amount.)
    final db = ref.read(databaseProvider);
    final toWallet = await db.getWalletById(_toId!);
    if (toWallet != null && toWallet.kind == 'paylater') {
      final prev = widget.existing?.transaction;
      final effectiveBalance = (prev != null && prev.toWalletId == _toId)
          ? toWallet.balance - prev.amount
          : toWallet.balance;
      final overpay = paylaterTransferOverpay(effectiveBalance, amount);
      if (overpay > 0) {
        if (!mounted) return;
        final proceed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.txOverpayTitle),
            content: Text(l10n.txOverpayBody(formatMoney(overpay))),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.commonCancel),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l10n.txPayAnyway),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (proceed != true) return;
      }
    }
    Haptics.medium();
    setState(() => _saving = true);
    try {
      if (_editing) {
        await db.updateTransfer(
          id: widget.existing!.transaction.id,
          fromWalletId: _fromId!,
          toWalletId: _toId!,
          amount: amount,
          note: _noteCtrl.text.trim(),
          date: _dateTime,
          fee: fee,
        );
      } else {
        await db.addTransfer(
          fromWalletId: _fromId!,
          toWalletId: _toId!,
          amount: amount,
          note: _noteCtrl.text.trim(),
          date: _dateTime,
          fee: fee,
        );
        await AppPrefs.setLastWalletId(_fromId);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    // A transfer into or out of a paylater wallet changes what it
    // owes — keep its due reminder in sync (no-op for other kinds).
    await syncPaylaterReminder(db, _fromId!);
    await syncPaylaterReminder(db, _toId!);
    if (_editing) {
      final prev = widget.existing!.transaction;
      if (prev.walletId != _fromId) {
        await syncPaylaterReminder(db, prev.walletId);
      }
      if (prev.toWalletId != null && prev.toWalletId != _toId) {
        await syncPaylaterReminder(db, prev.toWalletId!);
      }
    }
    if (!mounted) return;
    final gate = Completer<void>();
    _successGate = gate;
    setState(() {
      _successFrom = _centerOf(_fromKey);
      _successTo = _centerOf(_toKey);
      _success = true;
    });
    final timer = Timer(const Duration(milliseconds: 700), _completeSuccess);
    await gate.future;
    timer.cancel();
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _editing
              ? l10n.txRecordUpdated
              : fee > 0
                  ? l10n.txTransferredFee(formatMoney(amount), formatMoney(fee))
                  : l10n.txTransferred(formatMoney(amount)),
        ),
      ),
    );
  }
}

/// Success state: a coin flies from the From wallet to the To wallet along
/// an arc, then a lime checkmark pops with a springy scale-in.
class _TransferSuccessOverlay extends StatefulWidget {
  const _TransferSuccessOverlay({
    required this.from,
    required this.to,
    this.onTap,
  });

  /// Flight endpoints in the sheet Stack's coordinates. Null falls back
  /// to sensible defaults inside the overlay.
  final Offset? from;
  final Offset? to;
  final VoidCallback? onTap;

  @override
  State<_TransferSuccessOverlay> createState() =>
      _TransferSuccessOverlayState();
}

class _TransferSuccessOverlayState extends State<_TransferSuccessOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..forward();
  late final Animation<double> _flight = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.0, 0.48, curve: Curves.easeInOut),
  );
  late final Animation<double> _coinFade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.42, 0.56, curve: Curves.easeOut),
  );
  late final Animation<double> _checkPop = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.45, 1.0, curve: Curves.elasticOut),
  );

  @override
  void initState() {
    super.initState();
    Haptics.light();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          color: Theme.of(
            context,
          ).scaffoldBackgroundColor.withValues(alpha: 0.85),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              final from =
                  widget.from ?? Offset(size.width / 2, size.height * 0.25);
              final to = widget.to ?? Offset(size.width / 2, size.height * 0.5);
              return AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final t = _flight.value;
                  // Quadratic bezier arcing above the straight line.
                  final cx = (from.dx + to.dx) / 2;
                  final cy = (from.dy + to.dy) / 2 - 110;
                  final x =
                      (1 - t) * (1 - t) * from.dx +
                      2 * (1 - t) * t * cx +
                      t * t * to.dx;
                  final y =
                      (1 - t) * (1 - t) * from.dy +
                      2 * (1 - t) * t * cy +
                      t * t * to.dy;
                  return Stack(
                    children: [
                      Positioned(
                        left: x - 20,
                        top: y - 20,
                        child: Opacity(
                          opacity: 1 - _coinFade.value,
                          child: Transform.rotate(
                            angle: t * 6.2832, // one full spin along the flight
                            child: _flightCoin(context),
                          ),
                        ),
                      ),
                      if (_checkPop.value > 0)
                        Center(
                          child: Transform.scale(
                            scale: 0.4 + 0.6 * _checkPop.value,
                            child: _checkBadge(context),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  /// The flying coin: accent disc with the selected currency's symbol,
  /// matching the pull-to-refresh coin.
  Widget _flightCoin(BuildContext context) {
    final accent = context.accent;
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent,
        border: Border.all(color: accent.withValues(alpha: 0.4), width: 3),
        boxShadow: [
          BoxShadow(color: accent.withValues(alpha: 0.35), blurRadius: 12),
        ],
      ),
      child: Text(
        currencyByCode(AppPrefs.currencyCode).symbol.trim(),
        style: TextStyle(
          color: onAccent(accent),
          fontWeight: FontWeight.w800,
          fontSize: 13,
        ),
      ),
    );
  }

  Widget _checkBadge(BuildContext context) {
    return Container(
      width: 88,
      height: 88,
      decoration: BoxDecoration(color: context.accent, shape: BoxShape.circle),
      child: Icon(Icons.check, color: onAccent(context.accent), size: 44),
    );
  }
}
