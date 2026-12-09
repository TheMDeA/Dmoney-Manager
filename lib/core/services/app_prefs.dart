import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted user preferences (theme, lock, PIN, profile, notifications).
class AppPrefs {
  AppPrefs._();
  static late SharedPreferences _p;

  static Future<void> init() async {
    _p = await SharedPreferences.getInstance();
  }

  // ------------------------------ appearance ------------------------------
  static ThemeMode get themeMode {
    final i = _p.getInt('themeMode') ?? ThemeMode.system.index;
    return ThemeMode.values[i.clamp(0, ThemeMode.values.length - 1)];
  }
  static Future<void> setThemeMode(ThemeMode m) =>
      _p.setInt('themeMode', m.index);

  static String get accentId => _p.getString('accentId') ?? 'lime';
  static Future<void> setAccentId(String v) =>
      _p.setString('accentId', v);

  // --------------------------------- lock ---------------------------------
  static bool get lockEnabled => _p.getBool('lockEnabled') ?? false;
  static Future<void> setLockEnabled(bool v) =>
      _p.setBool('lockEnabled', v);

  /// Supported background auto-lock timeouts in seconds (`0` = immediately).
  static const lockTimeoutOptions = <int>[0, 30, 60, 300, 900, 1800];

  /// Background grace period before re-locking, in seconds.
  /// `0` locks immediately when backgrounded (default).
  static int get lockTimeoutSeconds {
    final stored = _p.getInt('lockTimeoutSeconds') ?? 0;
    return lockTimeoutOptions.contains(stored) ? stored : 0;
  }

  static Future<void> setLockTimeoutSeconds(int seconds) => _p.setInt(
    'lockTimeoutSeconds',
    lockTimeoutOptions.contains(seconds) ? seconds : 0,
  );

  // ------------------------------ balance --------------------------------
  /// Whether the Home balance amounts are hidden. Persisted (not just
  /// screen state) because the shell's PageView disposes tabs more
  /// than one page away, which used to reset the eye toggle every
  /// time the user visited Stats, Budgets or Settings and came back.
  static bool get balanceHidden => _p.getBool('balanceHidden') ?? false;
  static Future<void> setBalanceHidden(bool v) =>
      _p.setBool('balanceHidden', v);

  // ------------------------------- haptics --------------------------------
  static bool get hapticsEnabled => _p.getBool('hapticsEnabled') ?? true;
  static Future<void> setHapticsEnabled(bool v) =>
      _p.setBool('hapticsEnabled', v);

  // ------------------------- smart suggestions ----------------------------
  static bool get smartSuggestions =>
      _p.getBool('smartSuggestions') ?? true;
  static Future<void> setSmartSuggestions(bool v) =>
      _p.setBool('smartSuggestions', v);

  static bool get keywordBackfillDone =>
      _p.getBool('keywordBackfillDone') ?? false;
  static Future<void> setKeywordBackfillDone(bool v) =>
      _p.setBool('keywordBackfillDone', v);

  // --------------------------- auto update check --------------------------
  static bool get autoCheckUpdate => _p.getBool('autoCheckUpdate') ?? true;
  static Future<void> setAutoCheckUpdate(bool v) =>
      _p.setBool('autoCheckUpdate', v);

  /// Last auto-check timestamp (ms since epoch). Throttles to once/day.
  static int get lastUpdateCheck => _p.getInt('lastUpdateCheck') ?? 0;
  static Future<void> setLastUpdateCheck(int v) =>
      _p.setInt('lastUpdateCheck', v);

  /// Version the user dismissed the auto-check nudge for — don't nag again.
  static String get dismissedUpdateVersion =>
      _p.getString('dismissedUpdateVersion') ?? '';
  static Future<void> setDismissedUpdateVersion(String v) =>
      _p.setString('dismissedUpdateVersion', v);

  static const _pbkdf2Iterations = 60000;
  static const _pbkdf2KeyBytes = 32;

  static String _legacyHashPin(String pin) =>
      sha256.convert(utf8.encode('dmoney::$pin')).toString();

