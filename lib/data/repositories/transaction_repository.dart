import 'dart:io';

import 'package:drift/drift.dart';

import '../../core/codecs.dart';
import '../../core/failures.dart';
import '../../core/optional.dart';
import '../../core/validate.dart';
import '../../domain/models.dart';
import '../../services/sync_gate.dart';
import '../local/app_database.dart';
import '../local/mappers.dart';
import '../remote/remotes.dart';

class TransactionRepository with RemotePush {
  TransactionRepository(this._db, this._remote, this._auth, this.gate);

  final AppDatabase _db;
  final TransactionsRemote _remote;
  final AuthRemote _auth;
  @override
  final SyncGate gate;

  String _uid() {
    final uid = _auth.currentUserId;
    if (uid == null) throw const AuthFailure('not signed in');
    return uid;
  }

  Future<TransactionRow?> _local(String id) =>
      (_db.select(_db.transactions)..where(
            (t) =>
                t.id.equals(id) &
                t.userId.equals(_uid()) &
                t.deletedAt.isNull(),
          ))
          .getSingleOrNull();

  Future<void> _markSynced(String id, String sentTs) async {
    await (_db.update(_db.transactions)..where(
          (t) => t.id.equals(id) & t.updatedAt.equals(sentTs),
        ))
        .write(const TransactionsCompanion(syncStatus: Value('synced')));
  }

  Future<Transaction> createTransaction({
    required String id,
    required LedgerType type,
    required int amountCents,
    required DateTime transactionDate,
    String? categoryId,
    String? note,
  }) async {
    requirePositive(amountCents, 'amount');
    requireNote(note);
    final noteText = note?.trim();
    final date = dateOnly(transactionDate);
    final now = DateTime.now().toUtc();
    final uid = _uid();

    await _db
        .into(_db.transactions)
        .insert(
          TransactionsCompanion.insert(
            id: id,
            userId: uid,
            type: type.wire,
            amountCents: amountCents,
            transactionDate: date,
            categoryId: Value(categoryId),
            note: Value(noteText),
            createdAt: timestamp(now),
            updatedAt: timestamp(now),
          ),
        );

    final row = (await _local(id))!;
    await push(
      () => _remote.insert(transactionWire(row)),
      () => _markSynced(id, row.updatedAt),
    );

    return row.domain;
  }

  Future<List<Transaction>> getTransactions({
    DateTime? dateFrom,
    DateTime? dateTo,
    String? categoryId,
    LedgerType? type,
    String? searchNote,
    int limit = 50,
    int offset = 0,
    TransactionSort sort = TransactionSort.dateDesc,
  }) async {
    final q = _db.select(_db.transactions)
      ..where((t) => t.userId.equals(_uid()) & t.deletedAt.isNull());
    if (dateFrom != null) {
      q.where(
        (t) => t.transactionDate.isBiggerOrEqualValue(dateOnly(dateFrom)),
      );
    }
    if (dateTo != null) {
      q.where((t) => t.transactionDate.isSmallerOrEqualValue(dateOnly(dateTo)));
    }
    if (categoryId != null) q.where((t) => t.categoryId.equals(categoryId));
    if (type != null) q.where((t) => t.type.equals(type.wire));
    if (searchNote != null && searchNote.trim().isNotEmpty) {
      q.where((t) => t.note.like('%${searchNote.trim()}%'));
    }
    switch (sort) {
      case TransactionSort.dateDesc:
        q.orderBy([
          (t) => OrderingTerm.desc(t.transactionDate),
          (t) => OrderingTerm.desc(t.id),
        ]);
      case TransactionSort.dateAsc:
        q.orderBy([
          (t) => OrderingTerm.asc(t.transactionDate),
          (t) => OrderingTerm.asc(t.id),
        ]);
      case TransactionSort.amountDesc:
        q.orderBy([(t) => OrderingTerm.desc(t.amountCents)]);
      case TransactionSort.amountAsc:
        q.orderBy([(t) => OrderingTerm.asc(t.amountCents)]);
    }
    q.limit(limit, offset: offset);
    return (await q.get()).map((r) => r.domain).toList();
  }

