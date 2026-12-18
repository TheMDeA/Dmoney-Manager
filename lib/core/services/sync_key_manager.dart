import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'drive_backup_service.dart';
import 'sync_crypto.dart';

/// Thrown when the sync encryption key cannot be fetched, created, or
/// verified from local secure storage or Google Drive `appDataFolder`.
class SyncKeyException implements Exception {
  SyncKeyException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => 'SyncKeyException: $message';
}

/// Metadata for a key file stored in Google Drive `appDataFolder`.
class CloudKeyRecord {
  const CloudKeyRecord({required this.id, required this.createdAt});

  final String id;
  final DateTime createdAt;
}

/// Local secure storage backing for cached DEKs (Android Keystore / iOS Keychain).
abstract interface class SyncKeyLocalStore {
  Future<SyncEncryptionKey?> read(String ownerId);
  Future<void> write(String ownerId, SyncEncryptionKey key);
  Future<void> delete(String ownerId);
}

/// Cloud key store backing (Google Drive hidden `appDataFolder`).
abstract interface class SyncKeyCloudStore {
  Future<List<CloudKeyRecord>> listKeyFiles({
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  });

  Future<SyncEncryptionKey> downloadKeyFile(
    String fileId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  });

  Future<String> uploadKeyFile(
    SyncEncryptionKey key, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  });

  Future<void> deleteKeyFile(
    String fileId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  });
}

/// Default local store backed by `flutter_secure_storage`.
class FlutterSecureStorageKeyStore implements SyncKeyLocalStore {
  const FlutterSecureStorageKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static String _storageKey(String ownerId) => 'dmoney_sync_dek_v1_$ownerId';

