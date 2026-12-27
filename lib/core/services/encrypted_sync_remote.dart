import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'supabase_auth_service.dart';
import 'sync_crypto.dart';
import 'sync_key_manager.dart';
import 'sync_remote.dart';

/// Transparent client-side encryption decorator over [SyncRemote].
///
/// - On [upsert]: strips server-routing columns (`sync_id`, `owner_id`,
///   `deleted_at`), encrypts all remaining fields as an AES-256-GCM JSON
///   envelope bound to `(owner_id, table, sync_id)` via AAD, and forwards
///   `{sync_id, owner_id, deleted_at, key_id, ciphertext}` to [inner].
/// - On [pull], [pullKeyset], and [fetchRow]: decrypts each row's
///   `ciphertext` back into the plaintext `Map<String, dynamic>` that
///   `SyncRowApplier` expects. If a row's `key_id` does not match the
///   locally cached key, refreshes once from Google Drive `appDataFolder`.
/// - On [uploadPhoto] / [downloadPhoto]: encrypts/decrypts receipt photo
///   bytes with AES-256-GCM bound to the Storage `objectKey` via AAD.
///
/// Key retrieval and decryption failures are surfaced as [SyncFatalException]
/// so the sync cycle aborts cleanly instead of dead-lettering individual rows.
class EncryptedSyncRemote
    implements
        SyncRemote,
        KeysetSyncRemote,
        UnifiedKeysetSyncRemote,
        SafeTombstoneSyncRemote {
  EncryptedSyncRemote({
    required this.inner,
    SyncKeyManager? keyManager,
    SyncCryptoService? crypto,
    String? Function()? ownerIdProvider,
  }) : _keyManager = keyManager ?? SyncKeyManager.instance,
       _crypto = crypto ?? SyncCryptoService(),
       _ownerIdProvider =
           ownerIdProvider ?? (() => SupabaseAuthService.currentUserId);

  final SyncRemote inner;
  final SyncKeyManager _keyManager;
  final SyncCryptoService _crypto;
  final String? Function() _ownerIdProvider;

  /// Bounded concurrency for AES-256-GCM row encryption/decryption so native
  /// crypto work runs in parallel without flooding the event loop.
  static const _cryptoBatchSize = 24;

  static const _envelopeMetaKeys = {
    'table_name',
    'sync_id',
    'owner_id',
    'server_updated_at',
    'deleted_at',
    'key_id',
    'ciphertext',
  };

  @override
  bool get supportsUnifiedPull =>
      inner is UnifiedKeysetSyncRemote &&
      (inner as UnifiedKeysetSyncRemote).supportsUnifiedPull;

  @override
  bool get supportsSafeTombstone =>
      inner is SafeTombstoneSyncRemote &&
      (inner as SafeTombstoneSyncRemote).supportsSafeTombstone;

  Future<SyncEncryptionKey> _requireKey(
    String ownerId, {
    bool forceRefreshFromCloud = false,
  }) async {
    try {
      return await _keyManager.getOrCreateKey(
        ownerId,
        forceRefreshFromCloud: forceRefreshFromCloud,
      );
    } on SyncKeyException catch (e) {
      throw SyncFatalException(e.message, e);
    } on SyncCryptoException catch (e) {
      throw SyncFatalException(e.message, e);
    } catch (e) {
      throw SyncFatalException('Could not load sync encryption key: $e', e);
    }
  }

  String _resolveOwnerIdForPhoto(String objectKey) {
    final fromAuth = _ownerIdProvider();
    if (fromAuth != null && fromAuth.isNotEmpty) return fromAuth;
    final slash = objectKey.indexOf('/');
    if (slash > 0) return objectKey.substring(0, slash);
    throw SyncFatalException(
      'Cannot resolve sync owner id for encrypted photo: $objectKey',
    );
  }

  Future<Map<String, dynamic>> _encryptRow(
    String table,
    Map<String, dynamic> row,
    SyncEncryptionKey key,
    String defaultOwnerId,
  ) async {
    final syncId = row['sync_id'] as String?;
    final rowOwnerId = row['owner_id'] as String? ?? defaultOwnerId;
    if (syncId == null || syncId.isEmpty) {
      throw SyncFatalException('Cannot encrypt row missing sync_id in $table');
    }
    final payload = <String, dynamic>{
      for (final entry in row.entries)
        if (!_envelopeMetaKeys.contains(entry.key)) entry.key: entry.value,
    };
    final String ciphertext;
    try {
      ciphertext = await _crypto.encryptRowPayload(
        payload,
        key: key,
        ownerId: rowOwnerId,
        table: table,
        syncId: syncId,
      );
    } on SyncCryptoException catch (e) {
      throw SyncFatalException(e.message, e);
    }
    return {
      'sync_id': syncId,
      'owner_id': rowOwnerId,
      'deleted_at': row['deleted_at'],
      'key_id': key.keyId,
      'ciphertext': ciphertext,
    };
  }

  @override
  Future<void> upsert(String table, List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    final ownerId = rows.first['owner_id'] as String? ?? _ownerIdProvider();
    if (ownerId == null || ownerId.isEmpty) {
      throw SyncFatalException('Cannot encrypt sync rows without an owner_id');
    }
    final key = await _requireKey(ownerId);
    final encryptedRows = <Map<String, dynamic>>[];
    for (var i = 0; i < rows.length; i += _cryptoBatchSize) {
      final end = (i + _cryptoBatchSize).clamp(0, rows.length);
      final batch = await Future.wait([
        for (var j = i; j < end; j++)
          _encryptRow(table, rows[j], key, ownerId),
      ]);
      encryptedRows.addAll(batch);
    }
    await inner.upsert(table, encryptedRows);
  }

  @override
  Future<void> tombstone(
    String table,
    List<String> syncIds,
    DateTime deletedAt,
    String ownerId,
  ) {
    return inner.tombstone(table, syncIds, deletedAt, ownerId);
  }

  @override
  Future<List<Map<String, dynamic>>> pull(
    String table,
    String? updatedAfter,
    int offset,
    int limit,
  ) async {
    final rows = await inner.pull(table, updatedAfter, offset, limit);
    return _decryptRows(table, rows);
  }

  @override
  Future<List<Map<String, dynamic>>> pullKeyset(
    String table, {
    String? afterUpdatedAt,
    String? afterSyncId,
    required int limit,
  }) async {
    final List<Map<String, dynamic>> rows;
    if (inner is KeysetSyncRemote) {
      rows = await (inner as KeysetSyncRemote).pullKeyset(
        table,
        afterUpdatedAt: afterUpdatedAt,
        afterSyncId: afterSyncId,
        limit: limit,
      );
    } else {
      rows = await inner.pull(table, afterUpdatedAt, 0, limit);
    }
    return _decryptRows(table, rows);
  }

  @override
  Future<List<Map<String, dynamic>>> pullAllKeyset({
    String? afterUpdatedAt,
    String? afterTableName,
    String? afterSyncId,
    required int limit,
  }) async {
    if (!supportsUnifiedPull) {
      throw UnsupportedError(
        'Inner SyncRemote does not support unified pullAllKeyset',
      );
    }
    final rows = await (inner as UnifiedKeysetSyncRemote).pullAllKeyset(
      afterUpdatedAt: afterUpdatedAt,
      afterTableName: afterTableName,
      afterSyncId: afterSyncId,
      limit: limit,
    );
    return _decryptUnifiedRows(rows);
  }

  @override
  Future<Map<String, dynamic>?> fetchRow(String table, String syncId) async {
    final row = await inner.fetchRow(table, syncId);
    if (row == null) return null;
    return _decryptRow(table, row);
  }

  Future<List<Map<String, dynamic>>> _decryptRows(
    String table,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final prefetchedKey = await _prefetchKeyForBatch(rows);
    final decrypted = <Map<String, dynamic>>[];
    for (var i = 0; i < rows.length; i += _cryptoBatchSize) {
      final end = (i + _cryptoBatchSize).clamp(0, rows.length);
      final batch = await Future.wait([
        for (var j = i; j < end; j++)
          _decryptRow(table, rows[j], cachedKey: prefetchedKey),
      ]);
      decrypted.addAll(batch);
    }
    return decrypted;
  }

  Future<List<Map<String, dynamic>>> _decryptUnifiedRows(
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final prefetchedKey = await _prefetchKeyForBatch(rows);
    final decrypted = <Map<String, dynamic>>[];
    for (var i = 0; i < rows.length; i += _cryptoBatchSize) {
      final end = (i + _cryptoBatchSize).clamp(0, rows.length);
      final batch = await Future.wait([
        for (var j = i; j < end; j++)
          _decryptUnifiedRow(rows[j], cachedKey: prefetchedKey),
      ]);
      decrypted.addAll(batch);
    }
    return decrypted;
  }

  Future<SyncEncryptionKey?> _prefetchKeyForBatch(
    List<Map<String, dynamic>> rows,
  ) async {
    for (final row in rows) {
      final ciphertext = row['ciphertext'] as String?;
      if (ciphertext == null || ciphertext.isEmpty) continue;
      final ownerId = row['owner_id'] as String? ?? _ownerIdProvider();
      if (ownerId != null && ownerId.isNotEmpty) {
        return _requireKey(ownerId);
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> _decryptUnifiedRow(
    Map<String, dynamic> row, {
    SyncEncryptionKey? cachedKey,
  }) async {
    final table = row['table_name'] as String?;
    if (table == null || table.isEmpty) {
      throw SyncFatalException(
        'Unified sync_records row is missing table_name',
      );
    }
    final plain = await _decryptRow(table, row, cachedKey: cachedKey);
    return {...plain, 'table_name': table};
  }

  Future<Map<String, dynamic>> _decryptRow(
    String table,
    Map<String, dynamic> row, {
    SyncEncryptionKey? cachedKey,
  }) async {
    final ciphertext = row['ciphertext'] as String?;
    final syncId = row['sync_id'] as String?;
    final ownerId = row['owner_id'] as String? ?? _ownerIdProvider();
    if (ciphertext == null || ciphertext.isEmpty) {
      // Tombstone or non-envelope row: pass through unchanged.
      return row;
    }
    if (syncId == null || ownerId == null || ownerId.isEmpty) {
      throw SyncFatalException(
        'Encrypted row in $table is missing sync_id or owner_id',
      );
    }

    var key = cachedKey ?? await _requireKey(ownerId);
    final rowKeyId = row['key_id'] as String?;
    if (rowKeyId != null && rowKeyId.isNotEmpty && rowKeyId != key.keyId) {
      // Cached key does not match the row's key_id — refresh from Drive once.
      key = await _requireKey(ownerId, forceRefreshFromCloud: true);
      if (rowKeyId != key.keyId) {
        throw SyncFatalException(
          'Sync encryption key mismatch: cloud data was encrypted with key '
          '$rowKeyId, but Google Drive holds key ${key.keyId}.',
        );
      }
    }

    final Map<String, dynamic> payload;
    try {
      payload = await _crypto.decryptRowPayload(
        ciphertext,
        key: key,
        ownerId: ownerId,
        table: table,
        syncId: syncId,
      );
    } on SyncCryptoException catch (e) {
      throw SyncFatalException(
        'Could not decrypt $table/$syncId: ${e.message}',
        e,
      );
    }

    return {
      ...payload,
      'sync_id': syncId,
      'owner_id': ownerId,
      if (row.containsKey('server_updated_at'))
        'server_updated_at': row['server_updated_at'],
      'deleted_at': row['deleted_at'],
    };
  }

  @override
  Future<void> uploadPhoto(String key, File file) async {
    final ownerId = _resolveOwnerIdForPhoto(key);
    final encKey = await _requireKey(ownerId);
    final plainBytes = await file.readAsBytes();
    final Uint8List encryptedBytes;
    try {
      encryptedBytes = await _crypto.encryptPhotoBytes(
        plainBytes,
        key: encKey,
        objectKey: key,
      );
    } on SyncCryptoException catch (e) {
      throw SyncFatalException(e.message, e);
    }

    if (inner is BinaryPhotoSyncRemote) {
      await (inner as BinaryPhotoSyncRemote).uploadPhotoBytes(
        key,
        encryptedBytes,
      );
      return;
    }

    final tmpDir = await getTemporaryDirectory();
    final safeName = key.replaceAll('/', '_');
    final tmpFile = File(
      '${tmpDir.path}/dmoney_enc_${DateTime.now().microsecondsSinceEpoch}_$safeName',
    );
    try {
      await tmpFile.writeAsBytes(encryptedBytes, flush: true);
      await inner.uploadPhoto(key, tmpFile);
    } finally {
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
    }
  }

  @override
  Future<Uint8List> downloadPhoto(String key) async {
    final ownerId = _resolveOwnerIdForPhoto(key);
    final encKey = await _requireKey(ownerId);
    final encryptedBytes = await inner.downloadPhoto(key);
    try {
      return await _crypto.decryptPhotoBytes(
        encryptedBytes,
        key: encKey,
        objectKey: key,
      );
    } on SyncCryptoException catch (e) {
      // Retry once after refreshing the key from Drive in case of rotation.
      final refreshed = await _requireKey(ownerId, forceRefreshFromCloud: true);
      if (refreshed.keyId != encKey.keyId) {
        try {
          return await _crypto.decryptPhotoBytes(
            encryptedBytes,
            key: refreshed,
            objectKey: key,
          );
        } on SyncCryptoException catch (e2) {
          throw SyncFatalException(
            'Could not decrypt receipt photo $key: ${e2.message}',
            e2,
          );
        }
      }
      throw SyncFatalException(
        'Could not decrypt receipt photo $key: ${e.message}',
        e,
      );
    }
  }

  @override
  Future<void> deletePhotoObject(String key) => inner.deletePhotoObject(key);

  @override
  Future<int> countRows(String table) => inner.countRows(table);

  @override
  Future<void> upsertDevice(Map<String, dynamic> row) =>
      inner.upsertDevice(row);

  @override
  Future<List<Map<String, dynamic>>> listDevices() => inner.listDevices();

  @override
  Future<Map<String, dynamic>?> fetchPrefs() => inner.fetchPrefs();

  @override
  Future<void> upsertPrefs(Map<String, dynamic> row) => inner.upsertPrefs(row);

  @override
  Future<ServerWipeResult> wipeServerData(List<String> photoKeys) =>
      inner.wipeServerData(photoKeys);
}
