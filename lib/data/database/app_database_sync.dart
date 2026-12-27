part of 'app_database.dart';

extension AppDatabaseSync on AppDatabase {
  // ------------------------------- sync --------------------------------

  /// Records one local mutation for the P2 push. Must be called in the
  /// same transaction as the data change — every write helper below
  /// does exactly that, so an outbox entry and its row can never
  /// disagree. [op] is 'insert', 'update' or 'delete'.
  Future<void> _enqueueOutbox(String tableName, String syncId, String op) {
    return into(syncOutbox).insert(
      SyncOutboxCompanion.insert(targetTable: tableName, syncId: syncId, op: op),
    );
  }

  /// Public form of [_enqueueOutbox] for the conflict keeper's
  /// Restore: the restored row is a new local edit, so it gets an
  /// outbox entry and the next push sends it as the newest change.
  Future<void> enqueueOutbox(String tableName, String syncId, String op) =>
      _enqueueOutbox(tableName, syncId, op);

  /// Sync id to store for a companion-built insert: keep the caller's
  /// when present, else a fresh UUID. (Restores re-insert with the
  /// original id; everything else lets the helper generate one.)
  String _companionSyncId(Value<String> present) =>
      present.present ? present.value : _newSyncId();

  /// Assigns a sync id (and a fresh [updatedAt]) to every synced row
  /// that does not have one yet. Used by the v17→v18 migration — the
  /// new column lands with the '' default on every existing row —
  /// and by backup restore, which copies rows from pre-v18 backups
  /// that have no sync ids at all. Categories are backfilled before
  /// keywords: a keyword's sync id is derived from its category's.
  /// Rows that already have a sync id are untouched.
  Future<void> backfillMissingSyncIds() async {
    const idTables = [
      'accounts',
      'categories',
      'wallets',
      'goals',
      'installment_plans',
      'debts',
      'debt_payments',
      'goal_deposits',
      'recurring_transactions',
      'transaction_templates',
      'transactions',
      'transaction_photos',
      'budgets',
    ];
    final now = DateTime.now();
    for (final table in idTables) {
      final rows = await customSelect(
        'SELECT id FROM "$table" WHERE sync_id = \'\'',
        readsFrom: {},
      ).get();
      for (final row in rows) {
        await customUpdate(
          'UPDATE "$table" SET sync_id = ?, updated_at = ? WHERE id = ?',
          variables: [
            Variable.withString(_newSyncId()),
            Variable.withDateTime(now),
            Variable.withInt(row.read<int>('id')),
          ],
          updates: {},
        );
      }
    }
    // Keywords carry no integer id: their sync id is deterministic —
    // 'kw:' || keyword || ':' || category sync id — so two devices
    // learning the same keyword produce the same id (see
    // 0001_init.sql). An orphaned keyword (its category is gone)
    // falls back to a random id so the row is still syncable.
    final keywords = await customSelect(
      'SELECT keyword, category_id FROM category_keywords '
      "WHERE sync_id = ''",
      readsFrom: {},
    ).get();
    for (final row in keywords) {
      final keyword = row.read<String>('keyword');
      final categoryId = row.read<int>('category_id');
      final category = await (select(
        categories,
      )..where((c) => c.id.equals(categoryId))).getSingleOrNull();
      final syncId = category == null
          ? _newSyncId()
          : _keywordSyncId(keyword, category.syncId);
      await customUpdate(
        'UPDATE category_keywords SET sync_id = ?, updated_at = ? '
        'WHERE keyword = ? AND category_id = ?',
        variables: [
          Variable.withString(syncId),
          Variable.withDateTime(now),
          Variable.withString(keyword),
          Variable.withInt(categoryId),
        ],
        updates: {},
      );
    }
  }

  /// Explicit ORDER BY for bulk outbox enqueues so SQLite does not
  /// scan the unique `sync_id` covering index in random UUID order
  /// (which would place transfer-fee rows or subcategories ahead of
  /// their parents across 100-row push batches). `category_keywords`
  /// uses a composite primary key and has no `id` column.
  String _bulkEnqueueOrderBy(String table) => switch (table) {
    'categories' =>
      ' ORDER BY CASE WHEN parent_id IS NULL THEN 0 ELSE 1 END, id',
    'transactions' =>
      ' ORDER BY CASE WHEN transfer_id IS NULL THEN 0 ELSE 1 END, id',
    'category_keywords' => '',
    _ => ' ORDER BY id',
  };

