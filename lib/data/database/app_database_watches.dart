part of 'app_database.dart';

extension AppDatabaseWatches on AppDatabase {
  // ------------------------------- watches -------------------------------

  Stream<List<Account>> watchAccounts() => select(accounts).watch();

  /// Joins wallets onto an aggregate-over-transactions query so it can be
  /// scoped to one account. A transaction counts toward the account of its
  /// source wallet ([transactions.walletId]).
  void _scopeToAccount(
    JoinedSelectStatement<$TransactionsTable, dynamic> q,
    int? accountId,
  ) {
    if (accountId != null) {
      q.join([innerJoin(wallets, wallets.id.equalsExp(transactions.walletId))]);
      q.where(wallets.accountId.equals(accountId));
    }
  }

  Stream<List<Wallet>> watchWallets({int? accountId}) {
    final q = select(wallets);
    if (accountId != null) q.where((w) => w.accountId.equals(accountId));
    q.orderBy([
      (w) => OrderingTerm.asc(w.sortOrder),
      (w) => OrderingTerm.asc(w.id),
    ]);
    return q.watch();
  }

  Stream<List<Category>> watchCategories({
    String? kind,
    bool topLevelOnly = false,
  }) {
    final q = select(categories);
    if (kind != null) q.where((c) => c.kind.equals(kind));
    if (topLevelOnly) q.where((c) => c.parentId.isNull());
    q.orderBy([
      (c) => OrderingTerm.asc(c.sortOrder),
      (c) => OrderingTerm.asc(c.name),
    ]);
    return q.watch();
  }

  Stream<List<Category>> watchSubcategories(int parentId) =>
      (select(categories)..where((c) => c.parentId.equals(parentId))).watch();

  Stream<List<TransactionWithDetails>> watchTransactions({
    int? limit,
    int? accountId,
    DateTime? from,
  }) {
    final q = _joinedTransactions();
    if (accountId != null) q.where(wallets.accountId.equals(accountId));
    if (from != null) q.where(transactions.date.isBiggerOrEqualValue(from));
    if (limit != null) q.limit(limit);
    return q.watch().map(_toDetails);
  }

  Stream<List<Transaction>> watchTransactionsRaw() =>
      select(transactions).watch();

  /// Transactions touching one wallet (as source or transfer destination),
  /// newest first. Powers the wallet detail screen.
  Stream<List<TransactionWithDetails>> watchTransactionsForWallet(
    int walletId,
  ) {
    final q = _joinedTransactions()
      ..where(
        transactions.walletId.equals(walletId) |
            transactions.toWalletId.equals(walletId),
      );
    return q.watch().map(_toDetails);
  }

  /// Transactions touching one wallet inside [from, to], newest first.
  /// Powers the wallet transactions screen's month pager.
  Stream<List<TransactionWithDetails>> watchTransactionsForWalletInRange(
    int walletId,
    DateTime from,
    DateTime to,
  ) {
    final q = _joinedTransactions()
      ..where(
        transactions.walletId.equals(walletId) |
            transactions.toWalletId.equals(walletId),
      )
      ..where(transactions.date.isBetweenValues(from, to));
    return q.watch().map(_toDetails);
  }

  /// Transactions for one wallet + one category, newest first.
  /// Powers the wallet category detail screen.
  Stream<List<TransactionWithDetails>> watchTransactionsForWalletAndCategory(
    int walletId,
    int categoryId,
  ) {
    final q = _joinedTransactions()
      ..where(
        (transactions.walletId.equals(walletId) |
                transactions.toWalletId.equals(walletId)) &
            transactions.categoryId.equals(categoryId),
      );
    return q.watch().map(_toDetails);
  }

  /// Transactions of one category inside [from, to]. Powers the budget
  /// detail screen (pass the month's first/last instant).
  Stream<List<TransactionWithDetails>> watchTransactionsForCategory(
    int categoryId,
    DateTime from,
    DateTime to, {
    String? kind,
    int? accountId,
  }) {
    final q = _joinedTransactions()
      ..where(
        transactions.categoryId.equals(categoryId) &
            transactions.date.isBetweenValues(from, to),
      );
    if (kind != null) q.where(transactions.kind.equals(kind));
    if (accountId != null) q.where(wallets.accountId.equals(accountId));
    return q.watch().map(_toDetails);
  }