  static Uint8List _pbkdf2(
    List<int> password,
    List<int> salt,
    int iterations,
    int keyLength,
  ) {
    final hmac = Hmac(sha256, password);
    final out = Uint8List(keyLength);
    var offset = 0;
    var blockIndex = 1;
    final saltAndIndex = Uint8List(salt.length + 4)..setAll(0, salt);
    while (offset < keyLength) {
      saltAndIndex[salt.length] = (blockIndex >> 24) & 0xff;
      saltAndIndex[salt.length + 1] = (blockIndex >> 16) & 0xff;
      saltAndIndex[salt.length + 2] = (blockIndex >> 8) & 0xff;
      saltAndIndex[salt.length + 3] = blockIndex & 0xff;
      var u = hmac.convert(saltAndIndex).bytes;
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      final copyLen = min(t.length, keyLength - offset);
      for (var j = 0; j < copyLen; j++) {
        out[offset + j] = t[j];
      }
      offset += copyLen;
      blockIndex++;
    }
    return out;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static String _hashPin(String pin) {
    final rng = Random.secure();
    final salt = Uint8List.fromList([
      for (var i = 0; i < 16; i++) rng.nextInt(256),
    ]);
    final key = _pbkdf2(
      utf8.encode(pin),
      salt,
      _pbkdf2Iterations,
      _pbkdf2KeyBytes,
    );
    return 'pbkdf2:$_pbkdf2Iterations:${base64Encode(salt)}:${base64Encode(key)}';
  }

  static bool get hasPin => _p.getString('pinHash') != null;
  static Future<void> setPin(String pin) =>
      _p.setString('pinHash', _hashPin(pin));

  static bool verifyPin(String pin) {
    final stored = _p.getString('pinHash');
    if (stored == null) return false;
    if (stored.startsWith('pbkdf2:')) {
      final parts = stored.split(':');
      if (parts.length != 4) return false;
      final iterations = int.tryParse(parts[1]);
      if (iterations == null || iterations <= 0) return false;
      try {
        final salt = base64Decode(parts[2]);
        final expected = base64Decode(parts[3]);
        if (expected.isEmpty) return false;
        final actual = _pbkdf2(
          utf8.encode(pin),
          salt,
          iterations,
          expected.length,
        );
        return _constantTimeEquals(actual, expected);
      } catch (_) {
        return false;
      }
    }
    final legacyMatches = _constantTimeEquals(
      utf8.encode(stored),
      utf8.encode(_legacyHashPin(pin)),
    );
    if (legacyMatches) {
      unawaited(setPin(pin));
    }
    return legacyMatches;
  }

  static Future<void> clearPin() => _p.remove('pinHash');

  // -------------------------------- profile -------------------------------
  static String get displayName => _p.getString('displayName') ?? 'Miko';
  static Future<void> setDisplayName(String v) =>
      _p.setString('displayName', v);

  // -------------------------------- currency -------------------------------
  static String get currencyCode => _p.getString('currencyCode') ?? 'IDR';
  static Future<void> setCurrencyCode(String v) =>
      _p.setString('currencyCode', v);

  // -------------------------------- language -------------------------------
  /// UI language override: null means "follow the device language".
  static String? get languageCode => _p.getString('languageCode');
  static Future<void> setLanguageCode(String? v) => v == null
      ? _p.remove('languageCode')
      : _p.setString('languageCode', v);

  // ------------------------------- accounts --------------------------------
  /// Global account scope: null means "All accounts".
  static int? get selectedAccountId => _p.getInt('selectedAccountId');
  static Future<void> setSelectedAccountId(int? v) => v == null
      ? _p.remove('selectedAccountId')
      : _p.setInt('selectedAccountId', v);

  /// Last wallet used when creating a transaction on this device.
  static int? get lastWalletId => _p.getInt('lastWalletId');
  static Future<void> setLastWalletId(int? id) => id == null
      ? _p.remove('lastWalletId')
      : _p.setInt('lastWalletId', id);

  /// Persistent recent search queries (capped at 8, case-insensitive deduped).
  static List<String> get recentSearches =>
      _p.getStringList('recentSearches') ?? const [];

  static Future<void> addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final lower = trimmed.toLowerCase();
    final updated = <String>[
      trimmed,
      for (final existing in recentSearches)
        if (existing.toLowerCase() != lower) existing,
    ].take(8).toList();
    await _p.setStringList('recentSearches', updated);
  }

