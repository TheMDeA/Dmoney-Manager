part of 'app_database.dart';

extension AppDatabaseTransactions on AppDatabase {
  /// Inserts the hidden "Transfer" category if it doesn't exist yet
  /// (used by the v1→v2 migration; the fresh seed inserts it directly).
  /// Runs during migration, before the sync columns exist — no outbox
  /// entry; the v18 backfill covers the row.
  Future<void> _ensureTransferCategory() async {
    final existing = await (select(
      categories,
    )..where((c) => c.kind.equals('transfer'))).get();
    if (existing.isEmpty) {
      await into(categories).insert(
        CategoriesCompanion.insert(
          name: 'Transfer',
          iconKey: const Value('swap_horiz'),
          colorHex: const Value('#9CA3AF'),
          kind: 'transfer',
        ),
      );
    }
  }

  Future<int> get transferCategoryId async => (await (select(
    categories,
  )..where((c) => c.kind.equals('transfer'))).get()).first.id;

  /// The expense category transfer fees are booked under. Created on
  /// first use — existing installs never re-run the seed.
  Future<int> get feeCategoryId async {
    final existing =
        await (select(categories)..where(
              (c) => c.kind.equals('expense') & c.name.equals('Transfer fee'),
            ))
            .get();
    if (existing.isNotEmpty) return existing.first.id;
    // Lazily created outside any transaction (e.g. a screen reads
    // the id directly), so the insert + outbox entry are wrapped
    // in their own transaction here; nested inside a caller's
    // transaction this joins it via a savepoint.
    return transaction(() async {
      final syncId = _newSyncId();
      final id = await into(categories).insert(
        CategoriesCompanion.insert(
          name: 'Transfer fee',
          iconKey: const Value('receipt'),
          colorHex: const Value('#9CA3AF'),
          kind: 'expense',
          syncId: Value(syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('categories', syncId, 'insert');
      return id;
    });
  }

  /// The expense category paylater installment fees/interest are booked
  /// under. Created lazily on first rated/fee installment payment so
  /// 0%-only users never see an unused category.
  Future<int> get paylaterFeeCategoryId async {
    final existing =
        await (select(categories)..where(
              (c) => c.kind.equals('expense') & c.name.equals('Paylater fee'),
            ))
            .get();
    if (existing.isNotEmpty) return existing.first.id;
    return transaction(() async {
      final syncId = _newSyncId();
      final id = await into(categories).insert(
        CategoriesCompanion.insert(
          name: 'Paylater fee',
          iconKey: const Value('receipt'),
          colorHex: const Value('#F97316'),
          kind: 'expense',
          syncId: Value(syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('categories', syncId, 'insert');
      return id;
    });
  }

  /// The income category interest credits are booked under. Created on
  /// first use — existing installs never re-run the seed. Mirrors
  /// [feeCategoryId], except this one is user-visible: it appears in
  /// the category picker once created, which is the point — it is how
  /// interest income gets recorded.
  Future<int> get interestCategoryId async {
    final existing = await (select(
      categories,
    )..where((c) => c.kind.equals('income') & c.name.equals('Interest'))).get();
    if (existing.isNotEmpty) return existing.first.id;
    // Lazily created outside any transaction (e.g. a screen reads
    // the id directly), so the insert + outbox entry are wrapped
    // in their own transaction here; nested inside a caller's
    // transaction this joins it via a savepoint.
    return transaction(() async {
      final syncId = _newSyncId();
      final id = await into(categories).insert(
        CategoriesCompanion.insert(
          name: 'Interest',
          iconKey: const Value('account_balance'),
          colorHex: const Value('#4ADE80'),
          kind: 'income',
          syncId: Value(syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('categories', syncId, 'insert');
      return id;
    });
  }

  Future<List<Transaction>> transferFeeRows(int transferId) => (select(
    transactions,
  )..where((t) => t.transferId.equals(transferId))).get();

  /// Fallback category that transactions, budgets, rules and templates
  /// are reassigned to when their category is deleted, so nothing
  /// silently vanishes from the joined lists. Same hidden-category
  /// pattern as Debt/Adjustment: pickers and Manage Categories filter
  /// by kind 'income'/'expense', so kind 'uncategorized' keeps it out
  /// of sight, while unfiltered maps (Stats, Structure, Budgets) still
  /// resolve it to the name 'Uncategorized'.
  Future<int> get uncategorizedCategoryId async {
    final existing = await (select(
      categories,
    )..where((c) => c.kind.equals('uncategorized'))).get();
    if (existing.isNotEmpty) return existing.first.id;
    // Lazily created outside any transaction (e.g. a screen reads
    // the id directly), so the insert + outbox entry are wrapped
    // in their own transaction here; nested inside a caller's
    // transaction this joins it via a savepoint.
    return transaction(() async {
      final syncId = _newSyncId();
      final id = await into(categories).insert(
        CategoriesCompanion.insert(
          name: 'Uncategorized',
          iconKey: const Value('other'),
          colorHex: const Value('#9CA3AF'),
          kind: 'uncategorized',
          syncId: Value(syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('categories', syncId, 'insert');
      return id;
    });
  }

  /// Signed wallet delta for a debt's creation movement:
  /// lending (receivable) takes money out, borrowing (payable) brings it in.
  int _debtWalletEffect(String direction, int amount) =>
      direction == 'receivable' ? -amount : amount;

  /// Signed wallet delta for a repayment:
  /// being repaid (receivable) brings money in, repaying (payable) takes it out.
  int _debtPaymentEffect(String direction, int amount) =>
      direction == 'receivable' ? amount : -amount;

  /// Note text for a debt-linked transaction.
  String _debtTxNote(
    String direction,
    String person,
    String note, {
    required bool payment,
  }) {
    final base = payment
        ? (direction == 'receivable'
              ? 'Repayment from $person'
              : 'Repayment to $person')
        : (direction == 'receivable'
              ? 'Loan to $person'
              : 'Borrowed from $person');
    return note.isEmpty ? base : '$base · $note';
  }

  /// Hidden "Debt" category used by debt-linked transactions.
  /// Created on demand so it exists on fresh installs and upgrades alike.
  Future<int> get debtCategoryId async {
    final existing = await (select(
      categories,
    )..where((c) => c.kind.equals('debt'))).get();
    if (existing.isNotEmpty) return existing.first.id;
    // Lazily created outside any transaction (e.g. a screen reads
    // the id directly), so the insert + outbox entry are wrapped
    // in their own transaction here; nested inside a caller's
    // transaction this joins it via a savepoint.
    return transaction(() async {
      final syncId = _newSyncId();
      final id = await into(categories).insert(
        CategoriesCompanion.insert(
          name: 'Debt',
          iconKey: const Value('handshake'),
          colorHex: const Value('#F472B6'),
          kind: 'debt',
          syncId: Value(syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('categories', syncId, 'insert');
      return id;
    });
  }

  Future<void> _ensureDebtCategory() async {
    await debtCategoryId;
  }

  /// Hidden "Adjustment" category for balance-adjustment transactions.
  /// Ensured lazily like the Debt category, so no DB migration is needed.
  /// Pickers filter by kind 'income'/'expense', so kind 'adjustment'
  /// keeps it out of sight; stats filter by transaction kind, so the
  /// adjustment still counts as income/expense there.
  Future<int> get adjustmentCategoryId async {
    final existing = await (select(
      categories,
    )..where((c) => c.kind.equals('adjustment'))).get();
    if (existing.isNotEmpty) return existing.first.id;
    // Lazily created outside any transaction (e.g. a screen reads
    // the id directly), so the insert + outbox entry are wrapped
    // in their own transaction here; nested inside a caller's
    // transaction this joins it via a savepoint.
    return transaction(() async {
      final syncId = _newSyncId();
      final id = await into(categories).insert(
        CategoriesCompanion.insert(
          name: 'Adjustment',
          iconKey: const Value('tune'),
          colorHex: const Value('#9CA3AF'),
          kind: 'adjustment',
          syncId: Value(syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('categories', syncId, 'insert');
      return id;
    });
  }

  /// Adjusts a wallet's balance by recording an income/expense transaction
  /// for the difference (dated now, note "Balance adjustment").
  /// Returns the created transaction id, or 0 when there's no difference.
  Future<int> adjustBalanceByTransaction(int walletId, int newBalance) {
    return transaction(() async {
      final w = await (select(
        wallets,
      )..where((e) => e.id.equals(walletId))).getSingleOrNull();
      if (w == null) return 0;
      final diff = newBalance - w.balance;
      if (diff == 0) return 0;
      final catId = await adjustmentCategoryId;
      return addTransaction(
        TransactionsCompanion.insert(
          walletId: walletId,
          categoryId: catId,
          kind: diff > 0 ? 'income' : 'expense',
          amount: diff.abs(),
          note: const Value('Balance adjustment'),
          date: DateTime.now(),
        ),
      );
    });
  }

  /// Sets a wallet's balance to [newBalance] by shifting its initial amount,
  /// leaving the transaction history untouched.
  Future<void> changeWalletInitialAmount(int walletId, int newBalance) {
    return transaction(() async {
      final w = await (select(
        wallets,
      )..where((e) => e.id.equals(walletId))).getSingleOrNull();
      if (w == null) return;
      final diff = newBalance - w.balance;
      if (diff == 0) return;
      await (update(wallets)..where((e) => e.id.equals(walletId))).write(
        WalletsCompanion(
          balance: Value(newBalance),
          initialAmount: Value(w.initialAmount + diff),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('wallets', w.syncId, 'update');
    });
  }


  // -------------------------------- writes -------------------------------

  /// Adjusts a wallet balance atomically (delta may be negative).
  ///
  /// No outbox entry: the balance is derived state, recomputed from
  /// the transaction ledger after a pull (see concept doc section 7).
  /// The transaction rows that cause the change carry their own
  /// entries, so the receiving device re-derives the same balance.
  Future<void> adjustWalletBalance(int walletId, int delta) {
    return customUpdate(
      'UPDATE wallets SET balance = balance + ? WHERE id = ?',
      variables: [Variable.withInt(delta), Variable.withInt(walletId)],
      updates: {wallets},
    );
  }

  /// Records an income/expense and keeps the wallet balance in sync.
  Future<int> addTransaction(TransactionsCompanion entry) {
    return transaction(() async {
      final syncId = _newSyncId();
      final id = await into(transactions).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('transactions', syncId, 'insert');
      final kind = entry.kind.value;
      final amount = entry.amount.value;
      if (kind == 'income') {
        await adjustWalletBalance(entry.walletId.value, amount);
      } else if (kind == 'expense') {
        await adjustWalletBalance(entry.walletId.value, -amount);
      }
      return id;
    });
  }

  /// Distinct past descriptions starting with [query] (case-insensitive),
  /// ranked by use frequency then recency. Backs description autocomplete
  /// in the add-transaction sheet.
  Future<List<String>> suggestDescriptions(
    String query, {
    required String kind,
    int limit = 6,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    // Escape LIKE wildcards so typed %/_ match literally.
    final pattern =
        '${q.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final rows = await customSelect(
      '''
      SELECT note FROM transactions t
      WHERE t.kind = ? AND t.note LIKE ? ESCAPE '\\' AND t.note <> ''
      GROUP BY t.note
      ORDER BY COUNT(*) DESC, MAX(t.date) DESC
      LIMIT ?
      ''',
      variables: [
        Variable.withString(kind),
        Variable.withString(pattern),
        Variable.withInt(limit),
      ],
      readsFrom: {transactions},
    ).get();
    return rows.map((r) => r.read<String>('note')).toList();
  }

  /// Records a wallet-to-wallet transfer and moves the balances.
  /// The row uses the hidden "Transfer" category and kind 'transfer'.
  /// A [fee] above zero is booked as an extra expense on the source
  /// wallet (its own row, linked back via `transferId`) so it shows up
  /// in expenses and is reversed together with the transfer.
  Future<int> addTransfer({
    required int fromWalletId,
    required int toWalletId,
    required int amount,
    String note = '',
    DateTime? date,
    int fee = 0,
    int? planId,
    int? feeCategory,
    String feeNote = 'Transfer fee',
  }) {
    return transaction(() async {
      final catId = await transferCategoryId;
      final when = date ?? DateTime.now();
      final transferSyncId = _newSyncId();
      final id = await into(transactions).insert(
        TransactionsCompanion.insert(
          walletId: fromWalletId,
          categoryId: catId,
          kind: 'transfer',
          amount: amount,
          note: Value(note),
          date: when,
          toWalletId: Value(toWalletId),
          planId: Value(planId),
          syncId: Value(transferSyncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('transactions', transferSyncId, 'insert');
      await adjustWalletBalance(fromWalletId, -amount);
      await adjustWalletBalance(toWalletId, amount);
      if (fee > 0) {
        final feeSyncId = _newSyncId();
        await into(transactions).insert(
          TransactionsCompanion.insert(
            walletId: fromWalletId,
            categoryId: feeCategory ?? await feeCategoryId,
            kind: 'expense',
            amount: fee,
            note: Value(feeNote),
            date: when,
            transferId: Value(id),
            syncId: Value(feeSyncId),
            updatedAt: Value(DateTime.now()),
          ),
        );
        await _enqueueOutbox('transactions', feeSyncId, 'insert');
        await adjustWalletBalance(fromWalletId, -fee);
      }
      return id;
    });
  }

  /// Updates an existing transfer (source/dest wallets, amount, note,
  /// date, and optional fee row), keeping balances and sync outbox exact.
  Future<void> updateTransfer({
    required int id,
    required int fromWalletId,
    required int toWalletId,
    required int amount,
    required String note,
    required DateTime date,
    int fee = 0,
  }) {
    return transaction(() async {
      final old = await (select(
        transactions,
      )..where((e) => e.id.equals(id))).getSingleOrNull();
      if (old == null || old.kind != 'transfer') return;
      final now = DateTime.now();
      await _reverseBalanceEffect(old);
      await (update(transactions)..where((e) => e.id.equals(id))).write(
        TransactionsCompanion(
          walletId: Value(fromWalletId),
          toWalletId: Value(toWalletId),
          amount: Value(amount),
          note: Value(note),
          date: Value(date),
          updatedAt: Value(now),
        ),
      );
      await _enqueueOutbox('transactions', old.syncId, 'update');
      await adjustWalletBalance(fromWalletId, -amount);
      await adjustWalletBalance(toWalletId, amount);

      final existingFees = await transferFeeRows(id);
      if (fee <= 0) {
        for (final f in existingFees) {
          await adjustWalletBalance(f.walletId, f.amount);
          await _deletePhotosForTransaction(f.id);
          await (delete(transactions)..where((e) => e.id.equals(f.id))).go();
          await _enqueueOutbox('transactions', f.syncId, 'delete');
        }
      } else if (existingFees.isNotEmpty) {
        final primary = existingFees.first;
        await adjustWalletBalance(primary.walletId, primary.amount);
        await (update(transactions)..where((e) => e.id.equals(primary.id)))
            .write(
              TransactionsCompanion(
                walletId: Value(fromWalletId),
                amount: Value(fee),
                date: Value(date),
                updatedAt: Value(now),
              ),
            );
        await _enqueueOutbox('transactions', primary.syncId, 'update');
        await adjustWalletBalance(fromWalletId, -fee);
        for (final extra in existingFees.skip(1)) {
          await adjustWalletBalance(extra.walletId, extra.amount);
          await _deletePhotosForTransaction(extra.id);
          await (delete(transactions)..where((e) => e.id.equals(extra.id)))
              .go();
          await _enqueueOutbox('transactions', extra.syncId, 'delete');
        }
      } else {
        final feeSyncId = _newSyncId();
        await into(transactions).insert(
          TransactionsCompanion.insert(
            walletId: fromWalletId,
            categoryId: await feeCategoryId,
            kind: 'expense',
            amount: fee,
            note: const Value('Transfer fee'),
            date: date,
            transferId: Value(id),
            syncId: Value(feeSyncId),
            updatedAt: Value(now),
          ),
        );
        await _enqueueOutbox('transactions', feeSyncId, 'insert');
        await adjustWalletBalance(fromWalletId, -fee);
      }

      if (old.planId != null) {
        await _resyncPlanPaidCount(old.planId!);
      }
    });
  }

  Future<void> _reverseBalanceEffect(Transaction t) async {
    switch (t.kind) {
      case 'income':
        await adjustWalletBalance(t.walletId, -t.amount);
      case 'expense':
        await adjustWalletBalance(t.walletId, t.amount);
      case 'transfer':
        if (t.toWalletId != null) {
          await adjustWalletBalance(t.walletId, t.amount);
          await adjustWalletBalance(t.toWalletId!, -t.amount);
        }
    }
  }

  /// Deletes a transaction, reversing its balance effect. Returns the
  /// installment plan removed alongside it, if any — the caller needs
  /// it to offer undo — or null.
  ///
  /// Plan linkage is part of the ledger, not an afterthought:
  /// - Deleting a plan's purchase expense also deletes the plan, but
  ///   only while nothing has been paid on it. A plan with payments
  ///   throws a [StateError]: its history is real money, and the plan
  ///   card is the designed path to remove it.
  /// - Deleting an installment payment re-derives the plan's paid
  ///   counter from the payments that remain.
  Future<InstallmentPlan?> deleteTransaction(int id) {
    return transaction(() async {
      final t = await (select(
        transactions,
      )..where((e) => e.id.equals(id))).getSingleOrNull();
      if (t == null) return null;
      InstallmentPlan? deletedPlan;
      if (t.planId != null) {
        final plan = await getInstallmentPlan(t.planId!);
        if (plan != null && t.kind == 'expense') {
          if (plan.paidCount > 0) {
            throw StateError(
              'Plan ${plan.id} has ${plan.paidCount} paid installments; '
              'delete the plan instead of its purchase.',
            );
          }
          await (delete(
            installmentPlans,
          )..where((p) => p.id.equals(plan.id))).go();
          await _enqueueOutbox('installment_plans', plan.syncId, 'delete');
          await deleteDeadLettersForSyncId(plan.syncId);
          deletedPlan = plan;
        }
      }
      // A transfer takes its fee expense rows with it, so the source
      // wallet is made whole again.
      if (t.kind == 'transfer') {
        for (final feeRow in await transferFeeRows(id)) {
          await _reverseBalanceEffect(feeRow);
          for (final photo in await (select(
            transactionPhotos,
          )..where((p) => p.transactionId.equals(feeRow.id))).get()) {
            await _enqueueOutbox('transaction_photos', photo.syncId, 'delete');
            await deleteDeadLettersForSyncId(photo.syncId);
          }
          await (delete(
            transactionPhotos,
          )..where((p) => p.transactionId.equals(feeRow.id))).go();
          await (delete(
            transactions,
          )..where((e) => e.id.equals(feeRow.id))).go();
          await _enqueueOutbox('transactions', feeRow.syncId, 'delete');
          await deleteDeadLettersForSyncId(feeRow.syncId);
        }
      }
      await _reverseBalanceEffect(t);
      for (final photo in await (select(
        transactionPhotos,
      )..where((p) => p.transactionId.equals(id))).get()) {
        await _enqueueOutbox('transaction_photos', photo.syncId, 'delete');
        await deleteDeadLettersForSyncId(photo.syncId);
      }
      await (delete(
        transactionPhotos,
      )..where((p) => p.transactionId.equals(id))).go();
      await (delete(transactions)..where((e) => e.id.equals(id))).go();
      await _enqueueOutbox('transactions', t.syncId, 'delete');
      await deleteDeadLettersForSyncId(t.syncId);
      if (t.planId != null && t.kind == 'transfer') {
        await _resyncPlanPaidCount(t.planId!);
      }
      return deletedPlan;
    });
  }

  /// Re-inserts a plan removed alongside its purchase (see
  /// [deleteTransaction]). Backs the "Undo" action after deleting a
  /// plan purchase. The caller restores the plan before its purchase
  /// so the linked rows never point at a missing plan.
  Future<void> restoreInstallmentPlan(InstallmentPlan plan) {
    return transaction(() async {
      await into(installmentPlans).insert(
        plan.toCompanion(false).copyWith(updatedAt: Value(DateTime.now())),
      );
      await clearPushedHash(plan.syncId);
      await _enqueueOutbox('installment_plans', plan.syncId, 'insert');
    });
  }

  /// Re-inserts a previously deleted transaction with its original id,
  /// re-applying its wallet balance effect and photo attachments.
  /// Backs the "Undo" action offered right after a delete. The receipt
  /// files themselves are left on disk by [deleteTransaction], so the
  /// restored photo rows point at valid files again.
  Future<void> restoreTransaction(
    Transaction t,
    List<TransactionPhoto> photos,
  ) {
    return transaction(() async {
      final now = DateTime.now();
      await into(
        transactions,
      ).insert(t.toCompanion(false).copyWith(updatedAt: Value(now)));
      await clearPushedHash(t.syncId);
      await _enqueueOutbox('transactions', t.syncId, 'insert');
      switch (t.kind) {
        case 'income':
          await adjustWalletBalance(t.walletId, t.amount);
        case 'expense':
          await adjustWalletBalance(t.walletId, -t.amount);
        case 'transfer':
          if (t.toWalletId != null) {
            await adjustWalletBalance(t.walletId, -t.amount);
            await adjustWalletBalance(t.toWalletId!, t.amount);
          }
      }
      for (final p in photos) {
        // Fresh rows (new ids): the original photo rows were deleted
        // with the transaction, so the restore re-creates them.
        final photoSyncId = _newSyncId();
        await into(transactionPhotos).insert(
          TransactionPhotosCompanion.insert(
            transactionId: t.id,
            path: p.path,
            syncId: Value(photoSyncId),
            updatedAt: Value(now),
          ),
        );
        await _enqueueOutbox('transaction_photos', photoSyncId, 'insert');
      }
      if (t.planId != null && t.kind == 'transfer') {
        await _resyncPlanPaidCount(t.planId!);
      }
    });
  }

  /// Updates an income/expense record, keeping the wallet balance correct.
  Future<void> updateTransaction({
    required int id,
    required int walletId,
    required int categoryId,
    required String kind,
    required int amount,
    required String note,
    String memo = '',
    required DateTime date,
  }) {
    return transaction(() async {
      final old = await (select(
        transactions,
      )..where((e) => e.id.equals(id))).getSingleOrNull();
      if (old == null) return;
      await _reverseBalanceEffect(old);
      await (update(transactions)..where((e) => e.id.equals(id))).write(
        TransactionsCompanion(
          walletId: Value(walletId),
          categoryId: Value(categoryId),
          kind: Value(kind),
          amount: Value(amount),
          note: Value(note),
          memo: Value(memo),
          date: Value(date),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('transactions', old.syncId, 'update');
      if (kind == 'income') {
        await adjustWalletBalance(walletId, amount);
      } else if (kind == 'expense') {
        await adjustWalletBalance(walletId, -amount);
      }
    });
  }

  Future<void> updateCategory({
    required int id,
    required String name,
    required String iconKey,
    required String colorHex,
  }) {
    return transaction(() async {
      final row = await (select(
        categories,
      )..where((c) => c.id.equals(id))).getSingleOrNull();
      if (row == null) return;
      await (update(categories)..where((c) => c.id.equals(id))).write(
        CategoriesCompanion(
          name: Value(name),
          iconKey: Value(iconKey),
          colorHex: Value(colorHex),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('categories', row.syncId, 'update');
    });
  }

  /// Persists a manual drag-reorder: [orderedIds] is the new top-to-bottom
  /// order of one (kind, top-level) group.
  Future<void> reorderCategories(List<int> orderedIds) {
    return transaction(() async {
      final now = DateTime.now();
      final rows = await (select(
        categories,
      )..where((c) => c.id.isIn(orderedIds))).get();
      final syncIds = {for (final r in rows) r.id: r.syncId};
      for (var i = 0; i < orderedIds.length; i++) {
        await (update(
          categories,
        )..where((c) => c.id.equals(orderedIds[i]))).write(
          CategoriesCompanion(sortOrder: Value(i), updatedAt: Value(now)),
        );
        final syncId = syncIds[orderedIds[i]];
        if (syncId != null) {
          await _enqueueOutbox('categories', syncId, 'update');
        }
      }
    });
  }

  /// Persists a manual wallet order (Arrange Wallets screen).
  Future<void> reorderWallets(List<int> orderedIds) {
    return transaction(() async {
      final now = DateTime.now();
      final rows = await (select(
        wallets,
      )..where((w) => w.id.isIn(orderedIds))).get();
      final syncIds = {for (final r in rows) r.id: r.syncId};
      for (var i = 0; i < orderedIds.length; i++) {
        await (update(wallets)..where((w) => w.id.equals(orderedIds[i]))).write(
          WalletsCompanion(sortOrder: Value(i), updatedAt: Value(now)),
        );
        final syncId = syncIds[orderedIds[i]];
        if (syncId != null) {
          await _enqueueOutbox('wallets', syncId, 'update');
        }
      }
    });
  }

  /// Attaches a photo to a transaction.
  ///
  /// The source file (e.g. the image_picker cache copy) is copied into the
  /// app's documents directory first, because the picker's cache path is
  /// not guaranteed to survive cache clears or app restarts. The stored
  /// path (our copy) is what gets saved in the database; the user's
  /// gallery original is never moved or modified.
  Future<String> addPhoto(int transactionId, String sourcePath) async {
    final docs = await getApplicationDocumentsDirectory();
    final receipts = Directory('${docs.path}/receipts');
    await receipts.create(recursive: true);
    final dot = sourcePath.lastIndexOf('.');
    final ext = (dot >= 0 && dot > sourcePath.lastIndexOf('/'))
        ? sourcePath.substring(dot + 1).toLowerCase()
        : 'jpg';
    final syncId = _newSyncId();
    final dest = '${receipts.path}/${syncId}_$transactionId.$ext';
    final stored = await File(sourcePath).copy(dest);
    try {
      await transaction(() async {
        await into(transactionPhotos).insert(
          TransactionPhotosCompanion.insert(
            transactionId: transactionId,
            path: stored.path,
            syncId: Value(syncId),
            updatedAt: Value(DateTime.now()),
          ),
        );
        await _enqueueOutbox('transaction_photos', syncId, 'insert');
      });
      return stored.path;
    } catch (_) {
      try {
        if (await stored.exists()) await stored.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// Removes a photo attachment. Our stored copy is deleted too; the
  /// user's original (gallery photo / camera roll) is always kept.
  Future<void> deletePhoto(int photoId) async {
    final row = await (select(
      transactionPhotos,
    )..where((p) => p.id.equals(photoId))).getSingleOrNull();
    if (row == null) {
      await (delete(
        transactionPhotos,
      )..where((p) => p.id.equals(photoId))).go();
      return;
    }
    await transaction(() async {
      await (delete(
        transactionPhotos,
      )..where((p) => p.id.equals(photoId))).go();
      await _enqueueOutbox('transaction_photos', row.syncId, 'delete');
      await deleteDeadLettersForSyncId(row.syncId);
    });
    try {
      final docs = await getApplicationDocumentsDirectory();
      final file = File(row.path);
      // Safety: only ever delete files inside our own receipts folder,
      // never the user's originals (covers rows stored before this fix).
      if (file.path.startsWith('${docs.path}/receipts')) {
        if (await file.exists()) await file.delete();
      }
    } catch (_) {
      // A missing file must never block removing the attachment record.
    }
  }

  /// Removes orphaned files inside the receipts folder that are no longer
  /// referenced by any row in `transaction_photos` and are older than [minAge]
  /// (so transient Undo windows and in-flight downloads are untouched).
  Future<int> pruneOrphanReceiptFiles({
    Duration minAge = const Duration(minutes: 10),
    Directory? receiptsDir,
  }) async {
    final Directory dir;
    if (receiptsDir != null) {
      dir = receiptsDir;
    } else {
      final docs = await getApplicationDocumentsDirectory();
      dir = Directory('${docs.path}/receipts');
    }
    if (!await dir.exists()) return 0;
    final rows = await select(transactionPhotos).get();
    final keptPaths = <String>{};
    final keptNames = <String>{};
    for (final r in rows) {
      if (r.path.isEmpty) continue;
      keptPaths.add(r.path);
      keptNames.add(r.path.split('/').last);
    }
    final cutoff = DateTime.now().subtract(minAge);
    var deleted = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.path.split('/').last;
      if (name.endsWith('.tmp') ||
          keptPaths.contains(entity.path) ||
          keptNames.contains(name)) {
        continue;
      }
      try {
        if (minAge > Duration.zero) {
          final modified = await entity.lastModified();
          if (modified.isAfter(cutoff)) continue;
        }
        await entity.delete();
        deleted++;
      } catch (_) {}
    }
    return deleted;
  }

  /// Records the Storage object key of a photo after its bytes are
  /// uploaded (P4 push) — a bookkeeping write, not a user edit: no
  /// outbox entry (the pending insert/update entry already covers
  /// the row; this only fills in the key it uploads under) and no
  /// [updatedAt] change (the row's content did not change, so a
  /// pull must not see it as a newer local edit). Same rule as the
  /// other derived-only writers (adjustWalletBalance,
  /// markInstallmentPaid, updateGoalSaved, setDebtPaid).
  Future<void> setPhotoRemoteKey(int photoId, String key) async {
    await (update(
      transactionPhotos,
    )..where((p) => p.id.equals(photoId))).write(
      TransactionPhotosCompanion(remoteKey: Value(key)),
    );
  }
}