  /// Cash-basis version of [watchTransactionsForCategory]: the rows
  /// behind a cash-basis category total — a paylater purchase is
  /// excluded (unpaid borrowing), while an installment transfer
  /// attributed to this category is included, so the listed rows sum
  /// to the header total. Powers the Structure and budget detail
  /// screens. [kind] filters on the row's EFFECTIVE kind, so pass
  /// 'expense' to include installments (their stored kind is
  /// 'transfer'); omit it to get every cash-counting row.
  Stream<List<TransactionWithDetails>> watchCashTransactionsForCategory(
    int categoryId,
    DateTime from,
    DateTime to, {
    String? kind,
    int? accountId,
  }) {
    final q = _joinedTransactions();
    final cash = _cashJoin(q, joinSrc: false);
    q.where(
      cash.category.equals(categoryId) &
          transactions.date.isBetweenValues(from, to),
    );
    if (kind != null) {
      q.where(cash.kind.equals(kind));
    } else {
      q.where(cash.kind.isNotNull());
    }
    if (accountId != null) q.where(cash.src.accountId.equals(accountId));
    return q.watch().map(_toDetails);
  }

  /// Cash-basis expressions shared by the cash aggregates below.
  ///
  /// Joins the source wallet (aliased `src`, or reuses `wallets` when
  /// [joinSrc] is false) and, for transfers, the destination wallet (aliased
  /// `dst`) onto [q], and returns:
  /// - [kind]: the row's cash-basis kind — 'income' / 'expense', or NULL
  ///   when the row counts toward neither total (a paylater purchase, an
  ///   income on a paylater wallet, a transfer between two paylater
  ///   wallets, a transfer out of a paylater wallet, or any transfer
  ///   between non-paylater wallets);
  /// - [category]: the spending category — the linked purchase's category
  ///   for a plan installment, otherwise the row's own category.
  /// Account scoping is the source wallet's account, matching
  /// [_scopeToAccount] — callers filter on the returned [src].
  _CashBasis _cashJoin(
    JoinedSelectStatement<HasResultSet, dynamic> q, {
    bool joinSrc = true,
  }) {
    final src = joinSrc ? alias(wallets, 'src') : wallets;
    final srcName = src.aliasedName;
    final dst = alias(wallets, 'dst');
    q.join([
      if (joinSrc) innerJoin(src, src.id.equalsExp(transactions.walletId)),
      leftOuterJoin(dst, dst.id.equalsExp(transactions.toWalletId)),
    ]);
    final kind = CustomExpression<String>(
      "CASE "
      "WHEN transactions.kind = 'income' AND $srcName.kind <> 'paylater' "
      "THEN 'income' "
      "WHEN transactions.kind = 'expense' AND $srcName.kind <> 'paylater' "
      "THEN 'expense' "
      "WHEN transactions.kind = 'transfer' AND $srcName.kind <> 'paylater' "
      "AND dst.kind = 'paylater' THEN 'expense' "
      "ELSE NULL END",
    );
    // The purchase is the expense row carrying the same plan id; when
    // there is none (unlinked paydown, or the purchase was deleted) the
    // transfer falls back to its own category. Skip the subquery entirely
    // when plan_id IS NULL (the vast majority of rows).
    final category = CustomExpression<int>(
      'CASE WHEN transactions.plan_id IS NOT NULL THEN '
      'COALESCE('
      '(SELECT p.category_id FROM transactions p WHERE '
      "p.plan_id = transactions.plan_id AND p.kind = 'expense' LIMIT 1), "
      'transactions.category_id) '
      'ELSE transactions.category_id END',
    );
    return (src: src, dst: dst, kind: kind, category: category);
  }

