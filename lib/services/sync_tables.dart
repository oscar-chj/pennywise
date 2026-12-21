import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/mappers.dart';

/// Local sync state for one row: enough to decide whether a pulled/pushed copy
/// may overwrite it.
typedef LocalSyncState = ({String syncStatus, String updatedAt});

/// One shared push/pull loop in `sync_engine.dart`; each table supplies only
/// its Drift queries and wire/companion mappers.
class SyncTable {
  const SyncTable({
    required this.name,
    required this.pendingRows,
    required this.stateOf,
    required this.applyRow,
    required this.markFailed,
  });

  final String name;
  final Future<List<Map<String, Object?>>> Function(AppDatabase db) pendingRows;
  final Future<LocalSyncState?> Function(AppDatabase db, String id) stateOf;
  final Future<void> Function(AppDatabase db, Map<String, dynamic> row)
  applyRow;
  final Future<void> Function(AppDatabase db, List<String> ids) markFailed;
}

/// Syncable tables in foreign-key order (§8).
final List<SyncTable> syncTables = [
  _profiles(),
  _categories(),
  _transactions(),
  _budgets(),
  _receipts(),
  _receiptItems(),
  _savingsSuggestions(),
];

final List<String> syncTableNames = [
  for (final table in syncTables) table.name,
];

SyncTable _table<T extends DataClass>({
  required String name,
  required Future<List<T>> Function(AppDatabase db) selectPending,
  required Future<T?> Function(AppDatabase db, String id) selectById,
  required Map<String, Object?> Function(T row) wire,
  required String Function(T row) updatedAtOf,
  required String Function(T row) statusOf,
  required Future<void> Function(AppDatabase db, Map<String, dynamic> row)
  applyRow,
  required Future<void> Function(AppDatabase db, List<String> ids) markFailed,
}) => SyncTable(
  name: name,
  pendingRows: (db) async => [
    for (final row in await selectPending(db)) wire(row),
  ],
  stateOf: (db, id) async {
    final row = await selectById(db, id);
    if (row == null) return null;
    return (syncStatus: statusOf(row), updatedAt: updatedAtOf(row));
  },
  applyRow: applyRow,
  markFailed: markFailed,
);

SyncTable _profiles() => _table<ProfileRow>(
  name: 'profiles',
  selectPending: (db) => (db.select(
    db.profiles,
  )..where((t) => t.syncStatus.equals('pending'))).get(),
  selectById: (db, id) =>
      (db.select(db.profiles)..where((t) => t.id.equals(id))).getSingleOrNull(),
  wire: profileWire,
  updatedAtOf: (r) => r.updatedAt,
  statusOf: (r) => r.syncStatus,
  applyRow: (db, row) async {
    await db.into(db.profiles).insertOnConflictUpdate(profileCompanion(row));
  },
  markFailed: (db, ids) async {
    await (db.update(db.profiles)
          ..where((t) => t.id.isIn(ids) & t.syncStatus.equals('pending')))
        .write(const ProfilesCompanion(syncStatus: Value('failed')));
  },
);

SyncTable _categories() => _table<CategoryRow>(
  name: 'categories',
  selectPending: (db) => (db.select(
    db.categories,
  )..where((t) => t.syncStatus.equals('pending'))).get(),
  selectById: (db, id) => (db.select(
    db.categories,
  )..where((t) => t.id.equals(id))).getSingleOrNull(),
  wire: categoryWire,
  updatedAtOf: (r) => r.updatedAt,
  statusOf: (r) => r.syncStatus,
  applyRow: (db, row) async {
    await db.into(db.categories).insertOnConflictUpdate(categoryCompanion(row));
  },
  markFailed: (db, ids) async {
    await (db.update(db.categories)
          ..where((t) => t.id.isIn(ids) & t.syncStatus.equals('pending')))
        .write(const CategoriesCompanion(syncStatus: Value('failed')));
  },
);