  Future<Transaction?> getTransactionById(String id) async =>
      (await _local(id))?.domain;

  Future<Summary> getSummary({
    required DateTime dateFrom,
    required DateTime dateTo,
  }) async {
    final income = await _sumRange(dateFrom, dateTo, LedgerType.income);
    final expense = await _sumRange(dateFrom, dateTo, LedgerType.expense);
    return Summary(totalIncomeCents: income, totalExpenseCents: expense);
  }

  Future<List<CategorySpending>> getSpendingByCategory({
    required DateTime dateFrom,
    required DateTime dateTo,
    LedgerType type = LedgerType.expense,
  }) async {
    final total = _db.transactions.amountCents.sum();
    final q = _db.selectOnly(_db.transactions)
      ..addColumns([_db.transactions.categoryId, total])
      ..where(
        _db.transactions.userId.equals(_uid()) &
            _db.transactions.deletedAt.isNull() &
            _db.transactions.type.equals(type.wire) &
            _db.transactions.transactionDate.isBetweenValues(
              dateOnly(dateFrom),
              dateOnly(dateTo),
            ),
      )
      ..groupBy([_db.transactions.categoryId])
      ..orderBy([OrderingTerm(expression: total, mode: OrderingMode.desc)]);
    final rows = await q.get();
    return [
      for (final row in rows)
        CategorySpending(
          categoryId: row.read(_db.transactions.categoryId),
          totalCents: row.read(total) ?? 0,
        ),
    ];
  }

  Future<List<MonthlyTotal>> getMonthlyTotals({int monthsBack = 6}) async {
    final current = monthStart(DateTime.now().toUtc());
    final result = <MonthlyTotal>[];
    for (var i = monthsBack - 1; i >= 0; i--) {
      final start = DateTime.utc(current.year, current.month - i, 1);
      final end = DateTime.utc(start.year, start.month + 1, 1);
      result.add(
        MonthlyTotal(
          month: start,
          incomeCents: await _sumMonth(start, end, LedgerType.income),
          expenseCents: await _sumMonth(start, end, LedgerType.expense),
        ),
      );
    }
    return result;
  }

  Future<Transaction> updateTransaction({
    required String id,
    Optional<LedgerType> type = const Optional.absent(),
    Optional<int> amountCents = const Optional.absent(),
    Optional<DateTime> transactionDate = const Optional.absent(),
    Optional<String?> categoryId = const Optional.absent(),
    Optional<String?> note = const Optional.absent(),
  }) async {
    if (await _local(id) == null) {
      throw NotFoundFailure('transaction $id not found');
    }

    final now = DateTime.now().toUtc();
    var companion = TransactionsCompanion(
      updatedAt: Value(timestamp(now)),
      syncStatus: const Value('pending'),
    );
    final changes = <String, Object?>{'updated_at': timestamp(now)};

    if (type.isPresent) {
      companion = companion.copyWith(type: Value(type.value.wire));
      changes['type'] = type.value.wire;
    }
    if (amountCents.isPresent) {
      requirePositive(amountCents.value, 'amount');
      companion = companion.copyWith(amountCents: Value(amountCents.value));
      changes['amount'] = centsToJson(amountCents.value);
    }
    if (transactionDate.isPresent) {
      final date = dateOnly(transactionDate.value);
      companion = companion.copyWith(transactionDate: Value(date));
      changes['transaction_date'] = date;
    }
    if (categoryId.isPresent) {
      companion = companion.copyWith(categoryId: Value(categoryId.value));
      changes['category_id'] = categoryId.value;
    }
    if (note.isPresent) {
      requireNote(note.value);
      final text = note.value?.trim();
      companion = companion.copyWith(note: Value(text));
      changes['note'] = text;
    }

    await (_db.update(
      _db.transactions,
    )..where((t) => t.id.equals(id))).write(companion);
    await push(
      () => _remote.patch(id, changes),
      () => _markSynced(id, timestamp(now)),
    );
    return (await _local(id))!.domain;
  }

