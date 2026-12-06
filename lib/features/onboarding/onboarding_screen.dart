import 'dart:io';

import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/services/app_prefs.dart';
import '../../core/services/backup_service.dart';
import '../../core/services/drive_backup_service.dart';
import '../../core/services/supabase_auth_service.dart';
import '../../core/services/sync_first_run.dart';
import '../../core/theme/app_accents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/database/app_database.dart';
import '../../state/providers.dart';
import '../tour/feature_tour_screen.dart';
import 'widgets/numeric_keypad.dart';
import 'widgets/onboarding_art.dart';

/// First-launch setup: welcome carousel -> account name -> currency ->
/// initial cash amount. Shown while the accounts table is empty; completing
/// it creates the first account + wallet, which flips the app to the shell.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  int _step = 0; // 0 = welcome, 1 = name, 2 = currency, 3 = amount
  int _welcomePage = 0;
  final _welcomeController = PageController();
  final _nameController = TextEditingController();
  String _currency = 'IDR';
  int _amount = 0;
  bool _finishing = false;

  static List<({OnboardingArtKind kind, String title, String subtitle})>
  _welcomePages(AppLocalizations l10n) => [
    (
      kind: OnboardingArtKind.monitoring,
      title: l10n.onboardWelcomeMonitoringTitle,
      subtitle: l10n.onboardWelcomeMonitoringSubtitle,
    ),
    (
      kind: OnboardingArtKind.budgets,
      title: l10n.onboardWelcomeBudgetsTitle,
      subtitle: l10n.onboardWelcomeBudgetsSubtitle,
    ),
    (
      kind: OnboardingArtKind.savings,
      title: l10n.onboardWelcomeSavingsTitle,
      subtitle: l10n.onboardWelcomeSavingsSubtitle,
    ),
  ];

  @override
  void dispose() {
    _welcomeController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  /// Resolves the bright accent color even when the outer app theme is Light
  /// (where `colorScheme.primary` is darkened for white surfaces while
  /// `secondaryContainer` holds the bright accent).
  Color _darkAccent(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Theme.of(context).brightness == Brightness.dark
        ? scheme.primary
        : scheme.secondaryContainer;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final darkAccent = _darkAccent(context);
    return Theme(
      data: AppTheme.dark(darkAccent),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: AppTheme.overlayStyle(Brightness.dark),
        child: Builder(
          builder: (context) => Scaffold(
            backgroundColor: AppColors.bgBase,
            body: SafeArea(
              child: AnimatedSwitcher(
                duration: AppMotion.normal,
                child: switch (_step) {
                  0 => _welcomeStep(
                    context,
                    key: const ValueKey(0),
                    l10n: l10n,
                  ),
                  1 => _nameStep(context, key: const ValueKey(1), l10n: l10n),
                  2 => _currencyStep(
                    context,
                    key: const ValueKey(2),
                    l10n: l10n,
                  ),
                  _ => _amountStep(
                    context,
                    key: const ValueKey(3),
                    l10n: l10n,
                  ),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------ welcome ------------------------------

  Widget _welcomeStep(
    BuildContext context, {
    required Key key,
    required AppLocalizations l10n,
  }) {
    final welcomePages = _welcomePages(l10n);
    return Container(
      key: key,
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _welcomeController,
              itemCount: welcomePages.length,
              onPageChanged: (i) => setState(() => _welcomePage = i),
              itemBuilder: (context, i) {
                final page = welcomePages[i];
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OnboardingArt(kind: page.kind),
                    const SizedBox(height: 48),
                    Text(
                      page.title,
                      style: GoogleFonts.spaceGrotesk(
                        color: AppColors.textPrimary,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      page.subtitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 16,
                        height: 1.4,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(
              welcomePages.length,
              (i) => Container(
                margin: const EdgeInsets.symmetric(horizontal: 5),
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i == _welcomePage
                      ? context.accent
                      : AppColors.textMuted.withValues(alpha: 0.25),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          _primaryButton(
            context,
            l10n.onboardGetStarted,
            () => setState(() => _step = 1),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _showRestoreSheet(context),
            child: Text(
              l10n.onboardRestoreData,
              style: TextStyle(
                color: context.accent,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showRestoreSheet(BuildContext context) {
    final darkTheme = Theme.of(context);
    ref.read(onboardingRestoringProvider.notifier).set(true);
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Theme(
        data: darkTheme,
        child: _RestoreSheet(
          onRestored: () {
            // Returning user with their own data -> no tour needed.
            AppPrefs.setHasSeenTour(true);
            // Close the sheet; whenComplete below clears
            // onboardingRestoringProvider and app.dart flips to AppShell.
            Navigator.pop(context);
          },
        ),
      ),
    ).whenComplete(() {
      ref.read(onboardingRestoringProvider.notifier).set(false);
    });
  }

  // ------------------------------- name --------------------------------

  Widget _nameStep(
    BuildContext context, {
    required Key key,
    required AppLocalizations l10n,
  }) {
    final canNext = _nameController.text.trim().isNotEmpty;
    return Container(
      key: key,
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              onPressed: () => setState(() => _step = 0),
              icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
            ),
          ),
          const SizedBox(height: 24),
          _stepTitle(l10n.onboardAddAccount, l10n.onboardAddAccountSubtitle),
          const SizedBox(height: 24),
          TextField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 16),
            decoration: InputDecoration(
              hintText: l10n.onboardNameHint,
              hintStyle:
                  TextStyle(color: AppColors.textMuted.withValues(alpha: 0.6)),
              filled: true,
              fillColor: AppColors.bgRaised,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (canNext) setState(() => _step = 2);
            },
          ),
          const Spacer(),
          _primaryButton(
            context,
            l10n.onboardNext,
            canNext ? () => setState(() => _step = 2) : null,
          ),
        ],
      ),
    );
  }

  // ------------------------------ currency ------------------------------

  Widget _currencyStep(
    BuildContext context, {
    required Key key,
    required AppLocalizations l10n,
  }) {
    final selected = currencyByCode(_currency);
    return Container(
      key: key,
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              onPressed: () => setState(() => _step = 1),
              icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
            ),
          ),
          const SizedBox(height: 24),
          _stepTitle(
            l10n.onboardSelectCurrency,
            l10n.onboardSelectCurrencySubtitle,
          ),
          const SizedBox(height: 24),
          InkWell(
            onTap: () => _pickCurrency(context, l10n),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                color: AppColors.bgRaised,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      selected.label,
                      style: const TextStyle(
                          color: AppColors.textPrimary, fontSize: 16),
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down,
                      color: AppColors.textMuted),
                ],
              ),
            ),
          ),
          const Spacer(),
          _primaryButton(
            context,
            l10n.onboardNext,
            () => setState(() => _step = 3),
          ),
        ],
      ),
    );
  }

  void _pickCurrency(BuildContext context, AppLocalizations l10n) {
    final darkTheme = Theme.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Theme(
        data: darkTheme,
        child: SafeArea(
          child: ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 12),
            itemCount: supportedCurrencies.length,
            itemBuilder: (sheetContext, i) {
              final c = supportedCurrencies[i];
              final isSelected = c.code == _currency;
              return ListTile(
                title: Text(
                  c.label,
                  style: TextStyle(
                    color: isSelected
                        ? sheetContext.accent
                        : AppColors.textPrimary,
                    fontWeight:
                        isSelected ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
                trailing: isSelected
                    ? Icon(Icons.check, color: sheetContext.accent)
                    : null,
                onTap: () {
                  setState(() => _currency = c.code);
                  Navigator.pop(sheetContext);
                },
              );
            },
          ),
        ),
      ),
    );
  }

  // ------------------------------- amount -------------------------------

  Widget _amountStep(
    BuildContext context, {
    required Key key,
    required AppLocalizations l10n,
  }) {
    final fabFg = onAccent(context.accent);
    return Container(
      key: key,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _finishing ? null : () => _finish(skip: true),
              child: Text(
                l10n.onboardSkip,
                style: TextStyle(
                  color: context.accent,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
          _stepTitle(
            l10n.onboardInitialAmount,
            l10n.onboardInitialAmountSubtitle,
          ),
          const SizedBox(height: 20),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            decoration: BoxDecoration(
              color: AppColors.bgRaised,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    formatMoneyWith(_currency, _amount),
                    style: GoogleFonts.spaceGrotesk(
                      color: AppColors.textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_amount > 0)
                  InkWell(
                    onTap: () => setState(() => _amount = 0),
                    child: const Icon(Icons.backspace_outlined,
                        color: AppColors.textMuted),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: NumericKeypad(
              onDigit: (d) => setState(() {
                final next = _amount * 10 + int.parse(d);
                if (next <= 999999999999999) _amount = next;
              }),
              onBackspace: () => setState(() => _amount ~/= 10),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FloatingActionButton(
              onPressed: _finishing ? null : () => _finish(skip: false),
              backgroundColor: context.accent,
              foregroundColor: fabFg,
              child: _finishing
                  ? SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: fabFg,
                      ),
                    )
                  : Icon(Icons.check, color: fabFg, size: 28),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _finish({required bool skip}) async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      final db = ref.read(databaseProvider);
      final accountId = await db.addAccount(AccountsCompanion.insert(
        name: 'Personal',
        kind: 'personal',
      ));
      await db.addWallet(WalletsCompanion.insert(
        accountId: accountId,
        name: 'Cash',
        kind: 'cash',
        balance: Value(skip ? 0 : _amount),
        initialAmount: Value(skip ? 0 : _amount),
        colorHex: const Value('#C6FF4A'),
      ));
      await AppPrefs.setCurrencyCode(_currency);
      await AppPrefs.setDisplayName(_nameController.text.trim());
      // Fresh account -> show the feature tour once the shell appears.
      FeatureTourScreen.pendingFromOnboarding = true;
      // The accounts stream flips non-empty -> app.dart shows the shell.
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  // -------------------------------- shared -------------------------------

  Widget _stepTitle(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: GoogleFonts.spaceGrotesk(
            color: AppColors.textPrimary,
            fontSize: 26,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textMuted, fontSize: 15),
        ),
      ],
    );
  }

  Widget _primaryButton(
    BuildContext context,
    String label,
    VoidCallback? onPressed,
  ) {
    final fg = onAccent(context.accent);
    return SizedBox(
      height: 56,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: context.accent,
          disabledBackgroundColor: context.accent.withValues(alpha: 0.35),
          foregroundColor: fg,
          disabledForegroundColor: fg.withValues(alpha: 0.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

/// Bottom sheet: pick a backup zip and restore it.
class _RestoreSheet extends ConsumerStatefulWidget {
  const _RestoreSheet({required this.onRestored});
  final VoidCallback onRestored;

  @override
  ConsumerState<_RestoreSheet> createState() => _RestoreSheetState();
}

class _RestoreSheetState extends ConsumerState<_RestoreSheet> {
  bool _busy = false;
  String? _status;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopScope(
      canPop: !_busy,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.hairline,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 20),
          const Icon(Icons.cloud_upload_outlined,
              color: AppColors.violet, size: 40),
          const SizedBox(height: 12),
          Text(
            l10n.onboardRestoreTitle,
            style: GoogleFonts.spaceGrotesk(
              color: AppColors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l10n.onboardRestoreBody,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textMuted, height: 1.5),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.expense, height: 1.4),
            ),
          ],
          const SizedBox(height: 20),
          if (_busy)
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                if (_status != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _status!,
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                ],
              ],
            )
          else ...[
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _restoreFromOnlineSync,
                icon: const Icon(Icons.cloud_download_outlined, size: 20),
                style: FilledButton.styleFrom(
                  backgroundColor: context.accent,
                  foregroundColor: onAccent(context.accent),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
                label: Text(l10n.onboardRestoreOnlineSync),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _restoreFromGoogleDrive,
                icon: const Icon(Icons.add_to_drive_outlined, size: 20),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.hairline),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
                label: Text(l10n.onboardRestoreGoogleDrive),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: _pickAndRestore,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.hairline),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
                child: Text(l10n.onboardChooseBackupFile),
              ),
            ),
          ],
        ],
      ),
    ),
    );
  }

  Future<void> _restoreFromGoogleDrive() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _busy = true;
      _error = null;
      _status = l10n.onboardRestoreOnlineSyncSigningIn;
    });
    File? downloaded;
    try {
      final drive = DriveBackupService();
      await drive.signIn();
      if (!mounted) return;
      setState(() => _status = l10n.onboardRestoreOnlineSyncChecking);
      final backups = await drive.listBackups();
      if (!mounted) return;
      if (backups.isEmpty) {
        setState(() => _error = l10n.onboardRestoreGoogleDriveEmpty);
        return;
      }
      DriveBackup? chosen;
      if (backups.length == 1) {
        chosen = backups.first;
      } else {
        setState(() {
          _busy = false;
          _status = null;
        });
        final darkTheme = Theme.of(context);
        chosen = await showDialog<DriveBackup>(
          context: context,
          builder: (ctx) => Theme(
            data: darkTheme,
            child: SimpleDialog(
              title: Text(l10n.onboardRestoreGoogleDrivePick),
              children: [
                for (final b in backups)
                  SimpleDialogOption(
                    onPressed: () => Navigator.of(ctx).pop(b),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          formatDateTime(b.createdAt.toLocal()),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          b.name,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
        if (chosen == null || !mounted) return;
        setState(() {
          _busy = true;
          _error = null;
        });
      }
      setState(() => _status = l10n.onboardRestoreOnlineSyncDownloading);
      final file = await drive.downloadBackup(chosen);
      downloaded = file;
      if (!mounted) return;
      setState(() => _status = l10n.onboardRestoreGoogleDriveRestoring);
      final db = ref.read(databaseProvider);
      await BackupService.restoreBackup(db, file);
      if (!mounted) return;
      widget.onRestored();
    } on DriveException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on BackupException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('Onboarding Google Drive restore failed: $e');
      if (mounted) {
        setState(() => _error = '${l10n.onboardRestoreFailed}: $e');
      }
    } finally {
      if (downloaded != null) {
        try {
          await downloaded.delete();
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  Future<void> _restoreFromOnlineSync() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _busy = true;
      _error = null;
      _status = l10n.onboardRestoreOnlineSyncSigningIn;
    });
    final orchestrator = ref.read(syncOrchestratorProvider);
    var signedInOk = false;
    try {
      await orchestrator.runExclusive(() async {
        await SupabaseAuthService.signInWithGoogle();
        signedInOk = true;
        if (!mounted) return;
        setState(() => _status = l10n.onboardRestoreOnlineSyncChecking);
        final db = ref.read(databaseProvider);
        final firstRun = SyncFirstRunService(
          db: db,
          orchestrator: orchestrator,
        );
        final preview = await firstRun.fetchPreview();
        if (!mounted) return;
        if (preview.total == 0) {
          setState(() => _error = l10n.onboardRestoreOnlineSyncEmpty);
          return;
        }
        setState(
          () => _status =
              '${l10n.onboardRestoreOnlineSyncDownloading} (0 / ${preview.total})',
        );
        final result = await firstRun.runMigration(
          onProgress: (pulled) {
            if (!mounted) return;
            final clamped = pulled > preview.total ? preview.total : pulled;
            setState(
              () => _status =
                  '${l10n.onboardRestoreOnlineSyncDownloading} ($clamped / ${preview.total})',
            );
          },
        );
        if (result.prefs.languageChanged) {
          await ref
              .read(appLocaleProvider.notifier)
              .setLanguage(AppPrefs.languageCode);
        }
        if (!mounted) return;
        widget.onRestored();
      });
    } catch (e) {
      debugPrint('Onboarding online sync restore failed: $e');
      if (mounted) {
        final prefix = signedInOk
            ? l10n.onboardRestoreFailed
            : l10n.syncSettingsSignInFailed;
        setState(() => _error = '$prefix: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  Future<void> _pickAndRestore() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (picked == null || picked.path == null) return;
    setState(() {
      _busy = true;
      _status = null;
      _error = null;
    });
    try {
      final db = ref.read(databaseProvider);
      await BackupService.restoreBackup(db, File(picked.path!));
      if (!mounted) return;
      widget.onRestored();
    } on BackupException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = AppLocalizations.of(context)!.onboardRestoreFailed,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
