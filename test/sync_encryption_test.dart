import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'package:dmoney_manager/core/services/encrypted_sync_remote.dart';
import 'package:dmoney_manager/core/services/sync_crypto.dart';
import 'package:dmoney_manager/core/services/sync_key_manager.dart';
import 'package:dmoney_manager/core/services/sync_remote.dart';

class _InMemoryLocalKeyStore implements SyncKeyLocalStore {
  final Map<String, SyncEncryptionKey> data = {};

  @override
  Future<SyncEncryptionKey?> read(String ownerId) async => data[ownerId];

  @override
  Future<void> write(String ownerId, SyncEncryptionKey key) async {
    data[ownerId] = key;
  }

  @override
  Future<void> delete(String ownerId) async {
    data.remove(ownerId);
  }
}

class _InMemoryCloudKeyStore implements SyncKeyCloudStore {
  int listCalls = 0;
  int uploadCalls = 0;
  int deleteCalls = 0;
  int _seq = 0;
  final Map<String, ({CloudKeyRecord meta, SyncEncryptionKey key})> files = {};

  /// Optional hook invoked right before upload completes to simulate another
  /// device winning the first-device race with an older timestamp.
  void Function()? onBeforeUpload;

  @override
  Future<List<CloudKeyRecord>> listKeyFiles({
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    listCalls++;
    final list = [for (final f in files.values) f.meta];
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return list;
  }

  @override
  Future<SyncEncryptionKey> downloadKeyFile(
    String fileId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    final entry = files[fileId];
    if (entry == null) throw SyncKeyException('Missing file $fileId');
    return entry.key;
  }

  @override
  Future<String> uploadKeyFile(
    SyncEncryptionKey key, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    uploadCalls++;
    onBeforeUpload?.call();
    final id = 'drive-file-${++_seq}';
    final createdAt = DateTime.now().toUtc().add(Duration(seconds: _seq));
    files[id] = (
      meta: CloudKeyRecord(id: id, createdAt: createdAt),
      key: key,
    );
    return id;
  }

  @override
  Future<void> deleteKeyFile(
    String fileId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    deleteCalls++;
    files.remove(fileId);
  }
}

/// Fake server that stores raw envelopes exactly as Supabase `sync_records`
/// and Storage `receipts` receive them — never decrypts anything.
class _FakeCiphertextServer implements SyncRemote, KeysetSyncRemote {
  final Map<String, Map<String, Map<String, dynamic>>> tables = {};
  final Map<String, Uint8List> photos = {};
  int _tick = 0;

  String _nextStamp() =>
      DateTime.utc(2026, 12, 18, 0, 0, ++_tick).toIso8601String();

  @override
  Future<void> upsert(String table, List<Map<String, dynamic>> rows) async {
    final bucket = tables.putIfAbsent(table, () => {});
    for (final row in rows) {
      final copy = Map<String, dynamic>.from(row);
      copy['server_updated_at'] = _nextStamp();
      bucket[row['sync_id'] as String] = copy;
    }
  }

  @override
  Future<void> tombstone(
    String table,
    List<String> syncIds,
    DateTime deletedAt,
    String ownerId,
  ) async {
    final bucket = tables[table];
    if (bucket == null) return;
    for (final id in syncIds) {
      final row = bucket[id];
      if (row != null) {
        row['deleted_at'] = deletedAt.toUtc().toIso8601String();
        row['server_updated_at'] = _nextStamp();
      }
    }
  }