SyncTable _transactions() => _table<TransactionRow>(
  name: 'transactions',
  selectPending: (db) => (db.select(
    db.transactions,
  )..where((t) => t.syncStatus.equals('pending'))).get(),
  selectById: (db, id) => (db.select(
    db.transactions,
  )..where((t) => t.id.equals(id))).getSingleOrNull(),
  wire: transactionWire,
  updatedAtOf: (r) => r.updatedAt,
  statusOf: (r) => r.syncStatus,
  applyRow: (db, row) async {
    await db
        .into(db.transactions)
        .insertOnConflictUpdate(transactionCompanion(row));
  },
  markFailed: (db, ids) async {
    await (db.update(db.transactions)
          ..where((t) => t.id.isIn(ids) & t.syncStatus.equals('pending')))
        .write(const TransactionsCompanion(syncStatus: Value('failed')));
  },
);

SyncTable _budgets() => _table<BudgetRow>(
  name: 'budgets',
  selectPending: (db) => (db.select(
    db.budgets,
  )..where((t) => t.syncStatus.equals('pending'))).get(),
  selectById: (db, id) =>
      (db.select(db.budgets)..where((t) => t.id.equals(id))).getSingleOrNull(),
  wire: budgetWire,
  updatedAtOf: (r) => r.updatedAt,
  statusOf: (r) => r.syncStatus,
  applyRow: (db, row) async {
    await db.into(db.budgets).insertOnConflictUpdate(budgetCompanion(row));
  },
  markFailed: (db, ids) async {
    await (db.update(db.budgets)
          ..where((t) => t.id.isIn(ids) & t.syncStatus.equals('pending')))
        .write(const BudgetsCompanion(syncStatus: Value('failed')));
  },
);

SyncTable _receipts() => _table<ReceiptRow>(
  name: 'receipts',
  selectPending: (db) => (db.select(
    db.receipts,
  )..where((t) => t.syncStatus.equals('pending'))).get(),
  selectById: (db, id) =>
      (db.select(db.receipts)..where((t) => t.id.equals(id))).getSingleOrNull(),
  wire: receiptWire,
  updatedAtOf: (r) => r.updatedAt,
  statusOf: (r) => r.syncStatus,
  applyRow: (db, row) async {
    await db.into(db.receipts).insertOnConflictUpdate(receiptCompanion(row));
  },
  markFailed: (db, ids) async {
    await (db.update(db.receipts)
          ..where((t) => t.id.isIn(ids) & t.syncStatus.equals('pending')))
        .write(const ReceiptsCompanion(syncStatus: Value('failed')));
  },
);

SyncTable _receiptItems() => _table<ReceiptItemRow>(
  name: 'receipt_items',
  selectPending: (db) => (db.select(
    db.receiptItems,
  )..where((t) => t.syncStatus.equals('pending'))).get(),
  selectById: (db, id) => (db.select(
    db.receiptItems,
  )..where((t) => t.id.equals(id))).getSingleOrNull(),
  wire: receiptItemWire,
  updatedAtOf: (r) => r.updatedAt,
  statusOf: (r) => r.syncStatus,
  applyRow: (db, row) async {
    await db
        .into(db.receiptItems)
        .insertOnConflictUpdate(receiptItemCompanion(row));
  },
  markFailed: (db, ids) async {
    await (db.update(db.receiptItems)
          ..where((t) => t.id.isIn(ids) & t.syncStatus.equals('pending')))
        .write(const ReceiptItemsCompanion(syncStatus: Value('failed')));
  },
);

SyncTable _savingsSuggestions() => _table<SavingsSuggestionRow>(
  name: 'savings_suggestions',
  selectPending: (db) => (db.select(
    db.savingsSuggestions,
  )..where((t) => t.syncStatus.equals('pending'))).get(),
  selectById: (db, id) => (db.select(
    db.savingsSuggestions,
  )..where((t) => t.id.equals(id))).getSingleOrNull(),
  wire: savingsSuggestionWire,
  updatedAtOf: (r) => r.updatedAt,
  statusOf: (r) => r.syncStatus,
  applyRow: (db, row) async {
    await db
        .into(db.savingsSuggestions)
        .insertOnConflictUpdate(savingsSuggestionCompanion(row));
  },
  markFailed: (db, ids) async {
    await (db.update(db.savingsSuggestions)
          ..where((t) => t.id.isIn(ids) & t.syncStatus.equals('pending')))
        .write(const SavingsSuggestionsCompanion(syncStatus: Value('failed')));
  },
);