  /// Resets sync state after a backup restore (P2 decision — see the
  /// concept doc §5). The restored database replaces every row, so
  /// pre-restore outbox entries describe row states that no longer
  /// exist, the pushed-hash records describe payloads that may no
  /// longer match, and the pull cursor points at a server state the
  /// local data no longer matches. So: clear the outbox and the hash
  /// records, re-enqueue every restored row as an insert (the server
  /// upsert is idempotent, so the restored state becomes the seed),
  /// and reset the pull cursor so P3 pulls from the beginning.
  /// Must be called inside the restore transaction.
  Future<void> resetSyncAfterRestore() async {
    const tables = [
      'accounts',
      'categories',
      'wallets',
      'goals',
      'installment_plans',
      'debts',
      'debt_payments',
      'goal_deposits',
      'recurring_transactions',
      'transaction_templates',
      'budgets',
      'transactions',
      'category_keywords',
      'transaction_photos',
    ];
    await customStatement('DELETE FROM sync_outbox');
    await customStatement('DELETE FROM sync_pushed');
    await customStatement('DELETE FROM sync_conflicts');
    await customStatement('DELETE FROM sync_dead_letters');
    for (final table in tables) {
      final orderBy = _bulkEnqueueOrderBy(table);
      await customStatement(
        "INSERT INTO sync_outbox (target_table, sync_id, op) "
        "SELECT '$table', sync_id, 'insert' FROM \"$table\" "
        "WHERE sync_id <> ''$orderBy",
      );
    }
    await customUpdate(
      'UPDATE sync_state SET last_pull_cursor = NULL, '
      'last_sync_at = NULL WHERE id = 1',
      variables: const [],
      updates: {syncState},
    );
    // The per-table pull cursors (v20) reset too — otherwise the
    // next pull would resume from a cursor that points past the
    // restored rows and skip server rows newer than the backup.
    await customStatement('DELETE FROM sync_pull_cursors');
  }

  /// Watches the sync_state row (P5 status UI): last pull cursor +
  /// last sync time. Null before the first sync (the row is
  /// created in onCreate, so in practice it exists with nulls).
  Stream<SyncStateData?> watchSyncState() =>
      (select(syncState)..where((s) => s.id.equals(1))).watchSingleOrNull();

  /// Watches the number of pending outbox entries (P5 status UI +
  /// the save trigger). The outbox is small, so counting the
  /// watched rows is cheaper than a selectOnly count query.
  Stream<int> watchOutboxCount() => customSelect(
    'SELECT COUNT(*) AS c FROM sync_outbox',
    readsFrom: {syncOutbox},
  ).watchSingle().map((row) => row.read<int>('c'));

  /// Wipes every synced table for a first-run migration (P5, §11):
  /// children first, then the outbox, the pushed-hash log and the
  /// conflict keeper, and the pull cursor reset so the next pull
  /// starts from the beginning. One transaction — a failure leaves
  /// the local data untouched. The seed categories go with the
  /// wipe; the pull re-creates the server's categories.
  /// `sync_state` is UPDATED, not deleted: the pull reads the row
  /// with getSingle(), so the row must survive the wipe.
  Future<void> wipeLocalDataForSync() async {
    const tables = [
      'transaction_photos',
      'transactions',
      'debt_payments',
      'goal_deposits',
      'budgets',
      'transaction_templates',
      'recurring_transactions',
      'category_keywords',
      'installment_plans',
      'debts',
      'goals',
      'categories',
      'wallets',
      'accounts',
    ];
    await transaction(() async {
      for (final table in tables) {
        await customStatement('DELETE FROM "$table"');
      }
      await customStatement('DELETE FROM sync_outbox');
      await customStatement('DELETE FROM sync_pushed');
      await customStatement('DELETE FROM sync_conflicts');
      await customStatement('DELETE FROM sync_dead_letters');
      // The per-table pull cursors (v20) go too — the migration
      // pulls from the beginning, and a stale per-table cursor
      // would skip server rows the wipe just made "new" again.
      await customStatement('DELETE FROM sync_pull_cursors');
      await customUpdate(
        'UPDATE sync_state SET last_pull_cursor = NULL, '
        'last_sync_at = NULL WHERE id = 1',
        variables: const [],
        updates: {syncState},
      );
    });
  }

  /// Live list of conflict-keeper entries, newest overwrite first.
  Stream<List<SyncConflict>> watchSyncConflicts() =>
      (select(syncConflicts)
            ..orderBy([(c) => OrderingTerm.desc(c.overwrittenAt)]))
          .watch();

