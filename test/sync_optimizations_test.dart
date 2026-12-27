import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/services/encrypted_sync_remote.dart';
import 'package:dmoney_manager/core/services/sync_crypto.dart';
import 'package:dmoney_manager/core/services/sync_key_manager.dart';
import 'package:dmoney_manager/core/services/sync_orchestrator.dart';
import 'package:dmoney_manager/core/services/sync_pull_service.dart';
import 'package:dmoney_manager/core/services/sync_push_service.dart';
import 'package:dmoney_manager/core/services/sync_remote.dart';
import 'package:dmoney_manager/data/database/app_database.dart';

class _MemLocalKeyStore implements SyncKeyLocalStore {
  final Map<String, SyncEncryptionKey> data = {};
  @override
  Future<SyncEncryptionKey?> read(String ownerId) async => data[ownerId];
  @override
  Future<void> write(String ownerId, SyncEncryptionKey key) async =>
      data[ownerId] = key;
  @override
  Future<void> delete(String ownerId) async => data.remove(ownerId);
}

class _MemCloudKeyStore implements SyncKeyCloudStore {
  final Map<String, ({CloudKeyRecord meta, SyncEncryptionKey key})> files = {};
  int _seq = 0;

  @override
  Future<List<CloudKeyRecord>> listKeyFiles({
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async => [for (final f in files.values) f.meta];

  @override
  Future<SyncEncryptionKey> downloadKeyFile(
    String fileId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async => files[fileId]!.key;

  @override
  Future<String> uploadKeyFile(
    SyncEncryptionKey key, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async {
    final id = 'f-${++_seq}';
    files[id] = (
      meta: CloudKeyRecord(id: id, createdAt: DateTime.now().toUtc()),
      key: key,
    );
    return id;
  }

  @override
  Future<void> deleteKeyFile(
    String fileId, {
    GoogleSignInAccount? account,
    bool promptIfNecessary = false,
  }) async => files.remove(fileId);
}

/// Fake remote implementing the unified `sync_records` capabilities
/// (`UnifiedKeysetSyncRemote`, `BinaryPhotoSyncRemote`, `SafeTombstoneSyncRemote`).
class _UnifiedFakeRemote
    implements
        SyncRemote,
        KeysetSyncRemote,
        UnifiedKeysetSyncRemote,
        BinaryPhotoSyncRemote,
        SafeTombstoneSyncRemote {
  final List<Map<String, dynamic>> records = [];
  final Map<String, Uint8List> photos = {};
  int pullCalls = 0;
  int pullKeysetCalls = 0;
  int pullAllKeysetCalls = 0;
  int fetchRowCalls = 0;
  int uploadPhotoFileCalls = 0;
  int uploadPhotoBytesCalls = 0;
  int tombstoneCalls = 0;
  int _tick = 0;

  String _nextTs() => DateTime.utc(2026, 6, 1, 0, 0, ++_tick).toIso8601String();

  @override
  bool get supportsUnifiedPull => true;

  @override
  bool get supportsSafeTombstone => true;

  @override
  Future<void> upsert(String table, List<Map<String, dynamic>> rows) async {
    for (final row in rows) {
      final ts = _nextTs();
      final copy = {'table_name': table, ...row, 'server_updated_at': ts};
      records.removeWhere(
        (r) => r['table_name'] == table && r['sync_id'] == row['sync_id'],
      );
      records.add(copy);
    }
  }

  @override
  Future<void> tombstone(
    String table,
    List<String> syncIds,
    DateTime deletedAt,
    String ownerId,
  ) async {
    tombstoneCalls++;
    final stamp = deletedAt.toUtc().toIso8601String();
    for (final r in records) {
      if (r['table_name'] == table && syncIds.contains(r['sync_id'])) {
        r['deleted_at'] = stamp;
        r['server_updated_at'] = _nextTs();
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
    pullCalls++;
    return pullKeyset(table, afterUpdatedAt: updatedAfter, limit: limit);
  }

  @override
  Future<List<Map<String, dynamic>>> pullKeyset(
    String table, {
    String? afterUpdatedAt,
    String? afterSyncId,
    required int limit,
  }) async {
    pullKeysetCalls++;
    final matching = records.where((r) {
      if (r['table_name'] != table) return false;
      if (afterUpdatedAt == null) return true;
      final ts = r['server_updated_at'] as String;
      final cmp = ts.compareTo(afterUpdatedAt);
      if (cmp > 0) return true;
      if (cmp == 0 && afterSyncId != null) {
        return (r['sync_id'] as String).compareTo(afterSyncId) > 0;
      }
      return false;
    }).toList()
      ..sort((a, b) {
        final c = (a['server_updated_at'] as String)
            .compareTo(b['server_updated_at'] as String);
        if (c != 0) return c;
        return (a['sync_id'] as String).compareTo(b['sync_id'] as String);
      });
    return matching.take(limit).map((r) => Map<String, dynamic>.from(r)).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> pullAllKeyset({
    String? afterUpdatedAt,
    String? afterTableName,
    String? afterSyncId,
    required int limit,
  }) async {
    pullAllKeysetCalls++;
    final matching = records.where((r) {
      if (afterUpdatedAt == null) return true;
      final ts = r['server_updated_at'] as String;
      final cmp = ts.compareTo(afterUpdatedAt);
      if (cmp > 0) return true;
      if (cmp == 0 && afterTableName != null && afterSyncId != null) {
        final tCmp = (r['table_name'] as String).compareTo(afterTableName);
        if (tCmp > 0) return true;
        if (tCmp == 0) {
          return (r['sync_id'] as String).compareTo(afterSyncId) > 0;
        }
      }
      return false;
    }).toList()
      ..sort((a, b) {
        final c = (a['server_updated_at'] as String)
            .compareTo(b['server_updated_at'] as String);
        if (c != 0) return c;
        final t = (a['table_name'] as String)
            .compareTo(b['table_name'] as String);
        if (t != 0) return t;
        return (a['sync_id'] as String).compareTo(b['sync_id'] as String);
      });
    return matching.take(limit).map((r) => Map<String, dynamic>.from(r)).toList();
  }

  @override
  Future<void> uploadPhoto(String key, File file) async {
    uploadPhotoFileCalls++;
    photos[key] = await file.readAsBytes();
  }

  @override
  Future<void> uploadPhotoBytes(String key, Uint8List bytes) async {
    uploadPhotoBytesCalls++;
    photos[key] = bytes;
  }

  @override
  Future<Uint8List> downloadPhoto(String key) async => photos[key]!;

  @override
  Future<void> deletePhotoObject(String key) async => photos.remove(key);

  @override
  Future<Map<String, dynamic>?> fetchRow(String table, String syncId) async {
    fetchRowCalls++;
    for (final r in records) {
      if (r['table_name'] == table && r['sync_id'] == syncId) {
        return Map<String, dynamic>.from(r);
      }
    }
    return null;
  }

  @override
  Future<int> countRows(String table) async =>
      records.where((r) => r['table_name'] == table && r['deleted_at'] == null).length;

  @override
  Future<void> upsertDevice(Map<String, dynamic> row) async {}

  @override
  Future<List<Map<String, dynamic>>> listDevices() async => const [];

  @override
  Future<Map<String, dynamic>?> fetchPrefs() async => null;

  @override
  Future<void> upsertPrefs(Map<String, dynamic> row) async {}

  @override
  Future<ServerWipeResult> wipeServerData(List<String> photoKeys) async {
    records.clear();
    return const ServerWipeResult(
      deletedRows: {},
      photosRemoved: 0,
      photosAttempted: 0,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ownerId = 'owner-opt-1';
  late AppDatabase db;
  late _UnifiedFakeRemote inner;
  late EncryptedSyncRemote remote;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.init();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    inner = _UnifiedFakeRemote();
    final keyManager = SyncKeyManager(
      localStore: _MemLocalKeyStore(),
      cloudStore: _MemCloudKeyStore(),
    );
    remote = EncryptedSyncRemote(
      inner: inner,
      keyManager: keyManager,
      crypto: SyncCryptoService(),
      ownerIdProvider: () => ownerId,
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('incremental pull collapses 14 per-table calls into 1 unified pullAllKeyset call', () async {
    // Seed an existing global cursor so pullNow runs in incremental mode.
    await (db.update(db.syncState)..where((s) => s.id.equals(1))).write(
      const SyncStateCompanion(
        lastPullCursor: Value('2026-06-01T00:00:00.000Z'),
      ),
    );

    // Push an encrypted account + wallet directly to the fake server.
    await remote.upsert('accounts', [
      {
        'sync_id': 'acc-u1',
        'owner_id': ownerId,
        'name': 'Unified Account',
        'kind': 'personal',
        'color_hex': '#4CAF50',
        'updated_at': '2026-06-01T00:00:01.000Z',
        'deleted_at': null,
      },
    ]);
    await remote.upsert('wallets', [
      {
        'sync_id': 'wal-u1',
        'owner_id': ownerId,
        'account_id': 'acc-u1',
        'name': 'Unified Wallet',
        'kind': 'cash',
        'balance': 50000,
        'initial_amount': 50000,
        'color_hex': '#2196F3',
        'logo_template': null,
        'sort_order': 0,
        'credit_limit': null,
        'statement_day': null,
        'due_day': null,
        'interest_rate_monthly': null,
        'interest_rate_annual': null,
        'updated_at': '2026-06-01T00:00:02.000Z',
        'deleted_at': null,
      },
    ]);

    final pull = SyncPullService(db: db, remote: remote, ownerId: ownerId);
    final res = await pull.pullNow();

    expect(res.error, isNull);
    expect(res.firstFailure, isNull);
    expect(res.applied, 2);
    // Single unified pull call instead of 14 per-table pullKeyset calls!
    expect(inner.pullAllKeysetCalls, 1);
    expect(inner.pullKeysetCalls, 0);
    expect(inner.pullCalls, 0);

    // Idle follow-up pull also takes only 1 HTTP call and applies 0 rows.
    final idle = await pull.pullNow();
    expect(idle.error, isNull);
    expect(idle.pulled, 0);
    expect(inner.pullAllKeysetCalls, 2);
    expect(inner.pullKeysetCalls, 0);
  });

  test('SafeTombstoneSyncRemote skips N+1 fetchRow calls on deletes', () async {
    final accountId = await db.into(db.accounts).insert(
      AccountsCompanion.insert(
        name: 'Personal',
        kind: 'personal',
        syncId: const Value('acc-local-1'),
      ),
    );
    final walletId = await db.createWallet(
      name: 'Temp Wallet',
      kind: 'cash',
      accountId: accountId,
    );
    final pusher = SyncPushService(db: db, remote: remote, ownerId: ownerId);
    final first = await pusher.pushNow();
    expect(first.error, isNull);
    expect(first.pushed, greaterThanOrEqualTo(1));

    await db.deleteWallet(walletId);
    inner.fetchRowCalls = 0;

    final delRes = await pusher.pushNow();
    expect(delRes.error, isNull);
    expect(delRes.pushed, 1);
    expect(inner.tombstoneCalls, 1);
    // Zero per-delete fetchRow round-trips!
    expect(inner.fetchRowCalls, 0);
  });

  test('BinaryPhotoSyncRemote uploads encrypted photo bytes directly from memory', () async {
    final tmp = File('${Directory.systemTemp.path}/dmoney_opt_photo_test.jpg');
    await tmp.writeAsBytes(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]));
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete();
    });

    await remote.uploadPhoto('$ownerId/receipt-1.jpg', tmp);

    expect(inner.uploadPhotoBytesCalls, 1);
    expect(inner.uploadPhotoFileCalls, 0);

    final roundTripped = await remote.downloadPhoto('$ownerId/receipt-1.jpg');
    expect(roundTripped, Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]));
  });

  test('SyncOrchestrator caches remote and honors skipPull on launch', () async {
    var factoryCalls = 0;
    final orchestrator = SyncOrchestrator(
      db: db,
      remoteFactory: () {
        factoryCalls++;
        return remote;
      },
      currentUserId: () => ownerId,
    );

    // Accessing remote multiple times only invokes the factory once.
    expect(identical(orchestrator.remote, orchestrator.remote), isTrue);
    expect(factoryCalls, 1);

    // Running syncNow(skipPull: true) skips pull while still succeeding.
    await AppPrefs.setSyncInitialPushSeeded(true);
    final cycle = await orchestrator.syncNow(skipPull: true);
    expect(cycle.error, isNull);
    expect(inner.pullAllKeysetCalls, 0);
    expect(inner.pullKeysetCalls, 0);
    expect(inner.pullCalls, 0);
  });

  test('push followed by unified pullAllKeyset does not record false self-conflicts', () async {
    // Seed an existing global cursor so pullNow runs in unified incremental mode.
    await (db.update(db.syncState)..where((s) => s.id.equals(1))).write(
      const SyncStateCompanion(
        lastPullCursor: Value('2026-06-01T00:00:00.000Z'),
      ),
    );

    final accountId = await db.into(db.accounts).insert(
      AccountsCompanion.insert(
        name: 'Personal',
        kind: 'personal',
        syncId: const Value('acc-self-1'),
      ),
    );
    final walletId = await db.createWallet(
      name: 'Cash',
      kind: 'cash',
      accountId: accountId,
      initialAmount: 500000,
    );
    final catId = await db.into(db.categories).insert(
      CategoriesCompanion.insert(
        name: 'Food',
        kind: 'expense',
        syncId: const Value('cat-self-1'),
      ),
    );
    await db.addTransaction(
      TransactionsCompanion.insert(
        walletId: walletId,
        categoryId: catId,
        amount: 123161,
        kind: 'expense',
        date: DateTime(2026, 12, 27),
        note: const Value('Testtt'),
      ),
    );

    final pusher = SyncPushService(db: db, remote: remote, ownerId: ownerId);
    final pushRes = await pusher.pushNow();
    expect(pushRes.error, isNull);
    expect(pushRes.pushed, 2);

    // Unified pull echoes back the pushed rows with `table_name` attached.
    final puller = SyncPullService(db: db, remote: remote, ownerId: ownerId);
    final pullRes = await puller.pullNow();
    expect(pullRes.error, isNull);
    expect(pullRes.pulled, 2);
    expect(pullRes.conflicts, 0);
    expect(inner.pullAllKeysetCalls, 1);

    final conflicts = await db.select(db.syncConflicts).get();
    expect(conflicts, isEmpty);
  });
}