  /// Per-category expense totals inside [from, to], largest first.
  /// The database aggregates; the UI only receives one row per category.
  Stream<List<CategoryTotal>> watchCategoryExpenseTotals(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final total = transactions.amount.sum();
    final q = selectOnly(transactions)
      ..addColumns([transactions.categoryId, total]);
    _scopeToAccount(q, accountId);
    q
      ..where(
        transactions.kind.equals('expense') &
            transactions.date.isBetweenValues(from, to),
      )
      ..groupBy([transactions.categoryId])
      ..orderBy([OrderingTerm.desc(total)]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              categoryId: row.read(transactions.categoryId)!,
              total: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Cash-basis version of [watchCategoryExpenseTotals]: expense rows on
  /// non-paylater wallets grouped by their own category, PLUS transfers
  /// from a non-paylater wallet into a paylater wallet (installment
  /// payments / paydowns) grouped by the spending category — the linked
  /// purchase's category when the transfer belongs to a plan, otherwise
  /// the transfer row's own (hidden Transfer) category. Expense rows on
  /// paylater wallets never appear: they are unpaid borrowing, not
  /// spending. The grouping expression always falls back to the row's
  /// own non-null category, so no null category can reach the grouping.
  Stream<List<CategoryTotal>> watchCashCategoryExpenseTotals(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final total = transactions.amount.sum();
    final q = selectOnly(transactions);
    final cash = _cashJoin(q);
    q.addColumns([cash.category, total]);
    if (accountId != null) q.where(cash.src.accountId.equals(accountId));
    q
      ..where(
        cash.kind.equals('expense') &
            transactions.date.isBetweenValues(from, to),
      )
      ..groupBy([cash.category])
      ..orderBy([OrderingTerm.desc(total)]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              categoryId: row.read(cash.category)!,
              total: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Per-category total + transaction count for a kind in a date range,
  /// sorted by total descending. Backs the Structure detail screen.
  Stream<List<CategoryStat>> watchCategoryKindStats(
    String kind,
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final total = transactions.amount.sum();
    final count = transactions.id.count();
    final q = selectOnly(transactions)
      ..addColumns([transactions.categoryId, total, count]);
    _scopeToAccount(q, accountId);
    q
      ..where(
        transactions.kind.equals(kind) &
            transactions.date.isBetweenValues(from, to),
      )
      ..groupBy([transactions.categoryId])
      ..orderBy([OrderingTerm.desc(total)]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              categoryId: row.read(transactions.categoryId)!,
              total: row.read(total) ?? 0,
              count: row.read(count) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Cash-basis version of [watchCategoryKindStats]. Only 'income' and
  /// 'expense' ever produce rows — a paylater-bound transfer counts
  /// under 'expense', never as its own kind.
  Stream<List<CategoryStat>> watchCashCategoryKindStats(
    String kind,
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final total = transactions.amount.sum();
    final count = transactions.id.count();
    final q = selectOnly(transactions);
    final cash = _cashJoin(q);
    q.addColumns([cash.category, total, count]);
    if (accountId != null) q.where(cash.src.accountId.equals(accountId));
    q
      ..where(
        cash.kind.equals(kind) & transactions.date.isBetweenValues(from, to),
      )
      ..groupBy([cash.category])
      ..orderBy([OrderingTerm.desc(total)]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              categoryId: row.read(cash.category)!,
              total: row.read(total) ?? 0,
              count: row.read(count) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Per-kind totals inside [from, to]: one row per kind present.
  /// Backs range summaries like the home balance card.
  Stream<List<KindTotal>> watchKindTotals(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final total = transactions.amount.sum();
    final q = selectOnly(transactions)..addColumns([transactions.kind, total]);
    _scopeToAccount(q, accountId);
    q
      ..where(transactions.date.isBetweenValues(from, to))
      ..groupBy([transactions.kind]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              kind: row.read(transactions.kind) ?? '',
              total: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Cash-basis version of [watchKindTotals]: one row per kind present,
  /// counting only rows where cash actually moved — paylater purchases
  /// and paylater-to-paylater moves are excluded, while transfers from
  /// a funding wallet into a paylater wallet count as 'expense'.
  Stream<List<KindTotal>> watchCashKindTotals(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final total = transactions.amount.sum();
    final q = selectOnly(transactions);
    final cash = _cashJoin(q);
    q.addColumns([cash.kind, total]);
    if (accountId != null) q.where(cash.src.accountId.equals(accountId));
    q
      ..where(
        cash.kind.isNotNull() & transactions.date.isBetweenValues(from, to),
      )
      ..groupBy([cash.kind]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) =>
                (kind: row.read(cash.kind) ?? '', total: row.read(total) ?? 0),
          )
          .toList(),
    );
  }

  /// Per-day, per-kind totals inside [from, to], oldest day first.
  /// [day] is 'yyyy-MM-dd'. Backs the 7-day sparklines.
  Stream<List<DailyTotal>> watchDailyKindTotals(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final dayExpr = CustomExpression<String>(
      "strftime('%Y-%m-%d', transactions.date, 'unixepoch', 'localtime')",
    );
    final total = transactions.amount.sum();
    final q = selectOnly(transactions)
      ..addColumns([dayExpr, transactions.kind, total]);
    _scopeToAccount(q, accountId);
    q
      ..where(transactions.date.isBetweenValues(from, to))
      ..groupBy([dayExpr, transactions.kind])
      ..orderBy([OrderingTerm.asc(dayExpr)]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              day: row.read(dayExpr) ?? '',
              kind: row.read(transactions.kind) ?? '',
              total: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Per-hour, per-kind totals inside [from, to], oldest hour first.
  /// [hour] is 'HH' (00-23 local). Backs the day-range sparkline.
  Stream<List<HourlyTotal>> watchHourlyKindTotals(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final hourExpr = CustomExpression<String>(
      "strftime('%H', transactions.date, 'unixepoch', 'localtime')",
    );
    final total = transactions.amount.sum();
    final q = selectOnly(transactions)
      ..addColumns([hourExpr, transactions.kind, total]);
    _scopeToAccount(q, accountId);
    q
      ..where(transactions.date.isBetweenValues(from, to))
      ..groupBy([hourExpr, transactions.kind])
      ..orderBy([OrderingTerm.asc(hourExpr)]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              hour: row.read(hourExpr) ?? '',
              kind: row.read(transactions.kind) ?? '',
              total: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Per-month income/expense totals inside [from, to], oldest month first.
  /// Backs the 6-month bar chart and the net-savings trend.
  Stream<List<MonthlyTotal>> watchMonthlyKindTotals(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final monthExpr = CustomExpression<String>(
      "strftime('%Y-%m', transactions.date, 'unixepoch', 'localtime')",
    );
    final total = transactions.amount.sum();
    final q = selectOnly(transactions)
      ..addColumns([monthExpr, transactions.kind, total]);
    _scopeToAccount(q, accountId);
    q
      ..where(transactions.date.isBetweenValues(from, to))
      ..groupBy([monthExpr, transactions.kind])
      ..orderBy([OrderingTerm.asc(monthExpr)]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              month: row.read(monthExpr) ?? '',
              kind: row.read(transactions.kind) ?? '',
              total: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Cash-basis version of [watchMonthlyKindTotals]: per-month
  /// income/expense totals counting only rows where cash actually moved.
  Stream<List<MonthlyTotal>> watchCashMonthlyKindTotals(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final monthExpr = CustomExpression<String>(
      "strftime('%Y-%m', transactions.date, 'unixepoch', 'localtime')",
    );
    final total = transactions.amount.sum();
    final q = selectOnly(transactions);
    final cash = _cashJoin(q);
    q.addColumns([monthExpr, cash.kind, total]);
    if (accountId != null) q.where(cash.src.accountId.equals(accountId));
    q
      ..where(
        cash.kind.isNotNull() & transactions.date.isBetweenValues(from, to),
      )
      ..groupBy([monthExpr, cash.kind])
      ..orderBy([OrderingTerm.asc(monthExpr)]);
    return q.watch().map(
      (rows) => rows
          .map(
            (row) => (
              month: row.read(monthExpr) ?? '',
              kind: row.read(cash.kind) ?? '',
              total: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Cash-basis transaction count, expense count, and earliest/latest date
  /// inside [from, to]. Powers the Stats Averages & Savings Rate card.
  Stream<CashPeriodMetrics> watchCashPeriodMetrics(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final countExpr = transactions.id.count();
    final minDateExpr = transactions.date.min();
    final maxDateExpr = transactions.date.max();
    final q = selectOnly(transactions);
    final cash = _cashJoin(q);
    q.addColumns([cash.kind, countExpr, minDateExpr, maxDateExpr]);
    if (accountId != null) q.where(cash.src.accountId.equals(accountId));
    q
      ..where(
        cash.kind.isNotNull() & transactions.date.isBetweenValues(from, to),
      )
      ..groupBy([cash.kind]);
    return q.watch().map((rows) {
      var txCount = 0;
      var expenseCount = 0;
      DateTime? firstDate;
      DateTime? lastDate;
      for (final row in rows) {
        final kind = row.read(cash.kind);
        final c = row.read(countExpr) ?? 0;
        txCount += c;
        if (kind == 'expense') expenseCount += c;
        final minD = row.read(minDateExpr);
        final maxD = row.read(maxDateExpr);
        if (minD != null && (firstDate == null || minD.isBefore(firstDate))) {
          firstDate = minD;
        }
        if (maxD != null && (lastDate == null || maxD.isAfter(lastDate))) {
          lastDate = maxD;
        }
      }
      return (
        txCount: txCount,
        expenseCount: expenseCount,
        firstDate: firstDate,
        lastDate: lastDate,
      );
    });
  }

  /// Cash-basis per-year income, expense, and transaction count across all
  /// recorded years, sorted newest year first. Powers the Yearly Summary card.
  Stream<List<YearlyCashTotal>> watchCashYearlyTotals({int? accountId}) {
    final yearExpr = CustomExpression<String>(
      "strftime('%Y', transactions.date, 'unixepoch', 'localtime')",
    );
    final totalExpr = transactions.amount.sum();
    final countExpr = transactions.id.count();
    final q = selectOnly(transactions);
    final cash = _cashJoin(q);
    q.addColumns([yearExpr, cash.kind, totalExpr, countExpr]);
    if (accountId != null) q.where(cash.src.accountId.equals(accountId));
    q
      ..where(cash.kind.isNotNull())
      ..groupBy([yearExpr, cash.kind])
      ..orderBy([OrderingTerm.desc(yearExpr)]);
    return q.watch().map((rows) {
      final byYear = <int, ({int income, int expense, int txCount})>{};
      for (final row in rows) {
        final year = int.tryParse(row.read(yearExpr) ?? '');
        if (year == null) continue;
        final kind = row.read(cash.kind) ?? '';
        final amount = row.read(totalExpr) ?? 0;
        final count = row.read(countExpr) ?? 0;
        final cur = byYear[year] ?? (income: 0, expense: 0, txCount: 0);
        byYear[year] = (
          income: cur.income + (kind == 'income' ? amount : 0),
          expense: cur.expense + (kind == 'expense' ? amount : 0),
          txCount: cur.txCount + count,
        );
      }
      final years = byYear.keys.toList()..sort((a, b) => b.compareTo(a));
      return [
        for (final y in years)
          (
            year: y,
            income: byYear[y]!.income,
            expense: byYear[y]!.expense,
            txCount: byYear[y]!.txCount,
          ),
      ];
    });
  }

  Stream<List<Budget>> watchBudgets(String month) =>
      (select(budgets)..where((b) => b.month.equals(month))).watch();

  Stream<List<Goal>> watchGoals() => select(goals).watch();

  Stream<List<Debt>> watchDebts({String? direction, bool? isPaid}) {
    final q = select(debts);
    if (direction != null) q.where((d) => d.direction.equals(direction));
    if (isPaid != null) q.where((d) => d.isPaid.equals(isPaid));
    return q.watch();
  }

  Stream<List<TransactionPhoto>> watchPhotos(int transactionId) => (select(
    transactionPhotos,
  )..where((p) => p.transactionId.equals(transactionId))).watch();

  Future<Wallet?> getWalletById(int id) =>
      (select(wallets)..where((w) => w.id.equals(id))).getSingleOrNull();


  Future<List<TransactionWithDetails>> getTransactionsInRange(
    DateTime from,
    DateTime to,
  ) async {
    final q = _joinedTransactions()
      ..where(transactions.date.isBetweenValues(from, to));
    return _toDetails(await q.get());
  }

  /// Live version of [getTransactionsInRange]: joined transaction rows
  /// inside [from, to], newest first. Powers the month-grouped history.
  Stream<List<TransactionWithDetails>> watchTransactionsInRange(
    DateTime from,
    DateTime to, {
    int? accountId,
  }) {
    final q = _joinedTransactions()
      ..where(transactions.date.isBetweenValues(from, to));
    if (accountId != null) q.where(wallets.accountId.equals(accountId));
    return q.watch().map(_toDetails);
  }

  /// One transaction with its category + wallet, or null when missing.
  /// Prefer this over scanning [getTransactionsInRange] when only a
  /// single row is needed (detail screen, duplicate, delete).
  Future<TransactionWithDetails?> getTransactionDetailById(int id) async {
    final q = _joinedTransactions()..where(transactions.id.equals(id));
    final rows = await q.get();
    return rows.isEmpty ? null : _toDetails(rows).first;
  }
}