  /// Records a conflict-keeper entry (P3): the local row that a
  /// pull overwrote, kept as JSON so the user can restore it.
  /// One entry per (table, sync id) — a newer overwrite replaces
  /// the older loser. Must be called inside the pull's apply
  /// transaction, so the record and the overwrite land together.
  Future<void> recordSyncConflict({
    required String targetTable,
    required String syncId,
    required String losingJson,
    String? winningDevice,
  }) async {
    final existing =
        await (select(syncConflicts)
              ..where((c) => c.targetTable.equals(targetTable))
              ..where((c) => c.syncId.equals(syncId)))
            .getSingleOrNull();
    final now = DateTime.now();
    if (existing == null) {
      await into(syncConflicts).insert(
        SyncConflictsCompanion.insert(
          targetTable: targetTable,
          syncId: syncId,
          losingJson: losingJson,
          overwrittenAt: Value(now),
          winningDevice: Value(winningDevice),
        ),
      );
    } else {
      await (update(
        syncConflicts,
      )..where((c) => c.id.equals(existing.id))).write(
        SyncConflictsCompanion(
          losingJson: Value(losingJson),
          overwrittenAt: Value(now),
          winningDevice: Value(winningDevice),
        ),
      );
    }
  }

  /// Deletes one conflict-keeper entry (user dismissed it, or it
  /// was restored). Local bookkeeping only — no outbox entry.
  Future<void> deleteSyncConflict(int id) =>
      (delete(syncConflicts)..where((c) => c.id.equals(id))).go();

  /// Drops the last-push hash record for [syncId]. The hash means
  /// "the server already holds this exact content" — a conflict
  /// Restore re-applies content the server is known NOT to hold
  /// (the winner overwrote it), so the stale hash must go or the
  /// push's unchanged-skip would swallow the restored edit.
  /// Called by [SyncConflictService.restoreConflict]; local
  /// bookkeeping only — no outbox entry.
  Future<void> clearPushedHash(String syncId) =>
      (delete(syncPushed)..where((p) => p.syncId.equals(syncId))).go();

  /// One-shot pending-outbox count (P6 chunked push: the
  /// orchestrator decides the push mode from it). Cheaper than
  /// reading the rows — a COUNT(*) over the outbox.
  Future<int> outboxCount() async {
    final row = await customSelect(
      'SELECT COUNT(*) AS c FROM sync_outbox',
      readsFrom: {syncOutbox},
    ).getSingle();
    return row.read<int>('c');
  }

  /// Enqueues every local row as an 'insert' for the initial push
  /// (P6, §11). Rows that predate sync — the seed categories and
  /// every row the v18 backfill gave a sync id — have no outbox
  /// entry, so a plain drain would push nothing and the first sync
  /// would silently upload an empty library. Rows that already
  /// have an outbox entry are left alone (the NOT EXISTS guard),
  /// so calling this twice — or after new edits — never
  /// duplicates an entry. One transaction: a failure enqueues
  /// nothing. The server upsert is idempotent, so a row the
  /// server already holds is acked as unchanged by the hash
  /// check, never re-sent. Returns how many entries were added.
  Future<int> enqueueAllRowsForInitialPush() async {
    const tables = [
      'accounts',
      'categories',
      'wallets',
      'goals',
      'installment_plans',
      'debts',
      'debt_payments',
      'goal_deposits',
      'recurring_transactions',
      'transaction_templates',
      'budgets',
      'transactions',
      'category_keywords',
      'transaction_photos',
    ];
    var added = 0;
    await transaction(() async {
      for (final table in tables) {
        final orderBy = _bulkEnqueueOrderBy(table);
        added += await customUpdate(
          'INSERT INTO sync_outbox (target_table, sync_id, op) '
          'SELECT ?, sync_id, ? FROM "$table" '
          'WHERE sync_id != ? '
          'AND NOT EXISTS (SELECT 1 FROM sync_outbox o '
          'WHERE o.target_table = ? AND o.sync_id = "$table".sync_id)$orderBy',
          variables: [
            Variable.withString(table),
            Variable.withString('insert'),
            Variable.withString(''),
            Variable.withString(table),
          ],
          updates: {syncOutbox},
        );
      }
    });
    return added;
  }

