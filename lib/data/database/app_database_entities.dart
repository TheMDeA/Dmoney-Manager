part of 'app_database.dart';

extension AppDatabaseEntities on AppDatabase {
  Future<int> addWallet(WalletsCompanion entry) {
    return transaction(() async {
      final syncId = _companionSyncId(entry.syncId);
      final id = await into(wallets).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('wallets', syncId, 'insert');
      return id;
    });
  }

  /// Creates a wallet with its opening balance recorded as the initial amount.
  /// New wallets append at the end of the manual order.
  Future<int> createWallet({
    required int accountId,
    required String name,
    required String kind,
    int initialAmount = 0,
    String colorHex = '#C6FF4A',
    String? logoTemplate,
    int? creditLimit,
    int? statementDay,
    int? dueDay,
    double? interestRateMonthly,
    double? interestRateAnnual,
  }) async {
    // Append after the current max so a fresh wallet never collides with
    // an existing manual order (default 0 would tie with the first card).
    final maxOrder =
        await (selectOnly(wallets)..addColumns([wallets.sortOrder.max()]))
            .map((r) => r.read(wallets.sortOrder.max()))
            .getSingleOrNull();
    final syncId = _newSyncId();
    return transaction(() async {
      final id = await into(wallets).insert(
        WalletsCompanion.insert(
          accountId: accountId,
          name: name,
          kind: kind,
          balance: Value(initialAmount),
          initialAmount: Value(initialAmount),
          colorHex: Value(colorHex),
          logoTemplate: Value(logoTemplate),
          sortOrder: Value((maxOrder ?? -1) + 1),
          creditLimit: Value(creditLimit),
          statementDay: Value(statementDay),
          dueDay: Value(dueDay),
          interestRateMonthly: Value(interestRateMonthly),
          interestRateAnnual: Value(interestRateAnnual),
          syncId: Value(syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('wallets', syncId, 'insert');
      return id;
    });
  }

  Future<void> updateWallet({
    required int id,
    required String name,
    required String kind,
    String? colorHex,
    String? logoTemplate,
    // Absent means "don't touch"; an explicit Value(null) clears the field.
    // The wallet form always passes all five, so edits there are exact.
    Value<int?> creditLimit = const Value.absent(),
    Value<int?> statementDay = const Value.absent(),
    Value<int?> dueDay = const Value.absent(),
    Value<double?> interestRateMonthly = const Value.absent(),
    Value<double?> interestRateAnnual = const Value.absent(),
  }) {
    return transaction(() async {
      final row = await (select(
        wallets,
      )..where((w) => w.id.equals(id))).getSingleOrNull();
      if (row == null) return;
      await (update(wallets)..where((w) => w.id.equals(id))).write(
        WalletsCompanion(
          name: Value(name),
          kind: Value(kind),
          colorHex: colorHex == null ? const Value.absent() : Value(colorHex),
          // The form sheet always knows the current template, so a null
          // here genuinely means "no template" and is written as such.
          logoTemplate: Value(logoTemplate),
          creditLimit: creditLimit,
          statementDay: statementDay,
          dueDay: dueDay,
          interestRateMonthly: interestRateMonthly,
          interestRateAnnual: interestRateAnnual,
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('wallets', row.syncId, 'update');
    });
  }


  /// Deletes a wallet. Returns false when it still has transactions —
  /// those must be moved or deleted first — or when it still has
  /// installment plans, recurring rules, templates, or debts. Foreign
  /// keys are unenforced at runtime, so deleting a wallet with any of
  /// those would strand them: a recurring rule would keep posting
  /// transactions that no wallet list can show.
  Future<bool> deleteWallet(int id) {
    return transaction(() async {
      final wallet = await getWalletById(id);
      final hasTx = (await (select(transactions)
                ..where(
                  (t) => t.walletId.equals(id) | t.toWalletId.equalsNullable(id),
                )
                ..limit(1))
              .get())
          .isNotEmpty;
      if (hasTx) return false;
      final hasPlans = (await (select(installmentPlans)
                ..where((p) => p.walletId.equals(id))
                ..limit(1))
              .get())
          .isNotEmpty;
      if (hasPlans) return false;
      final hasRules = (await (select(recurringTransactions)
                ..where((r) => r.walletId.equals(id))
                ..limit(1))
              .get())
          .isNotEmpty;
      if (hasRules) return false;
      final hasTemplates = (await (select(transactionTemplates)
                ..where((t) => t.walletId.equals(id))
                ..limit(1))
              .get())
          .isNotEmpty;
      if (hasTemplates) return false;
      final hasDebts = (await (select(debts)
                ..where((d) => d.walletId.equals(id))
                ..limit(1))
              .get())
          .isNotEmpty;
      if (hasDebts) return false;
      final hasDebtPayments = (await (select(debtPayments)
                ..where((p) => p.walletId.equals(id))
                ..limit(1))
              .get())
          .isNotEmpty;
      if (hasDebtPayments) return false;
      await (delete(wallets)..where((w) => w.id.equals(id))).go();
      if (wallet != null) {
        await _enqueueOutbox('wallets', wallet.syncId, 'delete');
      }
      return true;
    });
  }

  Future<int> addAccount(AccountsCompanion entry) {
    return transaction(() async {
      final syncId = _companionSyncId(entry.syncId);
      final id = await into(accounts).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('accounts', syncId, 'insert');
      return id;
    });
  }

  Future<void> renameAccount(int id, String name) {
    return transaction(() async {
      final row = await (select(
        accounts,
      )..where((a) => a.id.equals(id))).getSingleOrNull();
      if (row == null) return;
      await (update(accounts)..where((a) => a.id.equals(id))).write(
        AccountsCompanion(name: Value(name), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('accounts', row.syncId, 'update');
    });
  }

  Future<void> setAccountColor(int id, String colorHex) {
    return transaction(() async {
      final row = await (select(
        accounts,
      )..where((a) => a.id.equals(id))).getSingleOrNull();
      if (row == null) return;
      await (update(accounts)..where((a) => a.id.equals(id))).write(
        AccountsCompanion(
          colorHex: Value(colorHex),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('accounts', row.syncId, 'update');
    });
  }

  /// Moves [walletIds] into [accountId].
  Future<void> moveWalletsToAccount(List<int> walletIds, int accountId) {
    return transaction(() async {
      final moving = await (select(
        wallets,
      )..where((w) => w.id.isIn(walletIds))).get();
      await (update(wallets)..where((w) => w.id.isIn(walletIds))).write(
        WalletsCompanion(
          accountId: Value(accountId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      for (final w in moving) {
        await _enqueueOutbox('wallets', w.syncId, 'update');
      }
    });
  }

  /// Deletes an account after reassigning its wallets to [moveWalletsToId].
  /// Wallets are never orphaned; callers must refuse the last account.
  Future<void> deleteAccount(int id, int moveWalletsToId) =>
      transaction(() async {
        final account = await (select(
          accounts,
        )..where((a) => a.id.equals(id))).getSingleOrNull();
        final moving = await (select(
          wallets,
        )..where((w) => w.accountId.equals(id))).get();
        await (update(wallets)..where((w) => w.accountId.equals(id))).write(
          WalletsCompanion(
            accountId: Value(moveWalletsToId),
            updatedAt: Value(DateTime.now()),
          ),
        );
        for (final w in moving) {
          await _enqueueOutbox('wallets', w.syncId, 'update');
        }
        await (delete(accounts)..where((a) => a.id.equals(id))).go();
        if (account != null) {
          await _enqueueOutbox('accounts', account.syncId, 'delete');
        }
      });

  Future<int> addCategory(CategoriesCompanion entry) {
    return transaction(() async {
      final syncId = _companionSyncId(entry.syncId);
      final id = await into(categories).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('categories', syncId, 'insert');
      return id;
    });
  }

  /// Deletes a category and its subcategories. Every row that pointed
  /// at them — transactions, budgets, recurring rules, templates — is
  /// reassigned to the 'Uncategorized' fallback first, so the delete
  /// can never orphan history out of the joined lists (the old code
  /// deleted the rows and left orphans that inner joins dropped
  /// silently). Learned keyword rows for the deleted categories are
  /// dropped: they are derived data, and suggesting a dead category
  /// would be worse than relearning. The fallback itself is immortal:
  /// deleting it is a no-op, since reassigning to it and then deleting
  /// it would orphan everything again.
  Future<void> deleteCategory(int id) {
    return transaction(() async {
      final fallbackId = await uncategorizedCategoryId;
      if (id == fallbackId) return;
      final subIds = await (select(
        categories,
      )..where((c) => c.parentId.equals(id))).map((c) => c.id).get();
      final deadIds = [id, ...subIds];
      // Sync: the reassignments below change these rows, and the
      // deletions remove them — capture their sync ids first so the
      // outbox can describe every change in this transaction.
      final deadCategories = await (select(
        categories,
      )..where((c) => c.id.isIn(deadIds))).get();
      final reassignedTx = await (select(
        transactions,
      )..where((t) => t.categoryId.isIn(deadIds))).get();
      final reassignedBudgets = await (select(
        budgets,
      )..where((b) => b.categoryId.isIn(deadIds))).get();
      final reassignedRules = await (select(
        recurringTransactions,
      )..where((r) => r.categoryId.isIn(deadIds))).get();
      final reassignedTemplates = await (select(
        transactionTemplates,
      )..where((t) => t.categoryId.isIn(deadIds))).get();
      final deadKeywords = await (select(
        categoryKeywords,
      )..where((k) => k.categoryId.isIn(deadIds))).get();
      final now = DateTime.now();
      await (update(
        transactions,
      )..where((t) => t.categoryId.isIn(deadIds))).write(
        TransactionsCompanion(
          categoryId: Value(fallbackId),
          updatedAt: Value(now),
        ),
      );
      final updatedBudgetSyncIds = <String>{};
      final deletedBudgets = <Budget>[];
      if (reassignedBudgets.isNotEmpty) {
        final existingFallback = await (select(budgets)
              ..where(
                (b) =>
                    b.categoryId.equals(fallbackId) &
                    b.month.isIn([for (final b in reassignedBudgets) b.month]),
              ))
            .get();
        final fallbackByMonth = {
          for (final b in existingFallback) b.month: b,
        };
        final budgetsByMonth = <String, List<Budget>>{};
        final sortedBudgets = [...reassignedBudgets]
          ..sort((a, b) => a.id.compareTo(b.id));
        for (final b in sortedBudgets) {
          budgetsByMonth.putIfAbsent(b.month, () => []).add(b);
        }
        for (final entry in budgetsByMonth.entries) {
          final month = entry.key;
          final monthBudgets = entry.value;
          final existing = fallbackByMonth[month];
          if (existing != null) {
            final extraLimit = monthBudgets.fold<int>(
              0,
              (sum, b) => sum + b.limit,
            );
            await (update(
              budgets,
            )..where((b) => b.id.equals(existing.id))).write(
              BudgetsCompanion(
                limit: Value(existing.limit + extraLimit),
                updatedAt: Value(now),
              ),
            );
            updatedBudgetSyncIds.add(existing.syncId);
            await (delete(budgets)..where(
                  (b) => b.id.isIn([for (final b in monthBudgets) b.id]),
                ))
                .go();
            deletedBudgets.addAll(monthBudgets);
          } else if (monthBudgets.length == 1) {
            final single = monthBudgets.single;
            await (update(budgets)..where((b) => b.id.equals(single.id))).write(
              BudgetsCompanion(
                categoryId: Value(fallbackId),
                updatedAt: Value(now),
              ),
            );
            updatedBudgetSyncIds.add(single.syncId);
          } else {
            final keeper = monthBudgets.first;
            final mergedLimit = monthBudgets.fold<int>(
              0,
              (sum, b) => sum + b.limit,
            );
            await (update(budgets)..where((b) => b.id.equals(keeper.id))).write(
              BudgetsCompanion(
                categoryId: Value(fallbackId),
                limit: Value(mergedLimit),
                updatedAt: Value(now),
              ),
            );
            updatedBudgetSyncIds.add(keeper.syncId);
            final duplicates = monthBudgets.sublist(1);
            await (delete(budgets)..where(
                  (b) => b.id.isIn([for (final b in duplicates) b.id]),
                ))
                .go();
            deletedBudgets.addAll(duplicates);
          }
        }
      }
      await (update(
        recurringTransactions,
      )..where((r) => r.categoryId.isIn(deadIds))).write(
        RecurringTransactionsCompanion(
          categoryId: Value(fallbackId),
          updatedAt: Value(now),
        ),
      );
      await (update(
        transactionTemplates,
      )..where((t) => t.categoryId.isIn(deadIds))).write(
        TransactionTemplatesCompanion(
          categoryId: Value(fallbackId),
          updatedAt: Value(now),
        ),
      );
      await (delete(
        categoryKeywords,
      )..where((k) => k.categoryId.isIn(deadIds))).go();
      await (delete(categories)..where((c) => c.parentId.equals(id))).go();
      await (delete(categories)..where((c) => c.id.equals(id))).go();
      for (final t in reassignedTx) {
        await _enqueueOutbox('transactions', t.syncId, 'update');
      }
      for (final syncId in updatedBudgetSyncIds) {
        await _enqueueOutbox('budgets', syncId, 'update');
      }
      for (final b in deletedBudgets) {
        await _enqueueOutbox('budgets', b.syncId, 'delete');
        await deleteDeadLettersForSyncId(b.syncId);
      }
      for (final r in reassignedRules) {
        await _enqueueOutbox('recurring_transactions', r.syncId, 'update');
      }
      for (final t in reassignedTemplates) {
        await _enqueueOutbox('transaction_templates', t.syncId, 'update');
      }
      for (final k in deadKeywords) {
        await _enqueueOutbox('category_keywords', k.syncId, 'delete');
      }
      for (final c in deadCategories) {
        await _enqueueOutbox('categories', c.syncId, 'delete');
      }
    });
  }

  Future<int> addBudget(BudgetsCompanion entry) {
    return transaction(() async {
      final syncId = _companionSyncId(entry.syncId);
      final id = await into(budgets).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('budgets', syncId, 'insert');
      return id;
    });
  }

  Future<void> updateBudgetLimit(int budgetId, int limit) {
    return transaction(() async {
      final row = await (select(
        budgets,
      )..where((b) => b.id.equals(budgetId))).getSingleOrNull();
      if (row == null) return;
      await (update(budgets)..where((b) => b.id.equals(budgetId))).write(
        BudgetsCompanion(limit: Value(limit), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('budgets', row.syncId, 'update');
    });
  }

  Future<void> deleteBudget(int budgetId) async {
    final row = await (select(
      budgets,
    )..where((b) => b.id.equals(budgetId))).getSingleOrNull();
    if (row == null) return;
    await transaction(() async {
      await (delete(budgets)..where((b) => b.id.equals(budgetId))).go();
      await _enqueueOutbox('budgets', row.syncId, 'delete');
    });
  }

  Future<Budget?> getBudgetById(int id) =>
      (select(budgets)..where((b) => b.id.equals(id))).getSingleOrNull();

  Future<int> addGoal(GoalsCompanion entry) {
    return transaction(() async {
      final syncId = _companionSyncId(entry.syncId);
      final id = await into(goals).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('goals', syncId, 'insert');
      return id;
    });
  }

  Future<Goal?> getGoalById(int id) =>
      (select(goals)..where((g) => g.id.equals(id))).getSingleOrNull();

  Future<void> updateGoal({
    required int id,
    required String name,
    required int target,
    DateTime? deadline,
    String? colorHex,
  }) {
    return transaction(() async {
      final row = await (select(
        goals,
      )..where((g) => g.id.equals(id))).getSingleOrNull();
      if (row == null) return;
      await (update(goals)..where((g) => g.id.equals(id))).write(
        GoalsCompanion(
          name: Value(name),
          target: Value(target),
          deadline: Value(deadline),
          colorHex: colorHex == null ? const Value.absent() : Value(colorHex),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('goals', row.syncId, 'update');
    });
  }

  Future<void> deleteGoal(int id) {
    return transaction(() async {
      final goal = await getGoalById(id);
      final deposits = await (select(
        goalDeposits,
      )..where((d) => d.goalId.equals(id))).get();
      await (delete(goalDeposits)..where((d) => d.goalId.equals(id))).go();
      for (final d in deposits) {
        await _enqueueOutbox('goal_deposits', d.syncId, 'delete');
      }
      await (delete(goals)..where((g) => g.id.equals(id))).go();
      if (goal != null) {
        await _enqueueOutbox('goals', goal.syncId, 'delete');
      }
    });
  }

  Stream<List<GoalDeposit>> watchGoalDeposits(int goalId) =>
      (select(goalDeposits)
            ..where((d) => d.goalId.equals(goalId))
            ..orderBy([(d) => OrderingTerm.desc(d.date)]))
          .watch();

  /// Records a deposit (positive) or withdrawal (negative) against a goal,
  /// keeping the goal's saved total in sync.
  Future<void> recordGoalDeposit({
    required int goalId,
    required int amount,
    required DateTime date,
    String note = '',
  }) {
    return transaction(() async {
      final goal = await getGoalById(goalId);
      if (goal == null) return;
      final depositSyncId = _newSyncId();
      await into(goalDeposits).insert(
        GoalDepositsCompanion.insert(
          goalId: goalId,
          amount: amount,
          date: date,
          note: Value(note),
          syncId: Value(depositSyncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('goal_deposits', depositSyncId, 'insert');
      await updateGoalSaved(goalId, goal.saved + amount);
    });
  }

  /// Deletes one deposit/withdrawal entry, reversing the saved total.
  Future<void> deleteGoalDeposit(GoalDeposit deposit) {
    return transaction(() async {
      final goal = await getGoalById(deposit.goalId);
      await (delete(goalDeposits)..where((d) => d.id.equals(deposit.id))).go();
      await _enqueueOutbox('goal_deposits', deposit.syncId, 'delete');
      if (goal != null) {
        await updateGoalSaved(deposit.goalId, goal.saved - deposit.amount);
      }
    });
  }

  /// No outbox entry: `saved` is derived from the goal_deposits rows
  /// (see concept doc section 7). The deposit rows carry the change.
  Future<void> updateGoalSaved(int id, int saved) => (update(
    goals,
  )..where((g) => g.id.equals(id))).write(GoalsCompanion(saved: Value(saved)));

  Future<int> addDebt(DebtsCompanion entry) {
    return transaction(() async {
      final syncId = _companionSyncId(entry.syncId);
      final id = await into(debts).insert(
        entry.copyWith(syncId: Value(syncId), updatedAt: Value(DateTime.now())),
      );
      await _enqueueOutbox('debts', syncId, 'insert');
      return id;
    });
  }

  /// Creates a debt and moves the linked wallet balance:
  /// lending takes money out, borrowing brings money in.
  Future<int> createDebt({
    required String person,
    required String note,
    required int amount,
    required String direction,
    DateTime? dueDate,
    int? walletId,
    String colorHex = '#A78BFA',
    bool recordAsTransaction = true,
    DateTime? createdAt,
  }) {
    return transaction(() async {
      final now = createdAt ?? DateTime.now();
      final debtSyncId = _newSyncId();
      final id = await into(debts).insert(
        DebtsCompanion.insert(
          person: person,
          note: Value(note),
          amount: amount,
          direction: direction,
          dueDate: Value(dueDate),
          walletId: Value(walletId),
          colorHex: Value(colorHex),
          recordAsTransaction: Value(recordAsTransaction),
          createdAt: Value(now),
          syncId: Value(debtSyncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('debts', debtSyncId, 'insert');
      if (walletId != null) {
        if (recordAsTransaction) {
          final catId = await debtCategoryId;
          final txSyncId = _newSyncId();
          await into(transactions).insert(
            TransactionsCompanion.insert(
              walletId: walletId,
              categoryId: catId,
              kind: direction == 'receivable' ? 'expense' : 'income',
              amount: amount,
              note: Value(_debtTxNote(direction, person, note, payment: false)),
              date: now,
              debtId: Value(id),
              syncId: Value(txSyncId),
              updatedAt: Value(DateTime.now()),
            ),
          );
          await _enqueueOutbox('transactions', txSyncId, 'insert');
        }
        await adjustWalletBalance(
          walletId,
          _debtWalletEffect(direction, amount),
        );
      }
      return id;
    });
  }

  Future<Debt?> getDebtById(int id) =>
      (select(debts)..where((d) => d.id.equals(id))).getSingleOrNull();

  /// Updates a debt's fields, keeping the wallet movement in sync when the
  /// amount changes, and re-evaluating the paid state.
  Future<void> updateDebt({
    required int id,
    required String person,
    required String note,
    required int amount,
    DateTime? dueDate,
    int? walletId,
    required bool recordAsTransaction,
  }) {
    return transaction(() async {
      final old = await getDebtById(id);
      if (old == null) return;
      await (update(debts)..where((d) => d.id.equals(id))).write(
        DebtsCompanion(
          person: Value(person),
          note: Value(note),
          amount: Value(amount),
          dueDate: Value(dueDate),
          walletId: Value(walletId),
          recordAsTransaction: Value(recordAsTransaction),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('debts', old.syncId, 'update');

      // The creation entry is the debt-linked transaction without a
      // payment link; payment entries carry debtPaymentId.
      final linkedTx =
          await (select(transactions)
                ..where((t) => t.debtId.equals(id) & t.debtPaymentId.isNull()))
              .getSingleOrNull();

      // Undo the old wallet effect, however it was applied.
      if (linkedTx != null) {
        await _reverseBalanceEffect(linkedTx);
      } else if (old.walletId != null) {
        await adjustWalletBalance(
          old.walletId!,
          -_debtWalletEffect(old.direction, old.amount),
        );
      }

      // Apply the new wallet effect, with or without a history entry.
      if (recordAsTransaction && walletId != null) {
        final catId = await debtCategoryId;
        final kind = old.direction == 'receivable' ? 'expense' : 'income';
        final txNote = _debtTxNote(old.direction, person, note, payment: false);
        if (linkedTx != null) {
          await (update(
            transactions,
          )..where((t) => t.id.equals(linkedTx.id))).write(
            TransactionsCompanion(
              walletId: Value(walletId),
              categoryId: Value(catId),
              kind: Value(kind),
              amount: Value(amount),
              note: Value(txNote),
              date: Value(linkedTx.date),
              updatedAt: Value(DateTime.now()),
            ),
          );
          await _enqueueOutbox('transactions', linkedTx.syncId, 'update');
        } else {
          final txSyncId = _newSyncId();
          await into(transactions).insert(
            TransactionsCompanion.insert(
              walletId: walletId,
              categoryId: catId,
              kind: kind,
              amount: amount,
              note: Value(txNote),
              date: old.createdAt,
              debtId: Value(id),
              syncId: Value(txSyncId),
              updatedAt: Value(DateTime.now()),
            ),
          );
          await _enqueueOutbox('transactions', txSyncId, 'insert');
        }
        await adjustWalletBalance(
          walletId,
          _debtWalletEffect(old.direction, amount),
        );
      } else {
        if (linkedTx != null) {
          // The entry is no longer wanted — drop any attached photos
          // and the transaction row.
          await _deletePhotosForTransaction(linkedTx.id);
          await (delete(
            transactions,
          )..where((t) => t.id.equals(linkedTx.id))).go();
          await _enqueueOutbox('transactions', linkedTx.syncId, 'delete');
        }
        if (walletId != null) {
          await adjustWalletBalance(
            walletId,
            _debtWalletEffect(old.direction, amount),
          );
        }
      }

      final paidTotal = await debtPaidTotal(id);
      await setDebtPaid(id, paidTotal >= amount);
    });
  }

  /// Deletes a debt, reversing the initial wallet movement and every
  /// recorded payment so balances stay consistent.
  Future<void> deleteDebt(int id) {
    return transaction(() async {
      final debt = await getDebtById(id);
      if (debt == null) return;
      // Reverse every debt-linked history entry via its own effect.
      final linked = await (select(
        transactions,
      )..where((t) => t.debtId.equals(id))).get();
      for (final t in linked) {
        await _reverseBalanceEffect(t);
        await _deletePhotosForTransaction(t.id);
      }
      if (linked.isNotEmpty) {
        await (delete(transactions)..where((t) => t.debtId.equals(id))).go();
        for (final t in linked) {
          await _enqueueOutbox('transactions', t.syncId, 'delete');
        }
      }
      // Legacy/manual path: reverse effects that have no history entry.
      final hasCreationTx = linked.any((t) => t.debtPaymentId == null);
      if (!hasCreationTx && debt.walletId != null) {
        await adjustWalletBalance(
          debt.walletId!,
          -_debtWalletEffect(debt.direction, debt.amount),
        );
      }
      final payments = await (select(
        debtPayments,
      )..where((p) => p.debtId.equals(id))).get();
      for (final p in payments) {
        final hasTx = linked.any((t) => t.debtPaymentId == p.id);
        if (!hasTx && p.walletId != null) {
          await adjustWalletBalance(
            p.walletId!,
            -_debtPaymentEffect(debt.direction, p.amount),
          );
        }
      }
      await (delete(debtPayments)..where((p) => p.debtId.equals(id))).go();
      for (final p in payments) {
        await _enqueueOutbox('debt_payments', p.syncId, 'delete');
      }
      await (delete(debts)..where((d) => d.id.equals(id))).go();
      await _enqueueOutbox('debts', debt.syncId, 'delete');
    });
  }

  Future<void> _deletePhotosForTransaction(int txId) async {
    final attached = await (select(
      transactionPhotos,
    )..where((p) => p.transactionId.equals(txId))).get();
    if (attached.isEmpty) return;
    for (final photo in attached) {
      await _enqueueOutbox('transaction_photos', photo.syncId, 'delete');
      await deleteDeadLettersForSyncId(photo.syncId);
    }
    await (delete(
      transactionPhotos,
    )..where((p) => p.transactionId.equals(txId))).go();
  }

  Stream<List<DebtPayment>> watchDebtPayments(int debtId) =>
      (select(debtPayments)
            ..where((p) => p.debtId.equals(debtId))
            ..orderBy([(p) => OrderingTerm.desc(p.date)]))
          .watch();

  Future<int> debtPaidTotal(int debtId) async {
    final q = selectOnly(debtPayments)
      ..addColumns([debtPayments.amount.sum()])
      ..where(debtPayments.debtId.equals(debtId));
    final row = await q.getSingleOrNull();
    return row?.read(debtPayments.amount.sum()) ?? 0;
  }

  /// Records a partial repayment: moves the payment wallet balance
  /// (money back in for receivables, money out for payables) and marks
  /// the debt paid once fully covered.
  Future<void> recordDebtPayment({
    required Debt debt,
    required int amount,
    required DateTime date,
    String note = '',
    int? walletId,
  }) {
    return transaction(() async {
      final paymentSyncId = _newSyncId();
      final paymentId = await into(debtPayments).insert(
        DebtPaymentsCompanion.insert(
          debtId: debt.id,
          amount: amount,
          date: date,
          note: Value(note),
          walletId: Value(walletId),
          syncId: Value(paymentSyncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('debt_payments', paymentSyncId, 'insert');
      if (walletId != null) {
        if (debt.recordAsTransaction) {
          final catId = await debtCategoryId;
          final txSyncId = _newSyncId();
          await into(transactions).insert(
            TransactionsCompanion.insert(
              walletId: walletId,
              categoryId: catId,
              kind: debt.direction == 'receivable' ? 'income' : 'expense',
              amount: amount,
              note: Value(
                _debtTxNote(debt.direction, debt.person, note, payment: true),
              ),
              date: date,
              debtId: Value(debt.id),
              debtPaymentId: Value(paymentId),
              syncId: Value(txSyncId),
              updatedAt: Value(DateTime.now()),
            ),
          );
          await _enqueueOutbox('transactions', txSyncId, 'insert');
        }
        await adjustWalletBalance(
          walletId,
          _debtPaymentEffect(debt.direction, amount),
        );
      }
      final paidTotal = await debtPaidTotal(debt.id);
      if (paidTotal >= debt.amount && !debt.isPaid) {
        await setDebtPaid(debt.id, true);
      }
    });
  }

  /// Deletes one repayment, reversing its wallet movement.
  Future<void> deleteDebtPayment(DebtPayment payment, Debt debt) {
    return transaction(() async {
      final linkedTx = await (select(
        transactions,
      )..where((t) => t.debtPaymentId.equals(payment.id))).getSingleOrNull();
      if (linkedTx != null) {
        await _reverseBalanceEffect(linkedTx);
        await _deletePhotosForTransaction(linkedTx.id);
        await (delete(
          transactions,
        )..where((t) => t.id.equals(linkedTx.id))).go();
        await _enqueueOutbox('transactions', linkedTx.syncId, 'delete');
      } else if (payment.walletId != null) {
        await adjustWalletBalance(
          payment.walletId!,
          -_debtPaymentEffect(debt.direction, payment.amount),
        );
      }
      await (delete(debtPayments)..where((p) => p.id.equals(payment.id))).go();
      await _enqueueOutbox('debt_payments', payment.syncId, 'delete');
      final paidTotal = await debtPaidTotal(debt.id);
      if (paidTotal < debt.amount && debt.isPaid) {
        await setDebtPaid(debt.id, false);
      }
    });
  }

  /// Marks a debt paid or unpaid and enqueues an outbox update so manual
  /// paid/unpaid swipes sync across devices.
  Future<void> setDebtPaid(int id, bool paid) {
    return transaction(() async {
      final row = await getDebtById(id);
      if (row == null || row.isPaid == paid) return;
      await (update(debts)..where((d) => d.id.equals(id))).write(
        DebtsCompanion(
          isPaid: Value(paid),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _enqueueOutbox('debts', row.syncId, 'update');
    });
  }
}