  static Future<void> removeRecentSearch(String query) async {
    final updated = [
      for (final existing in recentSearches)
        if (existing != query) existing,
    ];
    await _p.setStringList('recentSearches', updated);
  }

  static Future<void> clearRecentSearches() => _p.remove('recentSearches');

  // --------------------------------- sync ---------------------------------
  /// Local account ids included in Supabase sync (idea #3, P2 push
  /// side). Null means "all accounts" — the default, so behaviour is
  /// unchanged until the user toggles accounts in the sync settings
  /// (P5). Rows of an unselected account stay queued and push when
  /// the account is toggled back on. Stored as strings:
  /// SharedPreferences has no int lists.
  static List<int>? get syncAccountIds {
    final raw = _p.getStringList('syncAccountIds');
    if (raw == null) return null;
    return [
      for (final s in raw) int.tryParse(s) ?? -1,
    ].where((i) => i >= 0).toList();
  }

  static Future<void> setSyncAccountIds(List<int>? ids) => ids == null
      ? _p.remove('syncAccountIds')
      : _p.setStringList(
          'syncAccountIds',
          [for (final i in ids) '$i'],
        );

  /// Whether [accountId] is selected for sync. Null pref = all on.
  static bool isAccountSynced(int accountId) {
    final ids = syncAccountIds;
    return ids == null || ids.contains(accountId);
  }

  /// This device's stable id for the `devices` heartbeat table
  /// (idea #2, P5). Generated once on the first sync and kept in
  /// prefs — it is not a user secret, just a per-device label key.
  static String? get syncDeviceId => _p.getString('syncDeviceId');
  static Future<void> setSyncDeviceId(String id) =>
      _p.setString('syncDeviceId', id);

  /// The last sync cycle's fatal error, if any (P5 status UI).
  /// Cleared on the next clean cycle. Human-readable only — the
  /// Settings screen shows it, nothing else acts on it.
  static String? get syncLastError => _p.getString('syncLastError');
  static Future<void> setSyncLastError(String? message) => message == null
      ? _p.remove('syncLastError')
      : _p.setString('syncLastError', message);

  /// The named mode of the last sync cycle's fatal error, if any
  /// (P6, §12). Stored as the [SyncFailureMode] name; cleared on
  /// the next clean cycle. The Settings screen shows the named
  /// mode, not the raw error string.
  static String? get syncFailureMode => _p.getString('syncFailureMode');
  static Future<void> setSyncFailureMode(String? mode) => mode == null
      ? _p.remove('syncFailureMode')
      : _p.setString('syncFailureMode', mode);

  /// Total outbox entries when the chunked initial push started
  /// (P6). Present only while a chunked push is in progress; the
  /// status UI shows "X of Y rows" from it, and the triggers keep
  /// scheduling cycles until it clears.
  static int? get syncInitialPushTotal => _p.getInt('syncInitialPushTotal');
  static Future<void> setSyncInitialPushTotal(int? total) => total == null
      ? _p.remove('syncInitialPushTotal')
      : _p.setInt('syncInitialPushTotal', total);

  /// Whether the initial-push seed ran on this device (P6): the
  /// one-time enqueue of every pre-sync row (seed categories,
  /// v18-backfilled rows) into the outbox. Once true it never
  /// runs again — later cycles only push what changed since.
  static bool get syncInitialPushSeeded =>
      _p.getBool('syncInitialPushSeeded') ?? false;
  static Future<void> setSyncInitialPushSeeded(bool v) =>
      _p.setBool('syncInitialPushSeeded', v);

