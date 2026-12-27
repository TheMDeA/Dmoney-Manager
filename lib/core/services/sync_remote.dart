import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// The server calls the push needs, behind an interface so tests can
/// substitute a fake — no real network in tests.
abstract class SyncRemote {
  /// Upserts [rows] into [table] by `sync_id` (insert or update).
  /// Every row must carry `sync_id` and `owner_id`.
  Future<void> upsert(String table, List<Map<String, dynamic>> rows);

  /// Marks the server rows with these sync ids as deleted
  /// (`deleted_at` set) — sync never hard-deletes server rows.
  /// The payload carries [ownerId] too: every server table
  /// requires `owner_id` NOT NULL, so a tombstone for a row the
  /// server has never seen must be a self-contained insert
  /// (audit #27) — without it the insert violates NOT NULL and
  /// the entry stays queued forever.
  Future<void> tombstone(
    String table,
    List<String> syncIds,
    DateTime deletedAt,
    String ownerId,
  );

  /// Fetches one page of rows from [table] with
  /// `server_updated_at` strictly greater than [updatedAfter]
  /// (null fetches from the beginning), ordered by
  /// `server_updated_at` then `sync_id`, both ascending.
  /// [offset]/[limit] page through that ordered set (offset is
  /// zero-based, limit is the page size). Returns the raw server
  /// rows (snake_case, `sync_id` identity, `server_updated_at`
  /// included). Throws [SyncFatalException] for auth/transport
  /// failures, like the push calls.
  Future<List<Map<String, dynamic>>> pull(
    String table,
    String? updatedAfter,
    int offset,
    int limit,
  );

  /// Uploads one receipt photo's bytes to the `receipts` bucket at
  /// [key] (the Storage object key, never a local path). The file is read by the Storage client (one
  /// in-memory copy, never pre-read by the caller); `upsert: true`
  /// so a retry after a partial failure overwrites instead of
  /// 409-ing. Throws [SyncFatalException] for auth/transport
  /// failures; other Storage errors rethrow unchanged.
  Future<void> uploadPhoto(String key, File file);

  /// Downloads one receipt photo's bytes from the `receipts`
  /// bucket. Throws [SyncFatalException] for auth/transport
  /// failures; a missing object (404) rethrows as a
  /// [StorageException] for the caller to treat as "unavailable".
  Future<Uint8List> downloadPhoto(String key);

  /// Deletes one object from the `receipts` bucket. Best-effort:
  /// a missing object is a no-op, and the caller never lets a
  /// failure here fail a pull/push run. Throws
  /// [SyncFatalException] for auth/transport failures.
  Future<void> deletePhotoObject(String key);

  /// Fetches one server row by sync id, or null when absent. Used
  /// by the photo tombstone path to recover the Storage object key
  /// of a deleted photo (the local row — and its key — is gone by
  /// push time, so the server row is the only place it survives).
  Future<Map<String, dynamic>?> fetchRow(String table, String syncId);

  /// Counts the live (non-deleted) rows of [table] — the sync
  /// preview (P5, idea #7) shows these before a first-run wipe so
  /// the user sees what will arrive. Throws [SyncFatalException]
  /// for auth/transport failures.
  Future<int> countRows(String table);

  /// Upserts one row of the `devices` heartbeat table, keyed by
  /// `device_id` (not `sync_id` — devices has no sync id). A
  /// heartbeat only; no app data flows through it.
  Future<void> upsertDevice(Map<String, dynamic> row);

  /// Lists the signed-in owner's device rows, newest heartbeat
  /// first, for the Settings device list (P5, idea #2).
  Future<List<Map<String, dynamic>>> listDevices();

  /// Fetches the owner's single `sync_prefs` row (currency +
  /// language), or null when prefs were never synced (P5, §7).
  Future<Map<String, dynamic>?> fetchPrefs();

  /// Upserts the owner's `sync_prefs` row, keyed by `owner_id`.
  Future<void> upsertPrefs(Map<String, dynamic> row);

