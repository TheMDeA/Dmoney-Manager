import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/recurring_dates.dart';

part 'app_database.g.dart';
part 'app_database_sync.dart';
part 'app_database_watches.dart';
part 'app_database_transactions.dart';
part 'app_database_entities.dart';
part 'app_database_plans_recurring.dart';

// ---------------------------------------------------------------------------
// Tables
// ---------------------------------------------------------------------------

/// Personal / Work / Family — unlimited accounts separating finances.
@TableIndex(name: 'idx_accounts_sync_id', columns: {#syncId}, unique: true)
class Accounts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get kind => text()(); // personal | work | family
  TextColumn get colorHex =>
      text().withDefault(const Constant('#C6FF4A'))(); // v9
  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Cash, bank accounts, e-wallets, credit cards.
@TableIndex(name: 'idx_wallets_account', columns: {#accountId})
@TableIndex(name: 'idx_wallets_sync_id', columns: {#syncId}, unique: true)
class Wallets extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get accountId => integer().references(Accounts, #id)();
  TextColumn get name => text()();
  TextColumn get kind => text()(); // cash | bank | ewallet | credit
  IntColumn get balance =>
      integer().withDefault(const Constant(0))(); // whole IDR
  IntColumn get initialAmount => integer().withDefault(const Constant(0))();
  TextColumn get colorHex => text().withDefault(const Constant('#C6FF4A'))();

  /// Brand logo template id ('bca', 'gopay', …) or null for the generic
  /// kind-based mark. v12.
  TextColumn get logoTemplate => text().nullable()();

  /// Manual ordering for the Arrange Wallets screen. v13.
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// Credit limit for paylater wallets (whole IDR). v15. Named
  /// `creditLimit` rather than `limit`: `limit` is a SQLite reserved word
  /// and would make drift generate broken SQL.
  IntColumn get creditLimit => integer().nullable()();

  /// Day of the month the statement closes (1-31). v15.
  IntColumn get statementDay => integer().nullable()();

  /// Day of the month payment is due (1-31). v15.
  IntColumn get dueDay => integer().nullable()();

  /// Monthly interest/fee rate in percent (e.g. 2.5 means 2.5%/month). v15.
  /// This is a paylater cost rate — never a savings growth rate.
  RealColumn get interestRateMonthly => real().nullable()();

  /// Annual interest rate in percent (e.g. 4.0 means 4%/year). v16.
  /// Savings growth for bank/ewallet wallets only; kept separate from
  /// the paylater monthly cost rate above on purpose.
  RealColumn get interestRateAnnual => real().nullable()();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Expense / income categories; parentId == null means top-level.
@TableIndex(name: 'idx_categories_parent', columns: {#parentId})
@TableIndex(name: 'idx_categories_sync_id', columns: {#syncId}, unique: true)
class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get iconKey => text().withDefault(const Constant('other'))();
  TextColumn get colorHex => text().withDefault(const Constant('#A78BFA'))();
  TextColumn get kind => text()(); // income | expense
  IntColumn get parentId => integer().nullable().references(Categories, #id)();

  /// Manual ordering for the Manage Categories screen (per kind group).
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

@TableIndex(name: 'idx_transactions_date', columns: {#date})
@TableIndex(name: 'idx_transactions_wallet', columns: {#walletId})
@TableIndex(name: 'idx_transactions_to_wallet', columns: {#toWalletId})
@TableIndex(name: 'idx_transactions_category', columns: {#categoryId})
@TableIndex(name: 'idx_transactions_debt', columns: {#debtId})
@TableIndex(name: 'idx_transactions_debt_payment', columns: {#debtPaymentId})
@TableIndex(name: 'idx_transactions_transfer', columns: {#transferId})
@TableIndex(name: 'idx_transactions_plan', columns: {#planId})
@TableIndex(name: 'idx_transactions_recurring', columns: {#recurringId})
@TableIndex(name: 'idx_transactions_sync_id', columns: {#syncId}, unique: true)
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get walletId => integer().references(Wallets, #id)();
  IntColumn get categoryId => integer().references(Categories, #id)();
  TextColumn get kind => text()(); // income | expense | transfer
  IntColumn get amount => integer()(); // whole IDR, always positive
  /// Mandatory description of the transaction (the primary text field).
  TextColumn get note => text().withDefault(const Constant(''))();

  /// Optional freeform memo.
  TextColumn get memo => text().withDefault(const Constant(''))();
  DateTimeColumn get date => dateTime()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  /// For transfers: the destination wallet. Null for income/expense.
  IntColumn get toWalletId => integer().nullable().references(Wallets, #id)();

  /// Set when this row records a debt's creation movement.
  IntColumn get debtId => integer().nullable().references(Debts, #id)();

  /// Set when this row records a specific debt repayment.
  IntColumn get debtPaymentId =>
      integer().nullable().references(DebtPayments, #id)();

  /// Set when this row was generated from a recurring rule.
  IntColumn get recurringId =>
      integer().nullable().references(RecurringTransactions, #id)();

  /// For a transfer-fee expense row: the transfer it belongs to.
  IntColumn get transferId =>
      integer().nullable().references(Transactions, #id)();

  /// For a paylater plan's purchase expense and its installment
  /// payments: the plan they belong to. Lets plan deletion remove its
  /// transactions and lets a plan show its own history.
  IntColumn get planId =>
      integer().nullable().references(InstallmentPlans, #id)();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Receipt / record photos attached to a transaction ("Save Photos").
@TableIndex(name: 'idx_photos_transaction', columns: {#transactionId})
@TableIndex(
  name: 'idx_transaction_photos_sync_id',
  columns: {#syncId},
  unique: true,
)
class TransactionPhotos extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get transactionId => integer().references(Transactions, #id)();
  TextColumn get path => text()();

  /// Storage object key for this photo in the `receipts` bucket
  /// (e.g. `receipts/<owner-uid>/<tx-sync-id>/<photo-sync-id>.jpg`),
  /// set once the bytes are uploaded (push) or the row is pulled.
  /// [path] stays a LOCAL filesystem path — the destination the
  /// bytes are downloaded to on demand — so the viewer, the
  /// receipts-folder safety guard in [AppDatabase.deletePhoto] and
  /// the backup service's basename path-rewrite all keep working
  /// unchanged. Null until the photo has ever been synced.
  TextColumn get remoteKey => text().nullable()();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Per-category monthly spending limits.
@TableIndex(name: 'idx_budgets_month', columns: {#month})
@TableIndex(name: 'idx_budgets_sync_id', columns: {#syncId}, unique: true)
class Budgets extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  TextColumn get month => text()(); // yyyy-MM
  IntColumn get limit => integer()();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

@TableIndex(name: 'idx_goals_sync_id', columns: {#syncId}, unique: true)
class Goals extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get target => integer()();
  IntColumn get saved => integer().withDefault(const Constant(0))();
  TextColumn get colorHex => text().withDefault(const Constant('#C6FF4A'))();
  DateTimeColumn get deadline => dateTime().nullable()();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Money you owe (payable) and money owed to you (receivable).
@TableIndex(name: 'idx_debts_direction', columns: {#direction})
@TableIndex(name: 'idx_debts_sync_id', columns: {#syncId}, unique: true)
class Debts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get person => text()();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get amount => integer()();
  TextColumn get direction => text()(); // payable | receivable
  BoolColumn get isPaid => boolean().withDefault(const Constant(false))();
  DateTimeColumn get dueDate => dateTime().nullable()();
  TextColumn get colorHex => text().withDefault(const Constant('#A78BFA'))();
  IntColumn get walletId => integer().nullable().references(Wallets, #id)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  /// When true, the debt's creation and repayments are recorded as
  /// transactions (linked via transactions.debtId / debtPaymentId) so
  /// they show up in the transaction history.
  BoolColumn get recordAsTransaction =>
      boolean().withDefault(const Constant(true))();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Partial repayments recorded against a debt.
@TableIndex(name: 'idx_debt_payments_debt', columns: {#debtId})
@TableIndex(name: 'idx_debt_payments_sync_id', columns: {#syncId}, unique: true)
class DebtPayments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get debtId => integer().references(Debts, #id)();
  IntColumn get amount => integer()();
  DateTimeColumn get date => dateTime()();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get walletId => integer().nullable().references(Wallets, #id)();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Deposit / withdrawal history for a savings goal.
/// Positive amount = deposit, negative = withdrawal.
@TableIndex(name: 'idx_goal_deposits_goal', columns: {#goalId})
@TableIndex(name: 'idx_goal_deposits_sync_id', columns: {#syncId}, unique: true)
class GoalDeposits extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get goalId => integer().references(Goals, #id)();
  IntColumn get amount => integer()();
  DateTimeColumn get date => dateTime()();
  TextColumn get note => text().withDefault(const Constant(''))();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Recurring income/expense rules (subscriptions, salary, rent).
/// Due occurrences are materialized as real transactions on app start.
@TableIndex(name: 'idx_recurring_next_due', columns: {#nextDue})
@TableIndex(
  name: 'idx_recurring_transactions_sync_id',
  columns: {#syncId},
  unique: true,
)
class RecurringTransactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get walletId => integer().references(Wallets, #id)();
  IntColumn get categoryId => integer().references(Categories, #id)();
  TextColumn get kind => text()(); // income | expense
  IntColumn get amount => integer()();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get frequency => text()(); // daily | weekly | monthly | yearly
  DateTimeColumn get nextDue => dateTime()();
  DateTimeColumn get endDate => dateTime().nullable()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// One-tap transaction templates for the add-transaction sheet.
@TableIndex(
  name: 'idx_transaction_templates_sync_id',
  columns: {#syncId},
  unique: true,
)
class TransactionTemplates extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get walletId => integer().references(Wallets, #id)();
  IntColumn get categoryId => integer().references(Categories, #id)();
  TextColumn get kind => text()(); // income | expense
  IntColumn get amount => integer()();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get useCount => integer().withDefault(const Constant(0))();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Learned keyword → category associations backing smart category
/// suggestions. [hits] counts how many saved transactions with [keyword]
/// in their note used [categoryId]. All learning happens on-device.
@TableIndex(
  name: 'idx_category_keywords_sync_id',
  columns: {#syncId},
  unique: true,
)
class CategoryKeywords extends Table {
  TextColumn get keyword => text()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  IntColumn get hits => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {keyword, categoryId};

  /// Cross-device identity for Supabase sync (v18). Deterministic,
  /// NOT a random UUID: 'kw:' || keyword || ':' || category sync id
  /// (see [_keywordSyncId]) — two devices learning the same keyword
  /// produce the same id. The v18 migration backfills existing rows.
  TextColumn get syncId => text().withDefault(const Constant(''))();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// A multi-month paylater purchase: total split into [totalCount] monthly
/// installments of [installmentAmount]. v15. Progress is tracked by
/// [paidCount] only — installments are not auto-posted as transactions.
@TableIndex(name: 'idx_installment_plans_wallet', columns: {#walletId})
@TableIndex(
  name: 'idx_installment_plans_sync_id',
  columns: {#syncId},
  unique: true,
)
class InstallmentPlans extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get walletId => integer().references(Wallets, #id)();
  TextColumn get name => text()();
  IntColumn get totalAmount => integer()();
  IntColumn get installmentAmount => integer()();
  IntColumn get totalCount => integer()();
  IntColumn get paidCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  /// Cross-device identity for Supabase sync (v18). A random UUID,
  /// assigned at creation; the v18 migration backfills existing rows.
  /// Also the local side of the server's primary key.
  TextColumn get syncId =>
      text().withDefault(const Constant('')).clientDefault(_newSyncId)();

  /// Last local modification; refreshed by every write helper.
  // SQL default is the epoch (0): SQLite forbids non-constant defaults
  // in ALTER TABLE ... ADD COLUMN, and the v17->v18 migration adds this
  // column to non-empty tables — `currentDateAndTime` threw "Cannot add
  // a column with non-constant default" on every first 3.0.0 launch,
  // leaving the app on the boot splash forever (2026-11-23).
  // The clientDefault still stamps "now" for inserts that omit it
  // (e.g. the seed), so behaviour is unchanged.
  DateTimeColumn get updatedAt => dateTime()
      .withDefault(Constant(DateTime.fromMillisecondsSinceEpoch(0)))
      .clientDefault(() => DateTime.now())();

  /// Soft-delete marker for sync. Local deletes still hard-delete the
  /// row — the outbox tombstone carries the sync id to the server.
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

// ---------------------------------------------------------------------------
// Sync (Supabase, schema v18)
// ---------------------------------------------------------------------------

/// Fresh cross-device identity for a synced row.
String _newSyncId() => const Uuid().v4();

/// Deterministic sync id for a learned keyword row (see
/// `supabase/migrations/0001_init.sql`): 'kw:' || keyword || ':' ||
/// category sync id. Two devices learning the same keyword produce
/// the same id, so the server upsert merges instead of colliding on
/// the unique (owner_id, keyword, category_id) key.
String _keywordSyncId(String keyword, String categorySyncId) =>
    'kw:$keyword:$categorySyncId';

/// Outbox for Supabase sync (schema v18): one row per local mutation,
/// drained by the P2 push and removed on server ack. Entries are
/// written in the same transaction as the data change, so the two can
/// never disagree. Deletes are recorded here too — the row itself is
/// gone, but its sync id survives as a tombstone for the push.
@TableIndex(
  name: 'idx_sync_outbox_target_sync',
  columns: {#targetTable, #syncId},
)
class SyncOutbox extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get targetTable => text()();
  TextColumn get syncId => text()();

  /// 'insert' | 'update' | 'delete'.
  TextColumn get op => text()();
  DateTimeColumn get queuedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Single-row sync cursor (id is always 1): where the last pull
/// stopped and when the last sync ran. Read and written by the
/// P2/P3 sync engine; P1 only creates the table and its row.
class SyncState extends Table {
  IntColumn get id => integer()();
  TextColumn get lastPullCursor => text().nullable()();
  DateTimeColumn get lastSyncAt => dateTime().nullable()();
}

/// One pull cursor per table (schema v20): where the last pull
/// stopped for that table alone. The old single global cursor
/// only advanced on a fully clean pull, so a pull that timed out
/// part-way through a big library re-fetched everything next run
/// — and on a slow connection it could never finish. A per-table
/// cursor advances after every page, so a timed-out pull resumes
/// where it left off. A table without a row here falls back to
/// the global cursor (the v20 upgrade path, and tables the server
/// has never returned a row for). `targetTable` — not `tableName`,
/// which collides with Drift's `Table.tableName` (same trap as
/// the outbox, P2).
class SyncPullCursors extends Table {
  TextColumn get targetTable => text()();
  TextColumn get cursor => text().nullable()();

  @override
  Set<Column> get primaryKey => {targetTable};
}

/// Last payload pushed to Supabase per sync id (schema v18, P2).
/// The push compares a row's current payload hash against this
/// record and skips the server call when nothing changed — the
/// server trigger bumps `server_updated_at` on every UPDATE, even a
/// no-op, so a blind re-push would churn every other device's pull
/// cursor. Deleted when the row's tombstone is pushed.
class SyncPushed extends Table {
  /// The row's sync id — globally unique across tables.
  TextColumn get syncId => text()();
  TextColumn get targetTable => text()();

  /// SHA-256 hex of the canonical JSON of the last pushed payload.
  TextColumn get hash => text()();
  DateTimeColumn get pushedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {syncId};
}

/// Rows overwritten by a pull (conflict keeper, schema v18, P3):
/// when last-write-wins replaces a row this device had previously
/// pushed, the losing local content is kept here as JSON so the
/// user can restore it from Settings. One entry per (table,
/// sync id) — a newer overwrite replaces the older loser. The
/// entry is deleted when the user restores or dismisses it.
/// Local-only bookkeeping: never synced, no outbox entry.
@TableIndex(
  name: 'idx_sync_conflicts_row',
  columns: {#targetTable, #syncId},
  unique: true,
)
class SyncConflicts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get targetTable => text()();
  TextColumn get syncId => text()();

  /// The losing row's full content as canonical JSON of the
  /// server-shaped payload (the shape the serialiser produces),
  /// so Restore can re-apply it through the pull-apply path.
  TextColumn get losingJson => text()();

  /// When the pull overwrote the local row.
  DateTimeColumn get overwrittenAt =>
      dateTime().withDefault(currentDateAndTime)();

  /// Which device's edit won. Server rows carry no device id, so
  /// this stays null in P3 — kept for a future device tag.
  TextColumn get winningDevice => text().nullable()();
}

/// One sync run's outcome (P6 sync log, §8/§12): written by the
/// orchestrator after every cycle and by the first-run migration.
/// Local-only bookkeeping: never synced, no outbox entry. Capped
/// at the newest 50 rows ([recordSyncLog] prunes older ones) so
/// the log can never grow without bound on a device that syncs
/// every launch.
class SyncLog extends Table {
  IntColumn get id => integer().autoIncrement()();
  DateTimeColumn get startedAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get pushed => integer().withDefault(const Constant(0))();
  IntColumn get pulled => integer().withDefault(const Constant(0))();
  IntColumn get conflicts => integer().withDefault(const Constant(0))();
  IntColumn get failed => integer().withDefault(const Constant(0))();

  /// Named failure mode of the run, if it failed — the failure
  /// mode name ('offline', 'authExpired', 'serverPaused',
  /// 'unknown'). Null on a clean run.
  TextColumn get failureMode => text().nullable()();

  /// The raw error message, if any (truncated at write time).
  /// Kept for debugging; the UI shows the named mode.
  TextColumn get error => text().nullable()();

  /// How long the run took, in milliseconds. Null for rows
  /// written before v19.
  IntColumn get durationMs => integer().nullable()();

  /// Which half of the cycle this row covers: 'push', 'pull' or
  /// 'both' (a full orchestrator cycle). Null for rows written
  /// before v19.
  TextColumn get phase => text().nullable()();

  /// Entries deliberately left queued this run (account off,
  /// off-Wi-Fi photos, unresolvable rows, parked dead letters) —
  /// not failures, but the reason a pending count may not drain.
  /// Null for rows written before v19.
  IntColumn get skipped => integer().nullable()();

  /// The first row that failed to push or apply this run, when
  /// any did — the table and sync id that block the queue. Null
  /// on a clean run (and for rows written before v19).
  TextColumn get firstFailedTable => text().nullable()();
  TextColumn get firstFailedSyncId => text().nullable()();
}

/// Parked sync entries (schema v19): an outbox entry that can
/// never succeed as it stands — today, a receipt photo whose
/// local file is gone — is moved here instead of failing every
/// cycle forever. The photo row itself stays local, so the entry
/// can be retried (if the file reappears, e.g. after a backup
/// restore) or deleted from Settings. One entry per (table,
/// sync id) — re-parking refreshes the timestamp. Local-only
/// bookkeeping: never synced, no outbox entry.
@TableIndex(
  name: 'idx_sync_dead_letters_row',
  columns: {#targetTable, #syncId},
  unique: true,
)
class SyncDeadLetters extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// The outbox entry's table (today always 'transaction_photos').
  TextColumn get targetTable => text()();
  TextColumn get syncId => text()();

  /// Why it was parked: 'photo_file_missing' (the only reason
  /// today — the local receipt file is gone).
  TextColumn get reason => text()();

  /// When it was (last) parked.
  DateTimeColumn get parkedAt =>
      dateTime().withDefault(currentDateAndTime)();
}

// ---------------------------------------------------------------------------
// Joined view model
// ---------------------------------------------------------------------------

class TransactionWithDetails {
  final Transaction transaction;
  final Category category;
  final Wallet wallet;
  const TransactionWithDetails({
    required this.transaction,
    required this.category,
    required this.wallet,
  });
}

/// Per-category expense total for a period (donut chart).
typedef CategoryTotal = ({int categoryId, int total});
typedef CategoryStat = ({int categoryId, int total, int count});

/// Per-month, per-kind total (bar chart + savings trend).
/// [month] is 'yyyy-MM', [kind] is 'income' | 'expense'.
typedef MonthlyTotal = ({String month, String kind, int total});

/// Per-kind total for a period.
typedef KindTotal = ({String kind, int total});

/// Per-day, per-kind total. [day] is 'yyyy-MM-dd'.
typedef DailyTotal = ({String day, String kind, int total});
typedef HourlyTotal = ({String hour, String kind, int total});

/// Cash-basis transaction counts and date span inside a period (Averages card).
typedef CashPeriodMetrics = ({
  int txCount,
  int expenseCount,
  DateTime? firstDate,
  DateTime? lastDate,
});

/// Cash-basis per-year totals (Yearly summary card), newest year first.
typedef YearlyCashTotal = ({
  int year,
  int income,
  int expense,
  int txCount,
});

/// Cash-basis expressions for one transaction row: the source and
/// destination wallet aliases plus the effective kind/category
/// expressions built over them by the `_cashJoin` helper.
typedef _CashBasis = ({
  $WalletsTable src,
  $WalletsTable dst,
  CustomExpression<String> kind,
  CustomExpression<int> category,
});

/// What [reconcileDerivedState] changed: counts of rows whose
/// stored derived value differed from the recomputed one.
typedef DerivedReconcileResult = ({
  int walletsChanged,
  int plansChanged,
  int goalsChanged,
  int debtsChanged,
});

// ---------------------------------------------------------------------------
// Database
// ---------------------------------------------------------------------------

@DriftDatabase(
  tables: [
    Accounts,
    Wallets,
    Categories,
    Transactions,
    TransactionPhotos,
    Budgets,
    Goals,
    Debts,
    DebtPayments,
    GoalDeposits,
    RecurringTransactions,
    TransactionTemplates,
    CategoryKeywords,
    InstallmentPlans,
    SyncOutbox,
    SyncState,
    SyncPushed,
    SyncConflicts,
    SyncLog,
    SyncDeadLetters,
    SyncPullCursors,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @visibleForTesting
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 20;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _seed();
      await into(
        syncState,
      ).insert(SyncStateCompanion.insert(id: 1));
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(transactions, transactions.toWalletId);
        await _ensureTransferCategory();
      }
      if (from < 3) {
        await m.createTable(debtPayments);
        await m.addColumn(debts, debts.walletId);
        await m.addColumn(debts, debts.createdAt);
      }
      if (from < 4) {
        await m.addColumn(wallets, wallets.initialAmount);
        // Best-effort backfill: current balance is the closest known
        // starting point for pre-v4 wallets.
        await customUpdate(
          'UPDATE wallets SET initial_amount = balance',
          updates: {wallets},
        );
        await m.createTable(goalDeposits);
      }
      if (from < 5) {
        // Indexes for hot filter columns (fresh installs get them via
        // createAll; this covers upgrades from released versions).
        await m.createIndex(idxWalletsAccount);
        await m.createIndex(idxTransactionsDate);
        await m.createIndex(idxTransactionsWallet);
        await m.createIndex(idxTransactionsCategory);
        await m.createIndex(idxPhotosTransaction);
        await m.createIndex(idxBudgetsMonth);
        await m.createIndex(idxDebtsDirection);
        await m.createIndex(idxDebtPaymentsDebt);
        await m.createIndex(idxGoalDepositsGoal);
      }
      if (from < 6) {
        await m.addColumn(transactions, transactions.debtId);
        await m.addColumn(transactions, transactions.debtPaymentId);
        await m.addColumn(debts, debts.recordAsTransaction);
        await m.createIndex(idxTransactionsDebt);
        await m.createIndex(idxTransactionsDebtPayment);
        await _ensureDebtCategory();
      }
      if (from < 7) {
        await m.addColumn(categories, categories.sortOrder);
        // Preserve the previous alphabetical order as the initial
        // manual order, per (kind, parent) group.
        final all = await select(categories).get();
        final groups = <String, List<Category>>{};
        for (final c in all) {
          groups.putIfAbsent('${c.kind}|${c.parentId}', () => []).add(c);
        }
        for (final group in groups.values) {
          group.sort((a, b) => a.name.compareTo(b.name));
          for (var i = 0; i < group.length; i++) {
            await (update(categories)..where((c) => c.id.equals(group[i].id)))
                .write(CategoriesCompanion(sortOrder: Value(i)));
          }
        }
      }
      if (from < 8) {
        await m.createTable(recurringTransactions);
        await m.createTable(transactionTemplates);
        await m.addColumn(transactions, transactions.recurringId);
        await m.createIndex(idxRecurringNextDue);
      }
      if (from < 9) {
        await m.addColumn(accounts, accounts.colorHex);
      }
      if (from < 10) {
        await m.createTable(categoryKeywords);
      }
      if (from < 11) {
        await m.addColumn(transactions, transactions.memo);
      }
      if (from < 12) {
        await m.addColumn(wallets, wallets.logoTemplate);
      }
      if (from < 13) {
        await m.addColumn(wallets, wallets.sortOrder);
        // Preserve the current (insertion) order as the initial
        // manual order.
        final all = await select(wallets).get();
        all.sort((a, b) => a.id.compareTo(b.id));
        for (var i = 0; i < all.length; i++) {
          await (update(wallets)..where((w) => w.id.equals(all[i].id))).write(
            WalletsCompanion(sortOrder: Value(i)),
          );
        }
      }
      if (from < 14) {
        await m.addColumn(transactions, transactions.transferId);
        await m.createIndex(idxTransactionsTransfer);
      }
      if (from < 15) {
        await m.addColumn(wallets, wallets.creditLimit);
        await m.addColumn(wallets, wallets.statementDay);
        await m.addColumn(wallets, wallets.dueDay);
        await m.addColumn(wallets, wallets.interestRateMonthly);
        await m.createTable(installmentPlans);
      }
      if (from < 16) {
        await m.addColumn(wallets, wallets.interestRateAnnual);
      }
      if (from < 17) {
        await m.addColumn(transactions, transactions.planId);
      }
      if (from < 18) {
        // Sync foundation (v3.0.0): cross-device identity + change
        // tracking for Supabase sync. New tables first, then the
        // three columns on every data table, then a backfill so no
        // row is left without an identity, and only then the unique
        // indexes — the columns land with the '' default, so the
        // indexes cannot exist before the backfill runs.
        await m.createTable(syncOutbox);
        await m.createTable(syncState);
        await m.createTable(syncPushed);
        // Conflict keeper (P3): folded into the unreleased v18
        // step — no shipped build has v18 yet, so no v19 is
        // needed. The unique index is created explicitly:
        // createTable only issues CREATE TABLE, not the indices.
        await m.createTable(syncConflicts);
        await m.createIndex(idxSyncConflictsRow);
        // Sync log (P6): folded into the unreleased v18 step —
        // no shipped build has v18 yet, so no v19 is needed.
        await m.createTable(syncLog);
        await into(
          syncState,
        ).insert(SyncStateCompanion.insert(id: 1));
        await m.addColumn(accounts, accounts.syncId);
        await m.addColumn(accounts, accounts.updatedAt);
        await m.addColumn(accounts, accounts.deletedAt);
        await m.addColumn(wallets, wallets.syncId);
        await m.addColumn(wallets, wallets.updatedAt);
        await m.addColumn(wallets, wallets.deletedAt);
        await m.addColumn(categories, categories.syncId);
        await m.addColumn(categories, categories.updatedAt);
        await m.addColumn(categories, categories.deletedAt);
        await m.addColumn(transactions, transactions.syncId);
        await m.addColumn(transactions, transactions.updatedAt);
        await m.addColumn(transactions, transactions.deletedAt);
        await m.addColumn(transactionPhotos, transactionPhotos.syncId);
        await m.addColumn(transactionPhotos, transactionPhotos.updatedAt);
        await m.addColumn(transactionPhotos, transactionPhotos.deletedAt);
        // P4 (photos): the Storage object key, folded into the
        // unreleased v18 step — no shipped build has v18 yet.
        await m.addColumn(transactionPhotos, transactionPhotos.remoteKey);
        await m.addColumn(budgets, budgets.syncId);
        await m.addColumn(budgets, budgets.updatedAt);
        await m.addColumn(budgets, budgets.deletedAt);
        await m.addColumn(goals, goals.syncId);
        await m.addColumn(goals, goals.updatedAt);
        await m.addColumn(goals, goals.deletedAt);
        await m.addColumn(debts, debts.syncId);
        await m.addColumn(debts, debts.updatedAt);
        await m.addColumn(debts, debts.deletedAt);
        await m.addColumn(debtPayments, debtPayments.syncId);
        await m.addColumn(debtPayments, debtPayments.updatedAt);
        await m.addColumn(debtPayments, debtPayments.deletedAt);
        await m.addColumn(goalDeposits, goalDeposits.syncId);
        await m.addColumn(goalDeposits, goalDeposits.updatedAt);
        await m.addColumn(goalDeposits, goalDeposits.deletedAt);
        await m.addColumn(recurringTransactions, recurringTransactions.syncId);
        await m.addColumn(
          recurringTransactions,
          recurringTransactions.updatedAt,
        );
        await m.addColumn(
          recurringTransactions,
          recurringTransactions.deletedAt,
        );
        await m.addColumn(transactionTemplates, transactionTemplates.syncId);
        await m.addColumn(transactionTemplates, transactionTemplates.updatedAt);
        await m.addColumn(transactionTemplates, transactionTemplates.deletedAt);
        await m.addColumn(categoryKeywords, categoryKeywords.syncId);
        await m.addColumn(categoryKeywords, categoryKeywords.updatedAt);
        await m.addColumn(categoryKeywords, categoryKeywords.deletedAt);
        await m.addColumn(installmentPlans, installmentPlans.syncId);
        await m.addColumn(installmentPlans, installmentPlans.updatedAt);
        await m.addColumn(installmentPlans, installmentPlans.deletedAt);
        await backfillMissingSyncIds();
        await m.createIndex(idxAccountsSyncId);
        await m.createIndex(idxWalletsSyncId);
        await m.createIndex(idxCategoriesSyncId);
        await m.createIndex(idxTransactionsSyncId);
        await m.createIndex(idxTransactionPhotosSyncId);
        await m.createIndex(idxBudgetsSyncId);
        await m.createIndex(idxGoalsSyncId);
        await m.createIndex(idxDebtsSyncId);
        await m.createIndex(idxDebtPaymentsSyncId);
        await m.createIndex(idxGoalDepositsSyncId);
        await m.createIndex(idxRecurringTransactionsSyncId);
        await m.createIndex(idxTransactionTemplatesSyncId);
        await m.createIndex(idxCategoryKeywordsSyncId);
        await m.createIndex(idxInstallmentPlansSyncId);
      }
      if (from < 19) {
        // Sync failure diagnostics (audit round 2, #15/#18/#25):
        // dead-letter parking for entries that can never succeed
        // as they stand, plus diagnostic columns on the sync log.
        // All new log columns are nullable, so no default is
        // needed (a non-constant default in ADD COLUMN throws —
        // see the v17→v18 lesson in AGENTS.md).
        await m.createTable(syncDeadLetters);
        await m.createIndex(idxSyncDeadLettersRow);
        // `sync_log` is created by the v18 step above with the
        // CURRENT definition — drift's createTable uses today's
        // columns — so on a 17→19 upgrade these columns already
        // exist and a plain addColumn would throw "duplicate
        // column name". Add only the ones that are missing.
        for (final entry in <(String, GeneratedColumn)>[
          ('duration_ms', syncLog.durationMs),
          ('phase', syncLog.phase),
          ('skipped', syncLog.skipped),
          ('first_failed_table', syncLog.firstFailedTable),
          ('first_failed_sync_id', syncLog.firstFailedSyncId),
        ]) {
          final existing = await customSelect(
            "SELECT COUNT(*) AS c FROM pragma_table_info('sync_log') "
            "WHERE name = '${entry.$1}'",
            readsFrom: {syncLog},
          ).getSingle();
          if (existing.read<int>('c') == 0) {
            await m.addColumn(syncLog, entry.$2);
          }
        }
      }
      if (from < 20) {
        // Per-table pull cursors (sync stall fix): a pull that
        // aborts part-way resumes per table instead of re-fetching
        // the whole library. A plain createTable is safe here —
        // the table is new, so no earlier step could have created
        // it at the current definition (the v19 `sync_log` trap
        // does not apply).
        await m.createTable(syncPullCursors);
      }
    },
    beforeOpen: (details) async {
      try {
        await customStatement('PRAGMA journal_mode = WAL;');
      } catch (_) {
        // Best-effort: in-memory or restricted backends may ignore WAL.
      }
      for (final sql in const [
        'CREATE INDEX IF NOT EXISTS idx_categories_parent ON categories (parent_id)',
        'CREATE INDEX IF NOT EXISTS idx_transactions_to_wallet ON transactions (to_wallet_id)',
        'CREATE INDEX IF NOT EXISTS idx_transactions_plan ON transactions (plan_id)',
        'CREATE INDEX IF NOT EXISTS idx_transactions_recurring ON transactions (recurring_id)',
        'CREATE INDEX IF NOT EXISTS idx_installment_plans_wallet ON installment_plans (wallet_id)',
        'CREATE INDEX IF NOT EXISTS idx_sync_outbox_target_sync ON sync_outbox (target_table, sync_id)',
      ]) {
        await customStatement(sql);
      }
    },
  );


  // -------------------------------- internals ----------------------------

  JoinedSelectStatement _joinedTransactions() {
    final q = select(transactions).join([
      innerJoin(categories, categories.id.equalsExp(transactions.categoryId)),
      innerJoin(wallets, wallets.id.equalsExp(transactions.walletId)),
    ]);
    q.orderBy([OrderingTerm.desc(transactions.date)]);
    return q;
  }

  List<TransactionWithDetails> _toDetails(List<TypedResult> rows) {
    return rows
        .map(
          (row) => TransactionWithDetails(
            transaction: row.readTable(transactions),
            category: row.readTable(categories),
            wallet: row.readTable(wallets),
          ),
        )
        .toList();
  }

  // --------------------------------- seed --------------------------------

  Future<int> _categoryIdByName(String name) async {
    final row = await (select(
      categories,
    )..where((c) => c.name.equals(name))).getSingle();
    return row.id;
  }

  Future<void> _seed() async {
    // Fresh installs only get categories. Accounts and wallets are
    // created by the onboarding flow; sample transactions/budgets/
    // goals/debts are no longer seeded so new users start clean.
    Future<void> cat(String name, String icon, String color, String kind) =>
        into(categories).insert(
          CategoriesCompanion.insert(
            name: name,
            iconKey: Value(icon),
            colorHex: Value(color),
            kind: kind,
          ),
        );

    // Income (reference order).
    await cat('Allowance', 'payments', '#38BDF8', 'income');
    await cat('Award', 'award', '#2DD4BF', 'income');
    await cat('Bonus', 'paid', '#14B8A6', 'income');
    await cat('Dividend', 'trending_up', '#FACC15', 'income');
    await cat('Investment', 'savings', '#FB923C', 'income');
    await cat('Interest', 'account_balance', '#4ADE80', 'income');
    await cat('Lottery', 'lottery', '#F04444', 'income');
    await cat('Salary', 'salary', '#EC4899', 'income');
    await cat('Tips', 'tips', '#A78BFA', 'income');
    await cat('Others', 'other', '#8B5CF6', 'income');

    // Expense (reference order).
    await cat('Bills', 'bills', '#38BDF8', 'expense');
    await cat('Clothing', 'clothing', '#3B82F6', 'expense');
    await cat('Education', 'education', '#2DD4BF', 'expense');
    await cat('Entertainment', 'entertainment', '#14B8A6', 'expense');
    await cat('Fitness', 'fitness', '#84CC16', 'expense');
    await cat('Food', 'food', '#FACC15', 'expense');
    await into(categories).insert(
      CategoriesCompanion.insert(
        name: 'Coffee',
        iconKey: const Value('coffee'),
        colorHex: const Value('#B45309'),
        kind: 'expense',
        parentId: Value(await _categoryIdByName('Food')),
      ),
    );
    await cat('Gifts', 'gift', '#FB923C', 'expense');
    await cat('Health', 'health', '#F04444', 'expense');
    await cat('Furniture', 'furniture', '#D946EF', 'expense');
    await cat('Pet', 'pets', '#8B5CF6', 'expense');
    await cat('Shopping', 'shopping', '#A78BFA', 'expense');
    await cat('Transportation', 'bus', '#EC4899', 'expense');
    await cat('Travel', 'travel', '#A16207', 'expense');
    await cat('Other', 'other', '#9CA3AF', 'expense');

    // Hidden category used by wallet-to-wallet transfers (kind 'transfer').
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

QueryExecutor _openConnection() => driftDatabase(name: 'money_manager');