  /// The `server_updated_at` of the `sync_prefs` row as last seen
  /// (P5, §7). The ordering authority for prefs: a server row
  /// newer than this stamp wins over local values; otherwise local
  /// values push. Canonical UTC ISO, like the pull cursor.
  static String? get syncPrefsUpdatedAt => _p.getString('syncPrefsUpdatedAt');
  static Future<void> setSyncPrefsUpdatedAt(String? stamp) => stamp == null
      ? _p.remove('syncPrefsUpdatedAt')
      : _p.setString('syncPrefsUpdatedAt', stamp);

  /// Whether receipt photo uploads may run on mobile data (default
  /// false: Wi-Fi only). Device-local preference.
  static bool get syncPhotosOnMobileData =>
      _p.getBool('syncPhotosOnMobileData') ?? false;
  static Future<void> setSyncPhotosOnMobileData(bool v) =>
      _p.setBool('syncPhotosOnMobileData', v);

  /// The Supabase Auth user id that last synced on this device, so
  /// signing into a different account resets local sync bookkeeping.
  static String? get syncLastOwnerId => _p.getString('syncLastOwnerId');
  static Future<void> setSyncLastOwnerId(String? id) => id == null
      ? _p.remove('syncLastOwnerId')
      : _p.setString('syncLastOwnerId', id);

  // ----------------------------- notifications ----------------------------
  static bool get budgetAlerts => _p.getBool('notifBudgetAlerts') ?? true;
  static Future<void> setBudgetAlerts(bool v) =>
      _p.setBool('notifBudgetAlerts', v);

  static bool get debtReminders => _p.getBool('notifDebtReminders') ?? true;
  static Future<void> setDebtReminders(bool v) =>
      _p.setBool('notifDebtReminders', v);

  static bool get paylaterReminders =>
      _p.getBool('notifPaylaterReminders') ?? true;
  static Future<void> setPaylaterReminders(bool v) =>
      _p.setBool('notifPaylaterReminders', v);

  // ------------------------------ paylater --------------------------------
  /// Self-imposed paylater freeze: while true, the add-transaction sheet
  /// blocks new expenses on paylater wallets until the user unfreezes.
  static bool get paylaterFrozen => _p.getBool('paylaterFrozen') ?? false;
  static Future<void> setPaylaterFrozen(bool v) =>
      _p.setBool('paylaterFrozen', v);

  /// Fingerprints of subscription detections the user dismissed or
  /// already converted into rules, so the scanner doesn't resurface them.
  static List<String> get dismissedDetections =>
      _p.getStringList('dismissedDetections') ?? const [];
  static Future<void> dismissDetection(String fingerprint) {
    final current = dismissedDetections;
    if (current.contains(fingerprint)) return Future.value();
    return _p.setStringList('dismissedDetections', [...current, fingerprint]);
  }

  /// Tracks which (budget, month, level) alerts already fired.
  static bool budgetLevelNotified(int budgetId, String month, int level) =>
      _p.getBool('budgetNotified_${budgetId}_${month}_$level') ?? false;
  static Future<void> markBudgetLevelNotified(
          int budgetId, String month, int level) =>
      _p.setBool('budgetNotified_${budgetId}_${month}_$level', true);

  /// Removes stale `budgetNotified_<id>_<month>_<level>` keys from prior
  /// months so SharedPreferences does not grow unboundedly.
  static Future<void> pruneOldBudgetNotifiedKeys(String currentMonthKey) async {
    const prefix = 'budgetNotified_';
    for (final key in _p.getKeys().toList()) {
      if (!key.startsWith(prefix)) continue;
      final parts = key.split('_');
      if (parts.length == 4 && parts[2] != currentMonthKey) {
        await _p.remove(key);
      }
    }
  }

  /// Whether the feature tour has been shown (or skipped). Fresh installs
  /// see it once right after onboarding; it stays replayable from Settings.
  static bool get hasSeenTour => _p.getBool('hasSeenTour') ?? false;
  static Future<void> setHasSeenTour(bool v) =>
      _p.setBool('hasSeenTour', v);
}