  /// Deletes ALL of the signed-in owner's server data — every row
  /// in the 16 sync tables, plus the receipt photos in Storage
  /// whose keys are passed in — for the Settings "Reset sync data"
  /// action. The deletes are owner-scoped by RLS
  /// (`auth.uid() = owner_id`), so another account's data is never
  /// touched. A table delete only ever removes rows the caller
  /// owns; the photo removal is best-effort (a missing object is
  /// a no-op, a Storage failure is counted, not thrown). Throws
  /// [SyncFatalException] for auth/transport failures — a wipe
  /// that fails halfway leaves a partial server, and the caller
  /// must re-enqueue the local book before reporting it.
  Future<ServerWipeResult> wipeServerData(List<String> photoKeys);
}

/// The outcome of [SyncRemote.wipeServerData]: how many rows were
/// deleted per table, and how many receipt photos were removed
/// from Storage (out of how many were attempted).
class ServerWipeResult {
  const ServerWipeResult({
    required this.deletedRows,
    required this.photosRemoved,
    required this.photosAttempted,
  });

  /// Deleted rows per server table.
  final Map<String, int> deletedRows;

  /// Receipt photos removed from Storage.
  final int photosRemoved;

  /// Receipt photos the wipe tried to remove.
  final int photosAttempted;

  /// Rows deleted across all tables.
  int get totalRows => deletedRows.values.fold(0, (a, b) => a + b);
}

/// One step of the server wipe (see
/// [SupabaseSyncRemote.wipeOperations]): either an UPDATE that
/// clears a self-referencing column before its table is deleted,
/// or a DELETE of every row the caller owns.
sealed class ServerWipeOperation {
  const ServerWipeOperation();
}

/// Sets [column] to NULL on every row of [table] the caller owns.
/// The transfer pair references each other
/// (`A.transfer_id = B`, `B.transfer_id = A`), so the link must
/// be cleared before the table's DELETE — otherwise the single
/// DELETE trips its own foreign key.
class WipeClearColumn extends ServerWipeOperation {
  const WipeClearColumn(this.table, this.column);

  final String table;
  final String column;
}

/// Deletes every row of [table] the caller owns — rows whose
/// [filterColumn] is not empty (every synced row carries a
/// non-empty `sync_id`; `devices` is keyed by `device_id`,
/// `sync_prefs` by `owner_id`).
class WipeDeleteTable extends ServerWipeOperation {
  const WipeDeleteTable(this.table, this.filterColumn, {this.childrenFirst = false});

  final String table;
  final String filterColumn;

  /// Delete rows with a parent first, then the rest — for
  /// self-referencing tables (`categories.parent_id`): a single
  /// DELETE can trip the foreign key when a parent row is removed
  /// while its child still exists.
  final bool childrenFirst;
}

/// Thrown (or wrapped) by the remote for errors that must abort the
/// whole push run: auth failures and transport failures. Anything
/// else — a bad row, a foreign-key violation — is a data error: the
/// push falls back to per-row upserts so one bad row cannot block
/// the rest of the queue.
class SyncFatalException implements Exception {
  SyncFatalException(this.message, [this.cause]);
  final String message;
  final Object? cause;
  @override
  String toString() => 'SyncFatalException: $message';
}

/// Optional capability for remotes that support cursor-based keyset pagination
/// over `(server_updated_at, sync_id)` without offset drift.
abstract interface class KeysetSyncRemote {
  Future<List<Map<String, dynamic>>> pullKeyset(
    String table, {
    String? afterUpdatedAt,
    String? afterSyncId,
    required int limit,
  });
}

/// Optional capability for remotes backed by a unified `sync_records` table
/// that can pull changed rows across all tables in a single keyset-paginated
/// query ordered by `(server_updated_at, table_name, sync_id)`. Each returned
/// row includes its `table_name` key.
abstract interface class UnifiedKeysetSyncRemote {
  bool get supportsUnifiedPull;

  Future<List<Map<String, dynamic>>> pullAllKeyset({
    String? afterUpdatedAt,
    String? afterTableName,
    String? afterSyncId,
    required int limit,
  });
}

/// Optional capability for remotes that can upload photo bytes directly from
/// memory without writing a temporary file to disk.
abstract interface class BinaryPhotoSyncRemote {
  Future<void> uploadPhotoBytes(String key, Uint8List bytes);
}

/// Optional capability for remotes whose [SyncRemote.tombstone] uses an
/// `UPDATE ... WHERE` (safe no-op when a row is absent) rather than an
/// `UPSERT`, so [SyncPushService] does not need an N+1 `fetchRow` pre-check
/// before tombstoning deleted rows.
abstract interface class SafeTombstoneSyncRemote {
  bool get supportsSafeTombstone;
}