  /// Soft delete that mirrors `delete_transaction`: receipts and their items
  /// go too, locally and on the server, and the files are cleaned up.
  Future<void> deleteTransaction(String id) async {
    if (await _local(id) == null) {
      throw NotFoundFailure('transaction $id not found');
    }
    final now = timestamp(DateTime.now().toUtc());

    final receipts =
        await (_db.select(_db.receipts)..where(
              (t) =>
                  t.transactionId.equals(id) &
                  t.userId.equals(_uid()) &
                  t.deletedAt.isNull(),
            ))
            .get();
    final receiptIds = receipts.map((r) => r.id).toList();

    await _db.transaction(() async {
      if (receiptIds.isNotEmpty) {
        await (_db.update(
          _db.receiptItems,
        )..where((t) => t.receiptId.isIn(receiptIds))).write(
          ReceiptItemsCompanion(
            deletedAt: Value(now),
            updatedAt: Value(now),
            syncStatus: const Value('pending'),
          ),
        );
      }
      await (_db.update(
        _db.receipts,
      )..where((t) => t.transactionId.equals(id))).write(
        ReceiptsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
      await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
        TransactionsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
    });

    for (final receipt in receipts) {
      await _deleteLocalFile(receipt.localPath);
    }

    await push(
      () async {
        final removed = await _remote.deleteTransaction(id);
        for (final row in removed) {
          final path = row['storage_path'];
          if (path is String) {
            try {
              await _remote.deleteObject(path);
            } on RepositoryFailure {
              // Best effort; a missing object must not block the transaction delete.
            }
          }
        }
      },
      () async {
        await _db.transaction(() async {
          await (_db.update(_db.transactions)..where(
                (t) => t.id.equals(id) & t.updatedAt.equals(now),
              ))
              .write(const TransactionsCompanion(syncStatus: Value('synced')));
          await (_db.update(_db.receipts)..where(
                (t) => t.transactionId.equals(id) & t.updatedAt.equals(now),
              ))
              .write(const ReceiptsCompanion(syncStatus: Value('synced')));
          if (receiptIds.isNotEmpty) {
            await (_db.update(_db.receiptItems)..where(
                  (t) => t.receiptId.isIn(receiptIds) & t.updatedAt.equals(now),
                ))
                .write(
                  const ReceiptItemsCompanion(syncStatus: Value('synced')),
                );
          }
        });
      },
    );
  }

  Future<int> _sumRange(
    DateTime from,
    DateTime to,
    LedgerType type, {
    String? categoryId,
  }) async {
    var condition =
        _db.transactions.userId.equals(_uid()) &
        _db.transactions.deletedAt.isNull() &
        _db.transactions.type.equals(type.wire) &
        _db.transactions.transactionDate.isBetweenValues(
          dateOnly(from),
          dateOnly(to),
        );
    if (categoryId != null) {
      condition = condition & _db.transactions.categoryId.equals(categoryId);
    }
    final sum = _db.transactions.amountCents.sum();
    final q = _db.selectOnly(_db.transactions)
      ..addColumns([sum])
      ..where(condition);
    return (await q.getSingle()).read(sum) ?? 0;
  }

  Future<int> _sumMonth(
    DateTime start,
    DateTime end,
    LedgerType type, {
    String? categoryId,
  }) async {
    var condition =
        _db.transactions.userId.equals(_uid()) &
        _db.transactions.deletedAt.isNull() &
        _db.transactions.type.equals(type.wire) &
        _db.transactions.transactionDate.isBiggerOrEqualValue(dateOnly(start)) &
        _db.transactions.transactionDate.isSmallerThanValue(dateOnly(end));
    if (categoryId != null) {
      condition = condition & _db.transactions.categoryId.equals(categoryId);
    }
    final sum = _db.transactions.amountCents.sum();
    final q = _db.selectOnly(_db.transactions)
      ..addColumns([sum])
      ..where(condition);
    return (await q.getSingle()).read(sum) ?? 0;
  }

  Future<void> _deleteLocalFile(String? path) async {
    if (path == null) return;
    try {
      await File(path).delete();
    } on FileSystemException {
      // Already gone; nothing to clean up.
    }
  }
}
