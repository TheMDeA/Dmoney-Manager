part of 'app_database.dart';

extension AppDatabasePlansRecurring on AppDatabase {
  // ------------------------- installment plans -------------------------

  Future<int> addInstallmentPlan({
    required int walletId,
    required String name,
    required int totalAmount,
    required int installmentAmount,
    required int totalCount,
    DateTime? createdAt,
  }) {
    return transaction(() async {
      final syncId = _newSyncId();
      final id = await into(installmentPlans).insert(
        InstallmentPlansCompanion.insert(
          walletId: walletId,
          name: name,
          totalAmount: totalAmount,
          installmentAmount: installmentAmount,
          totalCount: totalCount,
          createdAt: createdAt == null
              ? const Value.absent()
              : Value(createdAt),
          syncId: Value(syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('installment_plans', syncId, 'insert');
      return id;
    });
  }

  /// Single plan by id, or null. Used by the delete/edit guards, which
  /// need the plan's counters before deciding whether a linked
  /// transaction may change.
  Future<InstallmentPlan?> getInstallmentPlan(int id) => (select(
    installmentPlans,
  )..where((p) => p.id.equals(id))).getSingleOrNull();

/// Recomputes every derived value from the ledger (concept §7),
/// run after every pull and by the P5 first-run flow. The
/// recompute mirrors the incremental maintainers exactly — see
/// the notes inline — so a pulled ledger always lands on the
/// same balances the local helpers would have maintained.
///
/// Like the other derived writers ([updateGoalSaved],
/// [markInstallmentPaid], [setDebtPaid], [adjustWalletBalance])
/// this writes only the derived columns: no `updatedAt`, no
/// outbox entry — derived state never syncs as a value.
///
/// One deliberate correction over the maintainers: deleting a
/// debt payment whose linked transaction was already deleted
/// directly reverses the wallet effect twice (see
/// [deleteDebtPayment]); the recompute is final-state based, so
/// it lands on the correct balance and heals that drift.
Future<DerivedReconcileResult> reconcileDerivedState() {
  return transaction(() async {
    final allWallets = await select(wallets).get();
    final allTxs = await select(transactions).get();
    final allDebts = await select(debts).get();
    final allPayments = await select(debtPayments).get();
    final allGoals = await select(goals).get();
    final allDeposits = await select(goalDeposits).get();
    final allPlans = await select(installmentPlans).get();

    // --- wallets.balance ---
    // The ledger fold mirrors the incremental maintainers:
    // addTransaction / addTransfer / deleteTransaction (+ undo)
    // and processDueRecurringTransactions move the balance by
    // the same signed amounts. A transfer only moves money when
    // it has a destination (see _reverseBalanceEffect) — a
    // transfer row with a null toWalletId has no balance effect.
    final delta = <int, int>{};
    void addDelta(int? walletId, int amount) {
      if (walletId == null) return;
      delta[walletId] = (delta[walletId] ?? 0) + amount;
    }

    for (final t in allTxs) {
      switch (t.kind) {
        case 'income':
          addDelta(t.walletId, t.amount);
        case 'expense':
          addDelta(t.walletId, -t.amount);
        case 'transfer':
          if (t.toWalletId != null) {
            addDelta(t.walletId, -t.amount);
            addDelta(t.toWalletId, t.amount);
          }
      }
    }
    // Debts and repayments with no history entry still move the
    // wallet: createDebt / recordDebtPayment adjust the balance
    // directly when recordAsTransaction is false. Because updateDebt
    // can toggle recordAsTransaction after payments already exist,
    // check whether a linked transaction actually exists in allTxs
    // rather than relying on the current flag — counting both would
    // double the movement, and skipping an unrecorded payment would
    // drop it.
    final debtsWithCreationTx = <int>{};
    final paymentsWithTx = <int>{};
    for (final t in allTxs) {
      if (t.debtId != null && t.debtPaymentId == null) {
        debtsWithCreationTx.add(t.debtId!);
      }
      if (t.debtPaymentId != null) {
        paymentsWithTx.add(t.debtPaymentId!);
      }
    }
    final debtById = {for (final d in allDebts) d.id: d};
    for (final d in allDebts) {
      if (d.walletId != null && !debtsWithCreationTx.contains(d.id)) {
        addDelta(d.walletId, _debtWalletEffect(d.direction, d.amount));
      }
    }
    for (final p in allPayments) {
      final d = debtById[p.debtId];
      if (p.walletId != null && d != null && !paymentsWithTx.contains(p.id)) {
        addDelta(p.walletId, _debtPaymentEffect(d.direction, p.amount));
      }
    }
    var walletsChanged = 0;
    for (final w in allWallets) {
      final computed = w.initialAmount + (delta[w.id] ?? 0);
      if (computed != w.balance) {
        await (update(wallets)..where((x) => x.id.equals(w.id))).write(
          WalletsCompanion(balance: Value(computed)),
        );
        walletsChanged++;
      }
    }

    // --- installment_plans.paidCount ---
    // Same re-derivation as [_resyncPlanPaidCount]: the recorded
    // installment-payment transfers, capped at totalCount.
    final paymentCounts = <int, int>{};
    for (final t in allTxs) {
      if (t.planId != null && t.kind == 'transfer') {
        paymentCounts[t.planId!] = (paymentCounts[t.planId!] ?? 0) + 1;
      }
    }
    var plansChanged = 0;
    for (final p in allPlans) {
      final computed = (paymentCounts[p.id] ?? 0).clamp(0, p.totalCount);
      if (computed != p.paidCount) {
        await (update(
          installmentPlans,
        )..where((x) => x.id.equals(p.id))).write(
          InstallmentPlansCompanion(paidCount: Value(computed)),
        );
        plansChanged++;
      }
    }

    // --- goals.saved ---
    // Sum of the goal_deposits rows (withdrawals are negative),
    // the same total updateGoalSaved maintains incrementally.
    final savedByGoal = <int, int>{};
    for (final d in allDeposits) {
      savedByGoal[d.goalId] = (savedByGoal[d.goalId] ?? 0) + d.amount;
    }
    var goalsChanged = 0;
    for (final g in allGoals) {
      final computed = savedByGoal[g.id] ?? 0;
      if (computed != g.saved) {
        await (update(goals)..where((x) => x.id.equals(g.id))).write(
          GoalsCompanion(saved: Value(computed)),
        );
        goalsChanged++;
      }
    }

    // --- debts.isPaid ---
    // Paid in full when the payments cover the amount — the same
    // rule recordDebtPayment / updateDebt / deleteDebtPayment use.
    final paidByDebt = <int, int>{};
    for (final p in allPayments) {
      paidByDebt[p.debtId] = (paidByDebt[p.debtId] ?? 0) + p.amount;
    }
    var debtsChanged = 0;
    for (final d in allDebts) {
      final paidInFull = (paidByDebt[d.id] ?? 0) >= d.amount;
      if (paidInFull && !d.isPaid) {
        await (update(debts)..where((x) => x.id.equals(d.id))).write(
          const DebtsCompanion(isPaid: Value(true)),
        );
        debtsChanged++;
      }
    }

    return (
      walletsChanged: walletsChanged,
      plansChanged: plansChanged,
      goalsChanged: goalsChanged,
      debtsChanged: debtsChanged,
    );
  });
}

  /// Re-derives a plan's paid counter from its recorded installment
  /// payments (plan-linked transfers), capped at [totalCount]. The
  /// counter is the count of payments, so deleting or restoring a
  /// payment must move it — a blind +/-1 would drift when undos
  /// interleave with other deletes.
  /// No outbox entry: paidCount is derived state, re-derived from
  /// the recorded installment-payment transfers after a pull (see
  /// concept doc section 7). The payment rows carry their own entries.
  Future<void> _resyncPlanPaidCount(int planId) async {
    final plan = await getInstallmentPlan(planId);
    if (plan == null) return;
    final payments =
        await (select(transactions)
              ..where((t) => t.planId.equals(planId))
              ..where((t) => t.kind.equals('transfer')))
            .get();
    final count = payments.length.clamp(0, plan.totalCount);
    if (count != plan.paidCount) {
      await (update(installmentPlans)..where((p) => p.id.equals(planId))).write(
        InstallmentPlansCompanion(paidCount: Value(count)),
      );
    }
  }

  /// Advances a plan by one paid installment, capped at [totalCount].
  /// No-op for unknown or already-complete plans.
  ///
  /// No outbox entry: paidCount is derived (see [_resyncPlanPaidCount]).
  /// The installment-payment transfer that triggers this call carries
  /// the change; the receiving device re-derives the counter.
  Future<void> markInstallmentPaid(int id) async {
    final plan = await (select(
      installmentPlans,
    )..where((p) => p.id.equals(id))).getSingleOrNull();
    if (plan == null || plan.paidCount >= plan.totalCount) return;
    await (update(installmentPlans)..where((p) => p.id.equals(id))).write(
      InstallmentPlansCompanion(paidCount: Value(plan.paidCount + 1)),
    );
  }

  /// Creates a plan together with its purchase expense, atomically.
  /// The expense is what makes the plan visible to every money figure:
  /// it pushes the paylater wallet negative by the plan total, so
  /// outstanding, limit used and amount owed all track the plan, and
  /// each installment payment then pays that balance down. Returns the
  /// plan id.
  Future<int> addPlanWithPurchase({
    required int walletId,
    required String name,
    required int totalAmount,
    required int installmentAmount,
    required int totalCount,
    required int categoryId,
    DateTime? createdAt,
  }) {
    return transaction(() async {
      final now = DateTime.now();
      final planDate = createdAt ?? now;
      final planSyncId = _newSyncId();
      final planId = await into(installmentPlans).insert(
        InstallmentPlansCompanion.insert(
          walletId: walletId,
          name: name,
          totalAmount: totalAmount,
          installmentAmount: installmentAmount,
          totalCount: totalCount,
          createdAt: Value(planDate),
          syncId: Value(planSyncId),
          updatedAt: Value(now),
        ),
      );
      await _enqueueOutbox('installment_plans', planSyncId, 'insert');
      final txSyncId = _newSyncId();
      await into(transactions).insert(
        TransactionsCompanion.insert(
          walletId: walletId,
          categoryId: categoryId,
          kind: 'expense',
          amount: totalAmount,
          note: Value(name),
          date: planDate,
          planId: Value(planId),
          syncId: Value(txSyncId),
          updatedAt: Value(now),
        ),
      );
      await _enqueueOutbox('transactions', txSyncId, 'insert');
      await adjustWalletBalance(walletId, -totalAmount);
      return planId;
    });
  }

  /// Links an already-saved transaction (an auto-plan's expense) to its
  /// plan. Bare update so it joins the caller's transaction.
  Future<void> setTransactionPlan(int transactionId, int planId) {
    return transaction(() async {
      final row = await (select(
        transactions,
      )..where((t) => t.id.equals(transactionId))).getSingleOrNull();
      if (row == null) return;
      await (update(
        transactions,
      )..where((t) => t.id.equals(transactionId))).write(
        TransactionsCompanion(
          planId: Value(planId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('transactions', row.syncId, 'update');
    });
  }

  /// Every transaction belonging to a plan: its purchase expense plus
  /// its installment payments, newest first.
  Future<List<Transaction>> planTransactions(int planId) =>
      (select(transactions)
            ..where((t) => t.planId.equals(planId))
            ..orderBy([(t) => OrderingTerm.desc(t.date)]))
          .get();

  /// Plan id → category id of its purchase expense row. Backs the
  /// Dart-fold sites that attribute an installment payment to the
  /// purchase's category (see `spendingCategoryOf`). A plan whose
  /// purchase is gone simply has no entry; callers fall back to the
  /// transfer row's own category.
  Future<Map<int, int>> planPurchaseCategories() async {
    final rows =
        await (selectOnly(transactions)
              ..addColumns([transactions.planId, transactions.categoryId])
              ..where(
                transactions.planId.isNotNull() &
                    transactions.kind.equals('expense'),
              ))
            .get();
    final map = <int, int>{};
    for (final row in rows) {
      final planId = row.read(transactions.planId);
      final categoryId = row.read(transactions.categoryId);
      if (planId != null && categoryId != null) map[planId] = categoryId;
    }
    return map;
  }

  /// Live version of [planTransactions] with wallet/category details,
  /// for the plan history sheet.
  Stream<List<TransactionWithDetails>> watchPlanTransactions(int planId) {
    final q = _joinedTransactions()..where(transactions.planId.equals(planId));
    return q.watch().map(_toDetails);
  }

  /// Deletes a plan and every transaction linked to it — its purchase
  /// expense and its installment payments — each through the normal
  /// delete path, so all wallet balances are restored and the wallet
  /// returns to its pre-plan state.
  Future<void> deleteInstallmentPlan(int id) {
    return transaction(() async {
      final plan = await getInstallmentPlan(id);
      if (plan == null) return;
      final linked = await planTransactions(id);
      // The plan row goes first: deleting its purchase through the
      // normal path would otherwise refuse while payments exist.
      await (delete(installmentPlans)..where((p) => p.id.equals(id))).go();
      await _enqueueOutbox('installment_plans', plan.syncId, 'delete');
      for (final t in linked) {
        await deleteTransaction(t.id);
      }
    });
  }

  /// Edits a plan's terms in place. When the total changes, the new
  /// amount is written through to the plan's linked purchase expense
  /// via [updateTransaction] — reversing the old expense and applying
  /// the new one — so the plan and the wallet balance never disagree
  /// about what was bought. A plan with no linked purchase expense
  /// cannot have its total changed: that throws a [StateError]
  /// rather than letting the plan drift from the ledger. The
  /// purchase's date follows [createdAt]'s day (keeping its own
  /// time), so the expense and the plan's schedule anchor keep
  /// describing the same purchase. [paidCount] is written only when
  /// provided — it exists for repairing the counter from the
  /// recorded payments, never for normal edits.
  Future<void> editInstallmentPlan({
    required int planId,
    required String name,
    required int totalAmount,
    required int installmentAmount,
    required int totalCount,
    required DateTime createdAt,
    int? paidCount,
    int? walletId,
  }) {
    return transaction(() async {
      final plan = await (select(
        installmentPlans,
      )..where((p) => p.id.equals(planId))).getSingleOrNull();
      if (plan == null) return;
      // The edit sheet guards these too, but the DB layer must not
      // persist a counter state the helpers can't represent.
      if (totalCount < plan.paidCount) {
        throw ArgumentError(
          'totalCount $totalCount is below paidCount ${plan.paidCount}',
        );
      }
      if (paidCount != null && paidCount > totalCount) {
        throw ArgumentError(
          'paidCount $paidCount exceeds totalCount $totalCount',
        );
      }
      Transaction? purchase;
      for (final t in await planTransactions(planId)) {
        if (t.kind == 'expense') {
          purchase = t;
          break;
        }
      }
      final dayChanged =
          createdAt.year != plan.createdAt.year ||
          createdAt.month != plan.createdAt.month ||
          createdAt.day != plan.createdAt.day;
      if (purchase != null && (totalAmount != plan.totalAmount || dayChanged)) {
        await updateTransaction(
          id: purchase.id,
          walletId: purchase.walletId,
          categoryId: purchase.categoryId,
          kind: purchase.kind,
          amount: totalAmount,
          note: purchase.note,
          memo: purchase.memo,
          date: dayChanged
              ? DateTime(
                  createdAt.year,
                  createdAt.month,
                  createdAt.day,
                  purchase.date.hour,
                  purchase.date.minute,
                )
              : purchase.date,
        );
      } else if (totalAmount != plan.totalAmount) {
        throw StateError(
          'Plan $planId has no linked purchase; its total cannot change.',
        );
      }
      await (update(installmentPlans)..where((p) => p.id.equals(planId))).write(
        InstallmentPlansCompanion(
          name: Value(name),
          totalAmount: Value(totalAmount),
          installmentAmount: Value(installmentAmount),
          totalCount: Value(totalCount),
          createdAt: Value(createdAt),
          paidCount: paidCount == null
              ? const Value.absent()
              : Value(paidCount),
          walletId: walletId == null ? const Value.absent() : Value(walletId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('installment_plans', plan.syncId, 'update');
    });
  }

  Stream<List<InstallmentPlan>> watchInstallmentPlans() => (select(
    installmentPlans,
  )..orderBy([(p) => OrderingTerm.desc(p.createdAt)])).watch();

  /// Plans on one wallet, for the due card's pay action (fresh read at
  /// tap time, not the dashboard's stream snapshot).
  Future<List<InstallmentPlan>> plansForWallet(int walletId) => (select(
    installmentPlans,
  )..where((p) => p.walletId.equals(walletId))).get();


  // ------------------------- recurring transactions ----------------------

  Stream<List<RecurringTransaction>> watchRecurringTransactions() => (select(
    recurringTransactions,
  )..orderBy([(r) => OrderingTerm.asc(r.nextDue)])).watch();

  Future<int> addRecurringTransaction(RecurringTransactionsCompanion entry) {
    return transaction(() async {
      final syncId = _companionSyncId(entry.syncId);
      final id = await into(recurringTransactions).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('recurring_transactions', syncId, 'insert');
      return id;
    });
  }

  Future<void> updateRecurringTransaction(
    int id,
    RecurringTransactionsCompanion entry,
  ) {
    return transaction(() async {
      final row = await (select(
        recurringTransactions,
      )..where((r) => r.id.equals(id))).getSingleOrNull();
      if (row == null) return;
      await (update(recurringTransactions)..where((r) => r.id.equals(id)))
          .write(entry.copyWith(updatedAt: Value(DateTime.now())));
      await _enqueueOutbox('recurring_transactions', row.syncId, 'update');
    });
  }

  Future<void> deleteRecurringTransaction(int id) async {
    final row = await (select(
      recurringTransactions,
    )..where((r) => r.id.equals(id))).getSingleOrNull();
    if (row == null) return;
    await transaction(() async {
      await (delete(recurringTransactions)..where((r) => r.id.equals(id))).go();
      await _enqueueOutbox('recurring_transactions', row.syncId, 'delete');
    });
  }

  Future<void> setRecurringActive(int id, bool active) {
    return transaction(() async {
      final row = await (select(
        recurringTransactions,
      )..where((r) => r.id.equals(id))).getSingleOrNull();
      if (row == null) return;
      await (update(
        recurringTransactions,
      )..where((r) => r.id.equals(id))).write(
        RecurringTransactionsCompanion(
          active: Value(active),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('recurring_transactions', row.syncId, 'update');
    });
  }

  /// Materializes every due occurrence of active recurring rules as real
  /// transactions (linked via transactions.recurringId) and advances each
  /// rule's nextDue. Returns the number of generated transactions.
  /// Called on app start; safe to call repeatedly.
  ///
  /// Each rule runs in its own transaction: one broken rule (e.g. pointing
  /// at a wallet that no longer exists) is logged and skipped — it used to
  /// abort the shared transaction, silently blocking every other rule on
  /// every launch. A failed rule keeps its nextDue, so it is retried (and
  /// re-logged) on the next launch.
  Future<int> processDueRecurringTransactions() async {
    final now = DateTime.now();
    final rules =
        await (select(recurringTransactions)
              ..where((r) => r.active.equals(true))
              ..where((r) => r.nextDue.isSmallerOrEqualValue(now)))
            .get();
    var generated = 0;
    for (final rule in rules) {
      try {
        // Paylater income gate (defense in depth): an income rule on a
        // paylater wallet must never post — the same rule as
        // isIncomeToPaylaterBlocked, inlined here because paylater.dart
        // imports this file. A pre-existing bad rule is left alone:
        // it generates nothing and keeps its nextDue, so it is retried
        // (and re-logged) next launch instead of silently dropping
        // occurrences or blocking the batch.
        final wallet = await getWalletById(rule.walletId);
        if (wallet == null) {
          debugPrint(
            'processDueRecurringTransactions: rule ${rule.id} skipped: '
            'wallet ${rule.walletId} no longer exists',
          );
          continue;
        }
        if (rule.kind == 'income' && wallet.kind == 'paylater') {
          debugPrint(
            'processDueRecurringTransactions: rule ${rule.id} skipped: '
            'income to a paylater wallet is not allowed',
          );
          continue;
        }
        generated += await transaction(() async {
          var due = rule.nextDue;
          final anchorDay = due.day;
          var count = 0;
          var guard = 0;
          // Catch up on missed occurrences (guarded against runaway rules).
          while (!due.isAfter(now) &&
              (rule.endDate == null || !due.isAfter(rule.endDate!)) &&
              guard < 36) {
            final txSyncId = _newSyncId();
            await into(transactions).insert(
              TransactionsCompanion.insert(
                walletId: rule.walletId,
                categoryId: rule.categoryId,
                kind: rule.kind,
                amount: rule.amount,
                note: Value(rule.note),
                date: due,
                recurringId: Value(rule.id),
                syncId: Value(txSyncId),
                updatedAt: Value(DateTime.now()),
              ),
            );
            await _enqueueOutbox('transactions', txSyncId, 'insert');
            await adjustWalletBalance(
              rule.walletId,
              rule.kind == 'income' ? rule.amount : -rule.amount,
            );
            count++;
            due = _advanceRecurring(due, rule.frequency, anchorDay: anchorDay);
            guard++;
          }
          final expired = rule.endDate != null && due.isAfter(rule.endDate!);
          if (count > 0 || expired) {
            await (update(
              recurringTransactions,
            )..where((r) => r.id.equals(rule.id))).write(
              RecurringTransactionsCompanion(
                nextDue: Value(due),
                active: expired ? const Value(false) : const Value.absent(),
                updatedAt: Value(DateTime.now()),
              ),
            );
            // next_due syncs as a value (last-write-wins, see
            // 0001_init.sql) — never recomputed, or a stale device
            // would double-post an occurrence. P5 must pull before
            // generation runs on launch.
            await _enqueueOutbox('recurring_transactions', rule.syncId, 'update');
          }
          return count;
        });
      } catch (e, st) {
        debugPrint(
          'processDueRecurringTransactions: rule ${rule.id} failed: $e\n$st',
        );
      }
    }
    return generated;
  }

  DateTime _advanceRecurring(
    DateTime d,
    String frequency, {
    int? anchorDay,
  }) => advanceRecurringDate(d, frequency, anchorDay: anchorDay);

  // ------------------------- transaction templates -----------------------

  Stream<List<TransactionTemplate>> watchTransactionTemplates() =>
      (select(transactionTemplates)..orderBy([
            (t) => OrderingTerm.desc(t.useCount),
            (t) => OrderingTerm.asc(t.name),
          ]))
          .watch();

  Future<int> addTransactionTemplate(TransactionTemplatesCompanion entry) {
    return transaction(() async {
      final syncId = _companionSyncId(entry.syncId);
      final id = await into(transactionTemplates).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('transaction_templates', syncId, 'insert');
      return id;
    });
  }

  Future<void> deleteTransactionTemplate(int id) async {
    final row = await (select(
      transactionTemplates,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return;
    await transaction(() async {
      await (delete(transactionTemplates)..where((t) => t.id.equals(id))).go();
      await _enqueueOutbox('transaction_templates', row.syncId, 'delete');
    });
  }

  /// The server stores use_count and syncs it last-write-wins (see
  /// 0001_init.sql) — it may undercount slightly when two devices use
  /// the same template between syncs. Cosmetic only, but it is a real
  /// column change, so it gets an outbox entry like any other update.
  Future<void> bumpTemplateUse(int id) async {
    final row = await (select(
      transactionTemplates,
    )..where((t) => t.id.equals(id))).getSingle();
    await transaction(() async {
      await (update(transactionTemplates)..where((t) => t.id.equals(id))).write(
        TransactionTemplatesCompanion(
          useCount: Value(row.useCount + 1),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('transaction_templates', row.syncId, 'update');
    });
  }

  // ------------------------- keyword learning -------------------------
  // Smart category suggestions: all learning happens on-device in the
  // category_keywords table. Callers tokenize the note themselves.

  /// Records that [tokens] were saved with [categoryId].
  Future<void> learnKeywords(Set<String> tokens, int categoryId) =>
      _bumpKeywords(tokens, categoryId, 1);

  /// Removes one learning record per token (floored at zero).
  Future<void> unlearnKeywords(Set<String> tokens, int categoryId) =>
      _bumpKeywords(tokens, categoryId, -1);

  Future<void> _bumpKeywords(Set<String> tokens, int categoryId, int by) async {
    if (tokens.isEmpty) return;
    await transaction(() async {
      for (final token in tokens) {
        await _bumpKeywordRaw(token, categoryId, by);
      }
    });
  }

  /// Bulk-learns accumulated keyword → category → count in one transaction
  /// (used by the one-time history backfill).
  Future<void> learnKeywordCounts(Map<String, Map<int, int>> counts) async {
    await transaction(() async {
      for (final e in counts.entries) {
        for (final ce in e.value.entries) {
          await _bumpKeywordRaw(e.key, ce.key, ce.value);
        }
      }
    });
  }

  /// Single UPDATE-or-INSERT; callers own the transaction. The row's
  /// deterministic sync id (see [_keywordSyncId]) is computed from
  /// its category, so two devices learning the same keyword agree.
  Future<void> _bumpKeywordRaw(String token, int categoryId, int by) async {
    final now = DateTime.now();
    final existing =
        await (select(categoryKeywords)
              ..where((k) => k.keyword.equals(token))
              ..where((k) => k.categoryId.equals(categoryId)))
            .getSingleOrNull();
    if (existing != null) {
      await customUpdate(
        by >= 0
            ? 'UPDATE category_keywords SET hits = hits + ?, '
                  'updated_at = ? WHERE keyword = ? AND category_id = ?'
            : 'UPDATE category_keywords SET hits = MAX(hits + ?, 0), '
                  'updated_at = ? WHERE keyword = ? AND category_id = ?',
        variables: [
          Variable.withInt(by),
          Variable.withDateTime(now),
          Variable.withString(token),
          Variable.withInt(categoryId),
        ],
        updates: {categoryKeywords},
      );
      await _enqueueOutbox('category_keywords', existing.syncId, 'update');
      return;
    }
    if (by <= 0) return;
    final category = await (select(
      categories,
    )..where((c) => c.id.equals(categoryId))).getSingleOrNull();
    final syncId = category == null
        ? _newSyncId()
        : _keywordSyncId(token, category.syncId);
    await into(categoryKeywords).insert(
      CategoryKeywordsCompanion.insert(
        keyword: token,
        categoryId: categoryId,
        hits: Value(by),
        syncId: Value(syncId),
        updatedAt: Value(now),
      ),
    );
    await _enqueueOutbox('category_keywords', syncId, 'insert');
  }

  /// keyword → {categoryId → hits} for the given tokens.
  Future<Map<String, Map<int, int>>> keywordHits(Set<String> tokens) async {
    final map = <String, Map<int, int>>{};
    if (tokens.isEmpty) return map;
    final rows = await (select(
      categoryKeywords,
    )..where((k) => k.keyword.isIn(tokens))).get();
    for (final r in rows) {
      map.putIfAbsent(r.keyword, () => {})[r.categoryId] = r.hits;
    }
    return map;
  }

  /// Transactions eligible for learning: income/expense, excluding
  /// transfers and debt-linked entries. (Empty notes are skipped by the
  /// tokenizer during backfill.)
  Future<List<Transaction>> learnableTransactions() =>
      (select(transactions)
            ..where((t) => t.kind.isIn(['income', 'expense']))
            ..where((t) => t.debtId.isNull())
            ..where((t) => t.debtPaymentId.isNull()))
          .get();

  Future<List<Category>> allCategories() => select(categories).get();
}
