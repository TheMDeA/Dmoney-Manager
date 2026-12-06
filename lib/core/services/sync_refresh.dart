import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../utils/haptics.dart';
import 'sync_failure_mode.dart';
import 'sync_orchestrator.dart';

/// Pull-to-refresh handler shared by Home and Transactions. When signed
/// into Online Sync, runs a full sync cycle and surfaces errors or sync
/// counts; otherwise gives a crisp local pull-to-refresh feedback delay.
Future<void> runPullToRefreshSync(BuildContext context, WidgetRef ref) async {
  Haptics.light();
  late final SyncOrchestrator orchestrator;
  try {
    orchestrator = ref.read(syncOrchestratorProvider);
  } catch (_) {
    await Future.delayed(const Duration(milliseconds: 350));
    return;
  }
  final result = await orchestrator.syncNow();
  if (result.notSignedIn) {
    await Future.delayed(const Duration(milliseconds: 350));
    return;
  }
  if (!context.mounted) return;
  final l10n = AppLocalizations.of(context)!;
  if (result.error != null || result.hasFailures) {
    final mode = result.error != null
        ? classifySyncError(result.error)
        : SyncFailureMode.partial;
    final message = switch (mode) {
      SyncFailureMode.authExpired => l10n.syncFailureAuthExpired,
      SyncFailureMode.offline => l10n.syncFailureOffline,
      SyncFailureMode.serverPaused => l10n.syncFailureServerPaused,
      SyncFailureMode.partial => l10n.syncFailurePartial,
      SyncFailureMode.unknown => l10n.syncFailureUnknown,
    };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    return;
  }
  if (result.pushed > 0 || result.pulled > 0) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.syncSettingsSynced(result.pulled, result.pushed)),
      ),
    );
  }
}
