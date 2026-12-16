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

class CategoryRepository with RemotePush {
  CategoryRepository(this._db, this._remote, this._auth, this.gate);

  final AppDatabase _db;
  final CategoriesRemote _remote;
  final AuthRemote _auth;
  @override
  final SyncGate gate;

  String _uid() {
    final uid = _auth.currentUserId;
    if (uid == null) throw const AuthFailure('not signed in');
    return uid;
  }

  Future<CategoryRow?> _local(String id) {
    final uid = _auth.currentUserId;
    return (_db.select(_db.categories)..where(
          (t) =>
              t.id.equals(id) &
              t.deletedAt.isNull() &
              (uid == null
                  ? t.userId.isNull()
                  : (t.userId.isNull() | t.userId.equals(uid))),
        ))
        .getSingleOrNull();
  }

  Future<void> _markSynced(String id) async {
    await (_db.update(_db.categories)..where((t) => t.id.equals(id))).write(
      const CategoriesCompanion(syncStatus: Value('synced')),
    );
  }

  /// Predefined categories plus the user's custom ones (§6.2).
  Future<List<Category>> getCategories({LedgerType? type}) async {
    final uid = _auth.currentUserId;
    final q = _db.select(_db.categories)
      ..where(
        (t) =>
            t.deletedAt.isNull() &
            (uid == null
                ? t.userId.isNull()
                : (t.userId.isNull() | t.userId.equals(uid))),
      )
      ..orderBy([(t) => OrderingTerm(expression: t.name)]);
    if (type != null) q.where((t) => t.type.equals(type.wire));
    return (await q.get()).map((r) => r.domain).toList();
  }

  Future<Category?> getCategoryById(String id) async =>
      (await _local(id))?.domain;

  Future<Category> createCategory({
    required String id,
    required String name,
    required LedgerType type,
    String? icon,
    String? color,
  }) async {
    final cleanName = requireText(name, field: 'name', max: 60);
    final cleanIcon = icon == null
        ? null
        : requireText(icon, field: 'icon', max: 60);
    final cleanColor = color == null ? null : requireHexColor(color);
    final now = DateTime.now().toUtc();

    await _db
        .into(_db.categories)
        .insert(
          CategoriesCompanion.insert(
            id: id,
            userId: Value(_uid()),
            name: cleanName,
            type: type.wire,
            icon: Value(cleanIcon),
            color: Value(cleanColor),
            createdAt: timestamp(now),
            updatedAt: timestamp(now),
          ),
        );

    await push(
      () => _remote.insert({
        'id': id,
        'name': cleanName,
        'type': type.wire,
        'icon': cleanIcon,
        'color': cleanColor,
        'created_at': timestamp(now),
        'updated_at': timestamp(now),
      }),
      () => _markSynced(id),
    );

    return (await _local(id))!.domain;
  }

  Future<Category> updateCategory({
    required String id,
    Optional<String> name = const Optional.absent(),
    Optional<LedgerType> type = const Optional.absent(),
    Optional<String?> icon = const Optional.absent(),
    Optional<String?> color = const Optional.absent(),
  }) async {
    final row = await _local(id);
    if (row == null) throw NotFoundFailure('category $id not found');
    if (row.userId == null) {
      throw const ForbiddenFailure('predefined categories are read-only');
    }

    final now = DateTime.now().toUtc();
    var companion = CategoriesCompanion(
      updatedAt: Value(timestamp(now)),
      syncStatus: const Value('pending'),
    );
    final changes = <String, Object?>{'updated_at': timestamp(now)};

    if (name.isPresent) {
      final cleanName = requireText(name.value, field: 'name', max: 60);
      companion = companion.copyWith(name: Value(cleanName));
      changes['name'] = cleanName;
    }
    if (type.isPresent) {
      companion = companion.copyWith(type: Value(type.value.wire));
      changes['type'] = type.value.wire;
    }
    if (icon.isPresent) {
      final cleanIcon = icon.value == null
          ? null
          : requireText(icon.value!, field: 'icon', max: 60);
      companion = companion.copyWith(icon: Value(cleanIcon));
      changes['icon'] = cleanIcon;
    }
    if (color.isPresent) {
      final cleanColor = color.value == null
          ? null
          : requireHexColor(color.value!);
      companion = companion.copyWith(color: Value(cleanColor));
      changes['color'] = cleanColor;
    }

    await (_db.update(
      _db.categories,
    )..where((t) => t.id.equals(id))).write(companion);
    await push(() => _remote.patch(id, changes), () => _markSynced(id));
    return (await _local(id))!.domain;
  }

  /// Custom only. Mirrors `delete_category`: transactions are reassigned or
  /// cleared, the category's budgets and mentions are cleaned up.
  Future<void> deleteCategory({
    required String id,
    String? reassignToId,
  }) async {
    final uid = _uid();
    final row = await _local(id);
    if (row == null) throw NotFoundFailure('category $id not found');
    if (row.userId == null) {
      throw const ForbiddenFailure('predefined categories cannot be deleted');
    }
    if (reassignToId == id) {
      throw const ValidationFailure(
        'cannot reassign to the category being deleted',
      );
    }

    final now = timestamp(DateTime.now().toUtc());
    await _db.transaction(() async {
      await (_db.update(
        _db.transactions,
      )..where((t) => t.userId.equals(uid) & t.categoryId.equals(id))).write(
        TransactionsCompanion(
          categoryId: Value(reassignToId),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
      await (_db.update(_db.budgets)..where(
            (t) =>
                t.userId.equals(uid) &
                t.categoryId.equals(id) &
                t.deletedAt.isNull(),
          ))
          .write(
            BudgetsCompanion(
              deletedAt: Value(now),
              updatedAt: Value(now),
              syncStatus: const Value('pending'),
            ),
          );
      await (_db.update(
        _db.receiptItems,
      )..where((t) => t.categoryId.equals(id))).write(
        ReceiptItemsCompanion(
          categoryId: const Value(null),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
      await (_db.update(
        _db.savingsSuggestions,
      )..where((t) => t.userId.equals(uid) & t.categoryId.equals(id))).write(
        SavingsSuggestionsCompanion(
          categoryId: const Value(null),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
      await (_db.update(_db.categories)..where((t) => t.id.equals(id))).write(
        CategoriesCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
    });

    // The touched rows stay pending on purpose: the RPC already applied the
    // same change server-side, and a later re-push is idempotent.
    await push(
      () => _remote.deleteCategory(id, reassignToId),
      () => _markSynced(id),
    );
  }
}