/// The real remote, over the Supabase REST client.
class SupabaseSyncRemote
    implements
        SyncRemote,
        KeysetSyncRemote,
        UnifiedKeysetSyncRemote,
        BinaryPhotoSyncRemote,
        SafeTombstoneSyncRemote {
  SupabaseSyncRemote([SupabaseClient? client, Duration? requestTimeout])
    : _client = client ?? Supabase.instance.client,
      _requestTimeout = requestTimeout ?? _defaultRequestTimeout;

  final SupabaseClient _client;

  /// Every Supabase call is bounded by this: the Dart http client
  /// has no default timeout, so a stalled request used to hang the
  /// cycle forever — "Syncing..." with no error, no log row and a
  /// frozen pending count (first sync on a fresh device, 2026-11-23).
  /// The only timeout in the sync path before this was the launch
  /// pull's 30 s wrapper in main.dart. A timeout here surfaces as
  /// [SyncFatalException] (see [_guard]) and the cycle ends with
  /// the `offline` failure mode, like any other transport failure.
  static const _defaultRequestTimeout = Duration(seconds: 30);
  final Duration _requestTimeout;

  /// Unified encrypted envelope table in Supabase (`0001_init.sql`).
  static const recordsTable = 'sync_records';

  @override
  Future<void> upsert(String table, List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) return Future.value();
    final tagged = [
      for (final r in rows) {'table_name': table, ...r},
    ];
    return _guard<void>(
      () => _client
          .from(recordsTable)
          .upsert(tagged, onConflict: 'table_name,sync_id'),
    );
  }

  @override
  Future<void> tombstone(
    String table,
    List<String> syncIds,
    DateTime deletedAt,
    String ownerId,
  ) {
    if (syncIds.isEmpty) return Future.value();
    final stamp = deletedAt.toUtc().toIso8601String();
    // UPDATE (never UPSERT): Postgres validates NOT NULL columns on
    // the INSERT tuple before checking ON CONFLICT. UPDATE is scoped
    // by RLS (auth.uid() = owner_id), bumps server_updated_at via the
    // BEFORE UPDATE trigger, and is a safe no-op if the row is gone.
    return _guard<void>(
      () => _client
          .from(recordsTable)
          .update({'deleted_at': stamp})
          .eq('table_name', table)
          .inFilter('sync_id', syncIds),
    );
  }

  @override
  Future<List<Map<String, dynamic>>> pull(
    String table,
    String? updatedAfter,
    int offset,
    int limit,
  ) async {
    // Filters first, then order/range: PostgrestFilterBuilder
    // carries the filters; order() and range() live on the
    // transform builder it extends, and order() appends, so the
    // two order() calls compose into one `order` parameter.
    // `order` defaults to descending — ascending must be explicit.
    var query = _client.from(recordsTable).select().eq('table_name', table);
    if (updatedAfter != null) {
      query = query.gt('server_updated_at', updatedAfter);
    }
    final data = await _guard(
      () => query
          .order('server_updated_at', ascending: true)
          .order('sync_id', ascending: true)
          .range(offset, offset + limit - 1),
    );
    return List<Map<String, dynamic>>.from(data);
  }

  @override
  Future<List<Map<String, dynamic>>> pullKeyset(
    String table, {
    String? afterUpdatedAt,
    String? afterSyncId,
    required int limit,
  }) async {
    var query = _client.from(recordsTable).select().eq('table_name', table);
    if (afterUpdatedAt != null) {
      final ts = DateTime.tryParse(afterUpdatedAt)?.toUtc().toIso8601String() ??
          afterUpdatedAt;
      if (afterSyncId != null) {
        final escapedId =
            afterSyncId.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
        query = query.or(
          'server_updated_at.gt.$ts,'
          'and(server_updated_at.eq.$ts,sync_id.gt."$escapedId")',
        );
      } else {
        query = query.gt('server_updated_at', ts);
      }
    }
    final data = await _guard(
      () => query
          .order('server_updated_at', ascending: true)
          .order('sync_id', ascending: true)
          .limit(limit),
    );
    return List<Map<String, dynamic>>.from(data);
  }

  @override
  bool get supportsUnifiedPull => true;

  @override
  bool get supportsSafeTombstone => true;

  @override
  Future<List<Map<String, dynamic>>> pullAllKeyset({
    String? afterUpdatedAt,
    String? afterTableName,
    String? afterSyncId,
    required int limit,
  }) async {
    var query = _client.from(recordsTable).select();
    if (afterUpdatedAt != null) {
      final ts = DateTime.tryParse(afterUpdatedAt)?.toUtc().toIso8601String() ??
          afterUpdatedAt;
      if (afterTableName != null && afterSyncId != null) {
        final escapedTable =
            afterTableName.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
        final escapedId =
            afterSyncId.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
        query = query.or(
          'server_updated_at.gt.$ts,'
          'and(server_updated_at.eq.$ts,table_name.gt."$escapedTable"),'
          'and(server_updated_at.eq.$ts,table_name.eq."$escapedTable",sync_id.gt."$escapedId")',
        );
      } else {
        query = query.gt('server_updated_at', ts);
      }
    }
    final data = await _guard(
      () => query
          .order('server_updated_at', ascending: true)
          .order('table_name', ascending: true)
          .order('sync_id', ascending: true)
          .limit(limit),
    );
    return List<Map<String, dynamic>>.from(data);
  }

  @override
  Future<void> uploadPhoto(String key, File file) {
    // Uploaded bytes are AES-256-GCM ciphertext (see EncryptedSyncRemote),
    // so contentType is application/octet-stream to match the receipts
    // bucket allowlist. upsert: true so a retry after a partial failure
    // overwrites instead of 409-ing.
    return _guard<void>(
      () => _client.storage.from('receipts').upload(
        key,
        file,
        fileOptions: const FileOptions(
          upsert: true,
          contentType: 'application/octet-stream',
        ),
      ),
    );
  }

  @override
  Future<void> uploadPhotoBytes(String key, Uint8List bytes) {
    return _guard<void>(
      () => _client.storage.from('receipts').uploadBinary(
        key,
        bytes,
        fileOptions: const FileOptions(
          upsert: true,
          contentType: 'application/octet-stream',
        ),
      ),
    );
  }

  @override
  Future<Uint8List> downloadPhoto(String key) {
    return _guard<Uint8List>(
      () => _client.storage.from('receipts').download(key),
    );
  }

  @override
  Future<void> deletePhotoObject(String key) {
    return _guard<void>(
      () => _client.storage.from('receipts').remove([key]),
    );
  }

  @override
  Future<Map<String, dynamic>?> fetchRow(String table, String syncId) async {
    final data = await _guard(
      () => _client
          .from(recordsTable)
          .select()
          .eq('table_name', table)
          .eq('sync_id', syncId)
          .maybeSingle(),
    );
    if (data == null) return null;
    return Map<String, dynamic>.from(data);
  }

  @override
  Future<int> countRows(String table) async {
    // Exact count, no data: limit(0) returns an empty page while
    // the count still reflects every row the filters match (the
    // count ignores limit/range modifiers). Tombstones don't count
    // — the preview shows what will actually arrive.
    final res = await _guard(
      () => _client
          .from(recordsTable)
          .select('sync_id')
          .eq('table_name', table)
          .isFilter('deleted_at', null)
          .limit(0)
          .count(CountOption.exact),
    );
    return res.count;
  }

  @override
  Future<void> upsertDevice(Map<String, dynamic> row) {
    return _guard<void>(
      () => _client.from('devices').upsert(row, onConflict: 'device_id'),
    );
  }

  @override
  Future<List<Map<String, dynamic>>> listDevices() async {
    // RLS restricts the rows to this owner; the order puts the
    // most recently seen device first.
    final data = await _guard(
      () => _client
          .from('devices')
          .select('device_id,label,last_seen_at,app_version')
          .order('last_seen_at', ascending: false),
    );
    return List<Map<String, dynamic>>.from(data);
  }

  @override
  Future<Map<String, dynamic>?> fetchPrefs() async {
    // One row per owner (owner_id is the primary key); RLS
    // restricts the query to this owner, so maybeSingle is safe.
    final data = await _guard(
      () => _client.from('sync_prefs').select().maybeSingle(),
    );
    if (data == null) return null;
    return Map<String, dynamic>.from(data);
  }

  @override
  Future<void> upsertPrefs(Map<String, dynamic> row) {
    return _guard<void>(
      () => _client.from('sync_prefs').upsert(row, onConflict: 'owner_id'),
    );
  }

  /// The server wipe, as a pure plan (no network): all 14 synced app
  /// tables live inside `sync_records` with no server-side foreign keys,
  /// so wiping is just three owner-scoped deletes.
  static List<ServerWipeOperation> wipeOperations() => const [
    WipeDeleteTable(recordsTable, 'sync_id'),
    WipeDeleteTable('devices', 'device_id'),
    WipeDeleteTable('sync_prefs', 'owner_id'),
  ];

  @override
  Future<ServerWipeResult> wipeServerData(List<String> photoKeys) async {
    final deleted = <String, int>{};
    for (final op in wipeOperations()) {
      switch (op) {
        case WipeClearColumn(:final table, :final column):
          await _guard<void>(
            () => _client
                .from(table)
                .update({column: null})
                .not('sync_id', 'is', null),
          );
        case WipeDeleteTable(
          :final table,
          :final filterColumn,
          :final childrenFirst,
        ):
          var count = 0;
          if (childrenFirst) {
            final children = await _guard(
              () => _client
                  .from(table)
                  .delete()
                  .not('parent_id', 'is', null)
                  .select(filterColumn),
            );
            count += (children as List).length;
          }
          final rows = await _guard(
            () => _client
                .from(table)
                .delete()
                .not(filterColumn, 'is', null)
                .select(filterColumn),
          );
          count += (rows as List).length;
          deleted[table] = count;
      }
    }
    // Receipt photos: best-effort — a missing object is a no-op
    // and a Storage failure must not fail the wipe (the rows are
    // already gone; an orphaned object is invisible to the app).
    var photosRemoved = 0;
    for (final key in photoKeys) {
      try {
        await deletePhotoObject(key);
        photosRemoved++;
      } catch (_) {
        // Best-effort: see above.
      }
    }
    return ServerWipeResult(
      deletedRows: deleted,
      photosRemoved: photosRemoved,
      photosAttempted: photoKeys.length,
    );
  }

  /// Runs a Supabase call, classifying failures: auth (401/403,
  /// PostgREST JWT errors PGRST301-303, Postgres RLS 42501) and
  /// transport errors abort the run; data errors (PostgREST 400/409,
  /// FK violations, …) rethrow unchanged for the per-row fallback.
  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(_requestTimeout);
    } on PostgrestException catch (e) {
      final rawCode = e.code;
      if (rawCode == '401' ||
          rawCode == '403' ||
          rawCode == '42501' ||
          rawCode == 'PGRST301' ||
          rawCode == 'PGRST302' ||
          rawCode == 'PGRST303') {
        throw SyncFatalException(
          'Supabase rejected the request (${e.code}): ${e.message}',
          e,
        );
      }
      final code = int.tryParse(rawCode ?? '');
      // The service is unavailable (502/503/504 — a paused
      // free-tier project answers 503): abort the run like any
      // other transport failure. Retrying per row would fail the
      // same way, and the named failure mode (§12) names it.
      if (code == 502 || code == 503 || code == 504) {
        throw SyncFatalException(
          'Supabase is unavailable (${e.code}): ${e.message}',
          e,
        );
      }
      rethrow;
    } on AuthException catch (e) {
      throw SyncFatalException('Supabase auth failed: ${e.message}', e);
    } on StorageException catch (e) {
      // Storage errors carry the HTTP status as a string ('401',
      // '403', '404', …). Auth failures abort the run like the
      // PostgREST ones above; anything else (missing object,
      // conflict, …) is a data error for the caller to handle.
      if (e.statusCode == '401' || e.statusCode == '403') {
        throw SyncFatalException(
          'Supabase Storage rejected the request (${e.statusCode}): ${e.message}',
          e,
        );
      }
      if (e.statusCode == '502' ||
          e.statusCode == '503' ||
          e.statusCode == '504') {
        throw SyncFatalException(
          'Supabase Storage is unavailable (${e.statusCode}): ${e.message}',
          e,
        );
      }
      rethrow;
    } on SocketException catch (e) {
      throw SyncFatalException('No connection to Supabase: $e', e);
    } on TimeoutException catch (e) {
      throw SyncFatalException('Supabase request timed out: $e', e);
    } on http.ClientException catch (e) {
      throw SyncFatalException('Supabase request failed: $e', e);
    }
  }
}
