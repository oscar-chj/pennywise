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

class BudgetRepository with RemotePush {
  BudgetRepository(this._db, this._remote, this._auth, this.gate);

  final AppDatabase _db;
  final BudgetsRemote _remote;
  final AuthRemote _auth;
  @override
  final SyncGate gate;

  String _uid() {
    final uid = _auth.currentUserId;
    if (uid == null) throw const AuthFailure('not signed in');
    return uid;
  }

  Future<BudgetRow?> _local(String id) =>
      (_db.select(_db.budgets)..where(
            (t) =>
                t.id.equals(id) &
                t.userId.equals(_uid()) &
                t.deletedAt.isNull(),
          ))
          .getSingleOrNull();

  Future<BudgetRow?> _liveFor(
    String month,
    String? categoryId, {
    String? exceptId,
  }) async {
    final q = _db.select(_db.budgets)
      ..where(
        (t) =>
            t.userId.equals(_uid()) &
            t.month.equals(month) &
            t.deletedAt.isNull(),
      );
    if (categoryId == null) {
      q.where((t) => t.categoryId.isNull());
    } else {
      q.where((t) => t.categoryId.equals(categoryId));
    }
    if (exceptId != null) q.where((t) => t.id.equals(exceptId).not());
    return q.getSingleOrNull();
  }

  Future<void> _markSynced(String id) async {
    await (_db.update(_db.budgets)..where((t) => t.id.equals(id))).write(
      const BudgetsCompanion(syncStatus: Value('synced')),
    );
  }

  Future<Budget> createBudget({
    required String id,
    String? categoryId,
    required DateTime month,
    required int limitAmountCents,
    int alertThreshold = 80,
  }) async {
    requireFirstOfMonth(month);
    requirePositive(limitAmountCents, 'limit_amount');
    requireRange(alertThreshold, min: 1, max: 100, field: 'alert_threshold');
    final key = dateOnly(month);
    if (await _liveFor(key, categoryId) != null) {
      throw ConflictFailure('a budget already exists for $key');
    }

    final now = DateTime.now().toUtc();
    await _db
        .into(_db.budgets)
        .insert(
          BudgetsCompanion.insert(
            id: id,
            userId: _uid(),
            categoryId: Value(categoryId),
            month: key,
            limitAmountCents: limitAmountCents,
            alertThreshold: Value(alertThreshold),
            createdAt: timestamp(now),
            updatedAt: timestamp(now),
          ),
        );

    await push(
      () => _remote.insert({
        'id': id,
        'category_id': categoryId,
        'month': key,
        'limit_amount': centsToJson(limitAmountCents),
        'alert_threshold': alertThreshold,
        'created_at': timestamp(now),
        'updated_at': timestamp(now),
      }),
      () => _markSynced(id),
    );

    return (await _local(id))!.domain;
  }

  Future<List<Budget>> getBudgets({required DateTime month}) async {
    final rows =
        await (_db.select(_db.budgets)
              ..where(
                (t) =>
                    t.userId.equals(_uid()) &
                    t.month.equals(dateOnly(month)) &
                    t.deletedAt.isNull(),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.limitAmountCents)]))
            .get();
    return rows.map((r) => r.domain).toList();
  }

  /// Each budget with the month's spend; a null category means all expenses,
  /// same as `get_budget_progress`.
  Future<List<BudgetProgress>> getBudgetProgress({
    required DateTime month,
  }) async {
    final budgets = await getBudgets(month: month);
    final start = monthStart(month);
    final end = DateTime.utc(start.year, start.month + 1, 1);
    final result = <BudgetProgress>[];
    for (final budget in budgets) {
      result.add(
        BudgetProgress(
          budget: budget,
          spentCents: await _spent(start, end, budget.categoryId),
        ),
      );
    }
    return result;
  }

  Future<Budget> updateBudget({
    required String id,
    Optional<int> limitAmountCents = const Optional.absent(),
    Optional<int> alertThreshold = const Optional.absent(),
  }) async {
    if (await _local(id) == null) throw NotFoundFailure('budget $id not found');

    final now = DateTime.now().toUtc();
    var companion = BudgetsCompanion(
      updatedAt: Value(timestamp(now)),
      syncStatus: const Value('pending'),
    );
    final changes = <String, Object?>{'updated_at': timestamp(now)};

    if (limitAmountCents.isPresent) {
      requirePositive(limitAmountCents.value, 'limit_amount');
      companion = companion.copyWith(
        limitAmountCents: Value(limitAmountCents.value),
      );
      changes['limit_amount'] = centsToJson(limitAmountCents.value);
    }
    if (alertThreshold.isPresent) {
      requireRange(
        alertThreshold.value,
        min: 1,
        max: 100,
        field: 'alert_threshold',
      );
      companion = companion.copyWith(
        alertThreshold: Value(alertThreshold.value),
      );
      changes['alert_threshold'] = alertThreshold.value;
    }

    await (_db.update(
      _db.budgets,
    )..where((t) => t.id.equals(id))).write(companion);
    await push(() => _remote.patch(id, changes), () => _markSynced(id));
    return (await _local(id))!.domain;
  }

  Future<void> deleteBudget(String id) async {
    if (await _local(id) == null) throw NotFoundFailure('budget $id not found');
    final now = timestamp(DateTime.now().toUtc());
    await (_db.update(_db.budgets)..where((t) => t.id.equals(id))).write(
      BudgetsCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        syncStatus: const Value('pending'),
      ),
    );
    await push(
      () => _remote.patch(id, {'deleted_at': now, 'updated_at': now}),
      () => _markSynced(id),
    );
  }

  /// Local copy with fresh client ids, then each row is pushed (§6.4, §7.10).
  Future<int> copyBudgets({
    required DateTime fromMonth,
    required DateTime toMonth,
  }) async {
    final fromKey = dateOnly(monthStart(fromMonth));
    final toKey = dateOnly(monthStart(toMonth));
    if (fromKey == toKey) return 0;

    final source =
        await (_db.select(_db.budgets)..where(
              (t) =>
                  t.userId.equals(_uid()) &
                  t.month.equals(fromKey) &
                  t.deletedAt.isNull(),
            ))
            .get();

    var copied = 0;
    for (final budget in source) {
      if (await _liveFor(toKey, budget.categoryId) != null) continue;
      await createBudget(
        id: newId(),
        categoryId: budget.categoryId,
        month: monthStart(toMonth),
        limitAmountCents: budget.limitAmountCents,
        alertThreshold: budget.alertThreshold,
      );
      copied++;
    }
    return copied;
  }

  Future<int> _spent(DateTime start, DateTime end, String? categoryId) async {
    var condition =
        _db.transactions.userId.equals(_uid()) &
        _db.transactions.deletedAt.isNull() &
        _db.transactions.type.equals(LedgerType.expense.wire) &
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
}