  @override
  Future<List<Map<String, dynamic>>> pull(
    String table,
    String? updatedAfter,
    int offset,
    int limit,
  ) async {
    final all = (tables[table]?.values.toList() ?? [])
      ..sort(
        (a, b) => (a['server_updated_at'] as String).compareTo(
          b['server_updated_at'] as String,
        ),
      );
    final filtered = updatedAfter == null
        ? all
        : all
            .where(
              (r) =>
                  (r['server_updated_at'] as String).compareTo(updatedAfter) >
                  0,
            )
            .toList();
    return filtered
        .skip(offset)
        .take(limit)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> pullKeyset(
    String table, {
    String? afterUpdatedAt,
    String? afterSyncId,
    required int limit,
  }) => pull(table, afterUpdatedAt, 0, limit);

  @override
  Future<void> uploadPhoto(String key, File file) async {
    photos[key] = await file.readAsBytes();
  }

  @override
  Future<Uint8List> downloadPhoto(String key) async {
    final bytes = photos[key];
    if (bytes == null) throw StateError('Photo not found: $key');
    return Uint8List.fromList(bytes);
  }

  @override
  Future<void> deletePhotoObject(String key) async {
    photos.remove(key);
  }

  @override
  Future<Map<String, dynamic>?> fetchRow(String table, String syncId) async {
    final row = tables[table]?[syncId];
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  @override
  Future<int> countRows(String table) async =>
      (tables[table]?.values ?? const [])
          .where((r) => r['deleted_at'] == null)
          .length;

  @override
  Future<void> upsertDevice(Map<String, dynamic> row) async {}

  @override
  Future<List<Map<String, dynamic>>> listDevices() async => [];

  @override
  Future<Map<String, dynamic>?> fetchPrefs() async => null;

  @override
  Future<void> upsertPrefs(Map<String, dynamic> row) async {}

  @override
  Future<ServerWipeResult> wipeServerData(List<String> photoKeys) async =>
      const ServerWipeResult(
        deletedRows: {},
        photosRemoved: 0,
        photosAttempted: 0,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpRoot;

  setUp(() async {
    tmpRoot = await Directory.systemTemp.createTemp('sync_encryption_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tmpRoot.path,
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (await tmpRoot.exists()) await tmpRoot.delete(recursive: true);
  });

  group('SyncCryptoService', () {
    final crypto = SyncCryptoService();

    test('round-trips row payload with fresh nonces per encryption', () async {
      final key = crypto.generateKey();
      final payload = {
        'wallet_id': 'w-1',
        'category_id': 'c-1',
        'amount': 250000,
        'note': 'Nasi goreng & es teh',
        'memo': null,
        'is_paid': true,
        'rate': 1.75,
      };

      final ct1 = await crypto.encryptRowPayload(
        payload,
        key: key,
        ownerId: 'owner-1',
        table: 'transactions',
        syncId: 'tx-1',
      );
      final ct2 = await crypto.encryptRowPayload(
        payload,
        key: key,
        ownerId: 'owner-1',
        table: 'transactions',
        syncId: 'tx-1',
      );

      expect(ct1, isNot(ct2));
      expect(ct1, isNot(contains('Nasi goreng')));
      expect(ct1, isNot(contains('250000')));

      final decrypted = await crypto.decryptRowPayload(
        ct1,
        key: key,
        ownerId: 'owner-1',
        table: 'transactions',
        syncId: 'tx-1',
      );
      expect(decrypted, equals(payload));
    });

    test('rejects tampered ciphertext, wrong key, and swapped AAD', () async {
      final keyA = crypto.generateKey();
      final keyB = crypto.generateKey();
      final ct = await crypto.encryptRowPayload(
        {'amount': 50000, 'note': 'Secret'},
        key: keyA,
        ownerId: 'owner-1',
        table: 'transactions',
        syncId: 'tx-1',
      );

      // Wrong key
      await expectLater(
        () => crypto.decryptRowPayload(
          ct,
          key: keyB,
          ownerId: 'owner-1',
          table: 'transactions',
          syncId: 'tx-1',
        ),
        throwsA(isA<SyncCryptoException>()),
      );

      // Swapped syncId (AAD mismatch)
      await expectLater(
        () => crypto.decryptRowPayload(
          ct,
          key: keyA,
          ownerId: 'owner-1',
          table: 'transactions',
          syncId: 'tx-OTHER',
        ),
        throwsA(isA<SyncCryptoException>()),
      );

      // Swapped table (AAD mismatch)
      await expectLater(
        () => crypto.decryptRowPayload(
          ct,
          key: keyA,
          ownerId: 'owner-1',
          table: 'budgets',
          syncId: 'tx-1',
        ),
        throwsA(isA<SyncCryptoException>()),
      );

      // Bit-flipped ciphertext
      final bytes = base64Decode(ct);
      bytes[bytes.length - 5] ^= 0xFF;
      await expectLater(
        () => crypto.decryptRowPayload(
          base64Encode(bytes),
          key: keyA,
          ownerId: 'owner-1',
          table: 'transactions',
          syncId: 'tx-1',
        ),
        throwsA(isA<SyncCryptoException>()),
      );
    });

    test('round-trips receipt photo bytes and binds AAD to objectKey', () async {
      final key = crypto.generateKey();
      final rawPhoto = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
      const objectKey = 'owner-1/tx-1/photo-1.jpg';

      final encrypted = await crypto.encryptPhotoBytes(
        rawPhoto,
        key: key,
        objectKey: objectKey,
      );
      expect(encrypted, isNot(equals(rawPhoto)));

      final decrypted = await crypto.decryptPhotoBytes(
        encrypted,
        key: key,
        objectKey: objectKey,
      );
      expect(decrypted, equals(rawPhoto));

      await expectLater(
        () => crypto.decryptPhotoBytes(
          encrypted,
          key: key,
          objectKey: 'owner-1/tx-1/photo-OTHER.jpg',
        ),
        throwsA(isA<SyncCryptoException>()),
      );
    });
  });

  group('SyncKeyManager', () {
    test('creates key on Drive, caches locally, and shares to second device', () async {
      final cloud = _InMemoryCloudKeyStore();
      final deviceALocal = _InMemoryLocalKeyStore();
      final deviceBLocal = _InMemoryLocalKeyStore();

      final managerA = SyncKeyManager(localStore: deviceALocal, cloudStore: cloud);
      final managerB = SyncKeyManager(localStore: deviceBLocal, cloudStore: cloud);

      final keyA = await managerA.getOrCreateKey('owner-1');
      expect(cloud.uploadCalls, 1);
      expect(deviceALocal.data['owner-1']?.keyId, keyA.keyId);

      // Offline fast path on Device A: no extra Drive calls.
      final listCallsBefore = cloud.listCalls;
      final keyAAgain = await managerA.getOrCreateKey('owner-1');
      expect(keyAAgain.keyId, keyA.keyId);
      expect(cloud.listCalls, listCallsBefore);

      // Device B fetches the exact same key from Drive and caches it locally.
      final keyB = await managerB.getOrCreateKey('owner-1');
      expect(keyB.keyId, keyA.keyId);
      expect(keyB.bytes, equals(keyA.bytes));
      expect(cloud.uploadCalls, 1);
      expect(deviceBLocal.data['owner-1']?.keyId, keyA.keyId);

      // Sign-out clears local cache.
      await managerA.clearLocalCache('owner-1');
      expect(deviceALocal.data['owner-1'], isNull);
    });

    test('resolves simultaneous first-device race by adopting oldest file', () async {
      final cloud = _InMemoryCloudKeyStore();
      final crypto = SyncCryptoService();
      final olderKey = crypto.generateKey();

      // Simulate another device landing an older key file while Device A uploads.
      cloud.onBeforeUpload = () {
        cloud.files['drive-older'] = (
          meta: CloudKeyRecord(
            id: 'drive-older',
            createdAt: DateTime.utc(2026, 1, 1),
          ),
          key: olderKey,
        );
      };

      final manager = SyncKeyManager(
        localStore: _InMemoryLocalKeyStore(),
        cloudStore: cloud,
      );
      final resolved = await manager.getOrCreateKey('owner-1');
      expect(resolved.keyId, olderKey.keyId);
      expect(resolved.bytes, equals(olderKey.bytes));
      expect(cloud.deleteCalls, 1);
      expect(cloud.files.keys, ['drive-older']);
    });
  });

  group('EncryptedSyncRemote', () {
    test('encrypts rows and photos end-to-end across two devices', () async {
      final server = _FakeCiphertextServer();
      final sharedCloudKeys = _InMemoryCloudKeyStore();

      final remoteA = EncryptedSyncRemote(
        inner: server,
        keyManager: SyncKeyManager(
          localStore: _InMemoryLocalKeyStore(),
          cloudStore: sharedCloudKeys,
        ),
        ownerIdProvider: () => 'owner-1',
      );
      final remoteB = EncryptedSyncRemote(
        inner: server,
        keyManager: SyncKeyManager(
          localStore: _InMemoryLocalKeyStore(),
          cloudStore: sharedCloudKeys,
        ),
        ownerIdProvider: () => 'owner-1',
      );

      // Device A pushes a sensitive transaction.
      await remoteA.upsert('transactions', [
        {
          'sync_id': 'tx-100',
          'owner_id': 'owner-1',
          'deleted_at': null,
          'wallet_id': 'w-1',
          'category_id': 'c-1',
          'kind': 'expense',
          'amount': 1250000,
          'note': 'Private medical bill',
          'memo': 'Clinic A',
        },
      ]);

      // Server must only store envelope metadata + opaque ciphertext.
      final rawServerRow = server.tables['transactions']!['tx-100']!;
      expect(rawServerRow.containsKey('amount'), isFalse);
      expect(rawServerRow.containsKey('note'), isFalse);
      expect(rawServerRow.containsKey('wallet_id'), isFalse);
      expect(rawServerRow['ciphertext'], isA<String>());
      expect(rawServerRow['ciphertext'], isNot(contains('Private medical')));
      expect(rawServerRow['key_id'], isA<String>());

      // Device B pulls via keyset pagination and gets full plaintext back.
      final pulled = await remoteB.pullKeyset('transactions', limit: 50);
      expect(pulled, hasLength(1));
      expect(pulled.first['sync_id'], 'tx-100');
      expect(pulled.first['amount'], 1250000);
      expect(pulled.first['note'], 'Private medical bill');
      expect(pulled.first['memo'], 'Clinic A');
      expect(pulled.first['wallet_id'], 'w-1');
      expect(pulled.first['server_updated_at'], isNotNull);

      // Device A uploads a receipt photo; server holds only encrypted bytes.
      final plainPhotoFile = File('${tmpRoot.path}/receipt.jpg');
      final originalBytes = Uint8List.fromList(utf8.encode('FAKE-JPEG-RECEIPT-DATA'));
      await plainPhotoFile.writeAsBytes(originalBytes);
      const photoKey = 'owner-1/tx-100/photo-1.jpg';

      await remoteA.uploadPhoto(photoKey, plainPhotoFile);
      final serverBytes = server.photos[photoKey]!;
      expect(serverBytes, isNot(equals(originalBytes)));
      expect(utf8.decode(serverBytes, allowMalformed: true), isNot(contains('FAKE-JPEG')));

      // Device B downloads and transparently decrypts the receipt photo.
      final downloaded = await remoteB.downloadPhoto(photoKey);
      expect(downloaded, equals(originalBytes));
    });

    test('throws SyncFatalException when cloud key mismatches row key_id', () async {
      final server = _FakeCiphertextServer();
      final cloudA = _InMemoryCloudKeyStore();
      final cloudB = _InMemoryCloudKeyStore();

      final remoteA = EncryptedSyncRemote(
        inner: server,
        keyManager: SyncKeyManager(
          localStore: _InMemoryLocalKeyStore(),
          cloudStore: cloudA,
        ),
        ownerIdProvider: () => 'owner-1',
      );
      final remoteB = EncryptedSyncRemote(
        inner: server,
        keyManager: SyncKeyManager(
          localStore: _InMemoryLocalKeyStore(),
          cloudStore: cloudB,
        ),
        ownerIdProvider: () => 'owner-1',
      );

      await remoteA.upsert('accounts', [
        {
          'sync_id': 'acc-1',
          'owner_id': 'owner-1',
          'deleted_at': null,
          'name': 'Personal',
          'kind': 'personal',
        },
      ]);

      await expectLater(
        () => remoteB.pullKeyset('accounts', limit: 10),
        throwsA(isA<SyncFatalException>()),
      );
    });
  });
}