  /// Records one sync run in the local log (P6, §8/§12) and
  /// prunes older rows, keeping the newest 50. Local-only —
  /// never synced, no outbox entry. The caller guards this call:
  /// logging must never fail a cycle.
  Future<void> recordSyncLog({
    required int pushed,
    required int pulled,
    required int conflicts,
    required int failed,
    String? failureMode,
    String? error,
    int? durationMs,
    String? phase,
    int? skipped,
    String? firstFailedTable,
    String? firstFailedSyncId,
  }) async {
    final trimmed = error == null
        ? null
        : (error.length > 500 ? error.substring(0, 500) : error);
    await transaction(() async {
      await into(syncLog).insert(
        SyncLogCompanion.insert(
          pushed: Value(pushed),
          pulled: Value(pulled),
          conflicts: Value(conflicts),
          failed: Value(failed),
          failureMode: Value(failureMode),
          error: Value(trimmed),
          durationMs: Value(durationMs),
          phase: Value(phase),
          skipped: Value(skipped),
          firstFailedTable: Value(firstFailedTable),
          firstFailedSyncId: Value(firstFailedSyncId),
        ),
      );
      await customStatement(
        'DELETE FROM sync_log WHERE id NOT IN '
        '(SELECT id FROM sync_log ORDER BY id DESC LIMIT 50)',
      );
    });
  }

  /// The per-table pull cursor for [targetTable] (schema v20),
  /// or null when the table has never pulled a page.
  Future<String?> pullCursorFor(String targetTable) async {
    final row =
        await (select(
          syncPullCursors,
        )..where((c) => c.targetTable.equals(targetTable))).getSingleOrNull();
    return row?.cursor;
  }

  /// Loads every stored per-table pull cursor in a single query.
  Future<Map<String, String?>> allPullCursors() async {
    final rows = await select(syncPullCursors).get();
    return {for (final r in rows) r.targetTable: r.cursor};
  }

  /// Stores the per-table pull cursor (upsert by table). A null
  /// cursor clears the row's value; the caller decides the value
  /// — see [SyncPullService] for the skip rule.
  Future<void> setPullCursor(String targetTable, String? cursor) async {
    final existing =
        await (select(
          syncPullCursors,
        )..where((c) => c.targetTable.equals(targetTable))).getSingleOrNull();
    if (existing == null) {
      await into(syncPullCursors).insert(
        SyncPullCursorsCompanion.insert(
          targetTable: targetTable,
          cursor: Value(cursor),
        ),
      );
    } else {
      await (update(
        syncPullCursors,
      )..where((c) => c.targetTable.equals(targetTable))).write(
        SyncPullCursorsCompanion(cursor: Value(cursor)),
      );
    }
  }

  /// Drops every per-table pull cursor (first-run wipe: the next
  /// pull fetches everything from the server again).
  Future<void> clearPullCursors() => delete(syncPullCursors).go();

  /// Live list of parked sync entries, newest park first.
  Stream<List<SyncDeadLetter>> watchDeadLetters() =>
      (select(syncDeadLetters)
            ..orderBy([(d) => OrderingTerm.desc(d.parkedAt)]))
          .watch();

  /// Parks an outbox entry that can never succeed as it stands
  /// (schema v19, audit #18): a receipt photo whose local file
  /// is gone. One entry per (table, sync id) — re-parking
  /// refreshes the timestamp. The caller acks the outbox entry
  /// itself, so the parked row stops failing every cycle.
  Future<void> recordDeadLetter({
    required String targetTable,
    required String syncId,
    required String reason,
  }) async {
    final existing =
        await (select(syncDeadLetters)
              ..where((d) => d.targetTable.equals(targetTable))
              ..where((d) => d.syncId.equals(syncId)))
            .getSingleOrNull();
    final now = DateTime.now();
    if (existing == null) {
      await into(syncDeadLetters).insert(
        SyncDeadLettersCompanion.insert(
          targetTable: targetTable,
          syncId: syncId,
          reason: reason,
          parkedAt: Value(now),
        ),
      );
    } else {
      await (update(
        syncDeadLetters,
      )..where((d) => d.id.equals(existing.id))).write(
        SyncDeadLettersCompanion(
          reason: Value(reason),
          parkedAt: Value(now),
        ),
      );
    }
  }

  /// Deletes one parked entry (user retried or deleted it).
  /// Local bookkeeping only — no outbox entry.
  Future<void> deleteDeadLetter(int id) =>
      (delete(syncDeadLetters)..where((d) => d.id.equals(id))).go();

  /// Drops parked entries for a row that is gone (its photo was
  /// deleted) so a stale entry never lingers in Settings.
  Future<void> deleteDeadLettersForSyncId(String syncId) =>
      (delete(
        syncDeadLetters,
      )..where((d) => d.syncId.equals(syncId))).go();

  /// The newest sync-log rows, newest first, for the Settings
  /// "Recent syncs" list (P6).
  Stream<List<SyncLogData>> watchRecentSyncLog({int limit = 5}) =>
      (select(syncLog)
            ..orderBy([(l) => OrderingTerm.desc(l.id)])
            ..limit(limit))
          .watch();
}
