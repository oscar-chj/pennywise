import 'package:drift/drift.dart';

/// Drift mirror of the Postgres tables (BACKEND.md §5). Dates and timestamps
/// are ISO-8601 text so they sort lexicographically and need no timezone
/// conversion; money is integer cents, never floating point.

@DataClassName('ProfileRow')
class Profiles extends Table {
  TextColumn get id => text()();
  TextColumn get displayName => text().nullable()();
  TextColumn get currency => text().withDefault(const Constant('MYR'))();
  IntColumn get hourlyWageCents => integer().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CategoryRow')
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get name => text()();
  TextColumn get type => text()();
  TextColumn get icon => text().nullable()();
  TextColumn get color => text().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(
  name: 'transactions_user_date',
  columns: {#userId, #transactionDate},
)
@DataClassName('TransactionRow')
class Transactions extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get type => text()();
  IntColumn get amountCents => integer()();
  TextColumn get transactionDate => text()();
  TextColumn get categoryId => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('BudgetRow')
class Budgets extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get categoryId => text().nullable()();
  TextColumn get month => text()();
  IntColumn get limitAmountCents => integer()();
  IntColumn get alertThreshold => integer().withDefault(const Constant(80))();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('ReceiptRow')
class Receipts extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get transactionId => text().nullable()();
  TextColumn get storagePath => text().nullable()();
  TextColumn get localPath => text().nullable()();
  TextColumn get merchant => text().nullable()();
  TextColumn get extractedDate => text().nullable()();
  IntColumn get extractedTotalCents => integer().nullable()();
  TextColumn get ocrStatus => text().withDefault(const Constant('none'))();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'receipt_items_receipt', columns: {#receiptId})
@DataClassName('ReceiptItemRow')
class ReceiptItems extends Table {
  TextColumn get id => text()();
  TextColumn get receiptId => text()();
  TextColumn get name => text()();
  RealColumn get quantity => real().nullable()();
  IntColumn get priceCents => integer()();
  TextColumn get categoryId => text().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SavingsSuggestionRow')
class SavingsSuggestions extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get title => text()();
  TextColumn get description => text()();
  TextColumn get suggestionType => text()();
  TextColumn get categoryId => text().nullable()();
  IntColumn get estimatedSavingCents => integer()();
  TextColumn get period => text()();
  TextColumn get status => text().withDefault(const Constant('new'))();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// `last_pulled_at` per table. Created now, filled by the sync engine (§5, §7.9).
@DataClassName('SyncMetadataRow')
class SyncMetadata extends Table {
  TextColumn get sourceTable => text()();
  TextColumn get lastPulledAt => text().nullable()();

  @override
  Set<Column> get primaryKey => {sourceTable};
}