  @override
  Future<SyncEncryptionKey?> read(String ownerId) async {
    final raw = await _storage.read(key: _storageKey(ownerId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;
      return SyncEncryptionKey.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String ownerId, SyncEncryptionKey key) {
    return _storage.write(
      key: _storageKey(ownerId),
      value: jsonEncode(key.toJson()),
    );
  }

  @override
  Future<void> delete(String ownerId) {
    return _storage.delete(key: _storageKey(ownerId));
  }
}

/// Default cloud store backed by Google Drive's hidden `appDataFolder`.
///
/// Stores the DEK in a single file named `dmoney-sync-key.json`, which is
/// invisible in the user's Drive UI and ignored by [DriveBackupService]
/// (whose queries filter strictly to `dmoney-backup-*` and
/// `dmoney-autobackup.zip`).
class GoogleDriveSyncKeyStore implements SyncKeyCloudStore {
  GoogleDriveSyncKeyStore({http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  static const keyFileName = 'dmoney-sync-key.json';
  static const _scopes = ['https://www.googleapis.com/auth/drive.appdata'];
  static const _apiBase = 'https://www.googleapis.com/drive/v3';
  static const _uploadBase = 'https://www.googleapis.com/upload/drive/v3';
  static const _httpTimeout = Duration(seconds: 30);

  final http.Client _http;

  Future<Map<String, String>> _headers({
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    await GoogleSignIn.instance.initialize(
      serverClientId: DriveBackupService.serverClientId,
    );
    final authClient =
        account?.authorizationClient ??
        GoogleSignIn.instance.authorizationClient;
    final headers = await authClient.authorizationHeaders(
      _scopes,
      promptIfNecessary: promptIfNecessary,
    );
    if (headers == null) {
      throw SyncKeyException(
        'Google Drive access is required to retrieve your sync encryption key. '
        'Please sign in again from Sync settings.',
      );
    }
    return headers;
  }

  @override
  Future<List<CloudKeyRecord>> listKeyFiles({
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    final headers = await _headers(
      account: account,
      promptIfNecessary: promptIfNecessary,
    );
    final query = Uri.encodeQueryComponent(
      "name = '$keyFileName' and trashed = false",
    );
    final response = await _http
        .get(
          Uri.parse(
            '$_apiBase/files?spaces=appDataFolder&q=$query'
            '&fields=files(id,createdTime)'
            '&orderBy=createdTime asc',
          ),
          headers: headers,
        )
        .timeout(_httpTimeout);
    if (response.statusCode != 200) {
      throw SyncKeyException(
        'Failed to query Google Drive for sync key (HTTP ${response.statusCode})',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final files = body['files'] as List<dynamic>? ?? const [];
    final records = <CloudKeyRecord>[];
    for (final item in files) {
      final map = item as Map<String, dynamic>;
      final id = map['id'] as String?;
      if (id == null || id.isEmpty) continue;
      final createdAt =
          DateTime.tryParse(map['createdTime'] as String? ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      records.add(CloudKeyRecord(id: id, createdAt: createdAt));
    }
    records.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return records;
  }

  @override
  Future<SyncEncryptionKey> downloadKeyFile(
    String fileId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    final headers = await _headers(
      account: account,
      promptIfNecessary: promptIfNecessary,
    );
    final response = await _http
        .get(
          Uri.parse('$_apiBase/files/$fileId?alt=media'),
          headers: headers,
        )
        .timeout(_httpTimeout);
    if (response.statusCode != 200) {
      throw SyncKeyException(
        'Failed to download sync key from Google Drive (HTTP ${response.statusCode})',
      );
    }
    try {
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      return SyncEncryptionKey.fromJson(json);
    } catch (e) {
      throw SyncKeyException('Invalid sync key file in Google Drive', e);
    }
  }

  @override
  Future<String> uploadKeyFile(
    SyncEncryptionKey key, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    final headers = await _headers(
      account: account,
      promptIfNecessary: promptIfNecessary,
    );
    const boundary = 'dmoney_sync_key_boundary_v1';
    final metadata = jsonEncode({
      'name': keyFileName,
      'parents': ['appDataFolder'],
    });
    final payload = jsonEncode(key.toJson());
    final body =
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadata\r\n'
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$payload\r\n'
        '--$boundary--';

    final response = await _http
        .post(
          Uri.parse('$_uploadBase/files?uploadType=multipart&fields=id'),
          headers: {
            ...headers,
            'Content-Type': 'multipart/related; boundary=$boundary',
          },
          body: utf8.encode(body),
        )
        .timeout(_httpTimeout);
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw SyncKeyException(
        'Failed to store sync key in Google Drive (HTTP ${response.statusCode})',
      );
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final id = decoded['id'] as String?;
    if (id == null || id.isEmpty) {
      throw SyncKeyException('Google Drive did not return a file id for sync key');
    }
    return id;
  }

  @override
  Future<void> deleteKeyFile(
    String fileId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    final headers = await _headers(
      account: account,
      promptIfNecessary: promptIfNecessary,
    );
    await _http
        .delete(Uri.parse('$_apiBase/files/$fileId'), headers: headers)
        .timeout(_httpTimeout);
  }
}

/// Manages the split-trust sync encryption key for each Supabase owner:
///
/// 1. In-memory cache (fast path during a sync cycle)
/// 2. OS secure storage (`flutter_secure_storage`) — survives restarts offline
/// 3. Google Drive hidden `appDataFolder` (`dmoney-sync-key.json`) — shares
///    the key automatically across the user's devices without a passphrase.
///
/// If two fresh devices create a key file simultaneously, both re-list Drive
/// ordered by `createdTime asc`, adopt the oldest file, and delete any newer
/// duplicate.
class SyncKeyManager {
  SyncKeyManager({
    SyncKeyLocalStore? localStore,
    SyncKeyCloudStore? cloudStore,
    SyncCryptoService? crypto,
  }) : _local = localStore ?? const FlutterSecureStorageKeyStore(),
       _cloud = cloudStore ?? GoogleDriveSyncKeyStore(),
       _crypto = crypto ?? SyncCryptoService();

  static final SyncKeyManager instance = SyncKeyManager();

  final SyncKeyLocalStore _local;
  final SyncKeyCloudStore _cloud;
  final SyncCryptoService _crypto;

  final Map<String, SyncEncryptionKey> _memory = {};
  final Map<String, Future<SyncEncryptionKey>> _inFlight = {};

  /// Returns the owner's DEK, loading from memory → secure storage → Google
  /// Drive `appDataFolder`, creating and uploading a new key if none exists.
  ///
  /// Pass [forceRefreshFromCloud] = true when a remote row carries an
  /// unrecognized `key_id` so the device re-checks Drive once.
  Future<SyncEncryptionKey> getOrCreateKey(
    String ownerId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
    bool forceRefreshFromCloud = false,
  }) {
    if (!forceRefreshFromCloud) {
      final cached = _memory[ownerId];
      if (cached != null) return Future.value(cached);
    }
    final existing = _inFlight[ownerId];
    if (existing != null) return existing;

    final future = _resolveKey(
      ownerId,
      account: account,
      promptIfNecessary: promptIfNecessary,
      forceRefreshFromCloud: forceRefreshFromCloud,
    );
    _inFlight[ownerId] = future;
    future.whenComplete(() {
      if (identical(_inFlight[ownerId], future)) {
        _inFlight.remove(ownerId);
      }
    });
    return future;
  }

  Future<SyncEncryptionKey> _resolveKey(
    String ownerId, {
    GoogleSignInAccount? account,
    required bool promptIfNecessary,
    required bool forceRefreshFromCloud,
  }) async {
    if (!forceRefreshFromCloud) {
      final localKey = await _local.read(ownerId);
      if (localKey != null) {
        _memory[ownerId] = localKey;
        return localKey;
      }
    }

    final existingFiles = await _cloud.listKeyFiles(
      account: account,
      promptIfNecessary: promptIfNecessary,
    );
    if (existingFiles.isNotEmpty) {
      final key = await _cloud.downloadKeyFile(
        existingFiles.first.id,
        account: account,
        promptIfNecessary: promptIfNecessary,
      );
      await _cacheKey(ownerId, key);
      return key;
    }

    // No key in Drive yet — generate and upload, then re-list to resolve any
    // simultaneous first-device race cleanly (oldest file wins).
    final generated = _crypto.generateKey();
    final uploadedId = await _cloud.uploadKeyFile(
      generated,
      account: account,
      promptIfNecessary: promptIfNecessary,
    );

    try {
      final afterUpload = await _cloud.listKeyFiles(
        account: account,
        promptIfNecessary: promptIfNecessary,
      );
      if (afterUpload.length > 1 && afterUpload.first.id != uploadedId) {
        final winner = await _cloud.downloadKeyFile(
          afterUpload.first.id,
          account: account,
          promptIfNecessary: promptIfNecessary,
        );
        // Best-effort cleanup of our losing duplicate.
        try {
          await _cloud.deleteKeyFile(
            uploadedId,
            account: account,
            promptIfNecessary: promptIfNecessary,
          );
        } catch (_) {}
        await _cacheKey(ownerId, winner);
        return winner;
      }
    } catch (_) {
      // If the verification re-list fails transiently, our uploaded key is
      // already in Drive and safe to use.
    }

    await _cacheKey(ownerId, generated);
    return generated;
  }

  Future<void> _cacheKey(String ownerId, SyncEncryptionKey key) async {
    _memory[ownerId] = key;
    try {
      await _local.write(ownerId, key);
    } catch (_) {
      // Best-effort local cache; in-memory key remains valid for this session.
    }
  }

  /// Clears cached keys from memory and local secure storage (e.g., on sign-out).
  Future<void> clearLocalCache(String? ownerId) async {
    if (ownerId == null) {
      final keys = _memory.keys.toList();
      _memory.clear();
      for (final id in keys) {
        try {
          await _local.delete(id);
        } catch (_) {}
      }
      return;
    }
    _memory.remove(ownerId);
    try {
      await _local.delete(ownerId);
    } catch (_) {}
  }
}
