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

class ReceiptItemRepository with RemotePush {
  ReceiptItemRepository(this._db, this._remote, this._auth, this.gate);

  final AppDatabase _db;
  final ReceiptItemsRemote _remote;
  final AuthRemote _auth;
  @override
  final SyncGate gate;

  String _uid() {
    final uid = _auth.currentUserId;
    if (uid == null) throw const AuthFailure('not signed in');
    return uid;
  }

  Future<ReceiptItemRow?> _local(String id) => (_db.select(
    _db.receiptItems,
  )..where((t) => t.id.equals(id) & t.deletedAt.isNull())).getSingleOrNull();

  Future<void> _markSynced(List<String> ids) async {
    await (_db.update(_db.receiptItems)..where((t) => t.id.isIn(ids))).write(
      const ReceiptItemsCompanion(syncStatus: Value('synced')),
    );
  }

  /// Bulk insert from AI or manual entry. Ownership is checked through the
  /// parent receipt, so the receipt must be visible locally.
  Future<List<ReceiptItem>> createReceiptItems({
    required String receiptId,
    required List<ReceiptItemDraft> items,
  }) async {
    if (items.isEmpty) return const [];
    final receipt =
        await (_db.select(_db.receipts)..where(
              (t) =>
                  t.id.equals(receiptId) &
                  t.userId.equals(_uid()) &
                  t.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (receipt == null) throw NotFoundFailure('receipt $receiptId not found');

    final now = timestamp(DateTime.now().toUtc());
    final companions = <ReceiptItemsCompanion>[];
    for (final item in items) {
      final name = requireText(item.name, field: 'name', max: 120);
      requireQuantity(item.quantity);
      requireNonNegative(item.priceCents, 'price');
      companions.add(
        ReceiptItemsCompanion.insert(
          id: item.id,
          receiptId: receiptId,
          name: name,
          quantity: Value(item.quantity),
          priceCents: item.priceCents,
          categoryId: Value(item.categoryId),
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    await _db.batch((b) => b.insertAll(_db.receiptItems, companions));

    final ids = items.map((i) => i.id).toList();
    await push(
      () => _remote.insertAll([
        for (final item in items)
          {
            'id': item.id,
            'receipt_id': receiptId,
            'name': item.name.trim(),
            'quantity': item.quantity == null
                ? null
                : quantityToJson(item.quantity!),
            'price': centsToJson(item.priceCents),
            'category_id': item.categoryId,
            'created_at': now,
            'updated_at': now,
          },
      ]),
      () => _markSynced(ids),
    );

    final rows =
        await (_db.select(_db.receiptItems)
              ..where((t) => t.id.isIn(ids))
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
            .get();
    return rows.map((r) => r.domain).toList();
  }

  Future<List<ReceiptItem>> getItemsByReceipt(String receiptId) async {
    final rows =
        await (_db.select(_db.receiptItems)
              ..where(
                (t) => t.receiptId.equals(receiptId) & t.deletedAt.isNull(),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
            .get();
    return rows.map((r) => r.domain).toList();
  }

  Future<ReceiptItem> updateReceiptItem({
    required String id,
    Optional<String> name = const Optional.absent(),
    Optional<double?> quantity = const Optional.absent(),
    Optional<int> priceCents = const Optional.absent(),
    Optional<String?> categoryId = const Optional.absent(),
  }) async {
    if (await _local(id) == null) throw NotFoundFailure('item $id not found');

    final now = timestamp(DateTime.now().toUtc());
    var companion = ReceiptItemsCompanion(
      updatedAt: Value(now),
      syncStatus: const Value('pending'),
    );
    final changes = <String, Object?>{'updated_at': now};

    if (name.isPresent) {
      final value = requireText(name.value, field: 'name', max: 120);
      companion = companion.copyWith(name: Value(value));
      changes['name'] = value;
    }
    if (quantity.isPresent) {
      requireQuantity(quantity.value);
      companion = companion.copyWith(quantity: Value(quantity.value));
      changes['quantity'] = quantity.value == null
          ? null
          : quantityToJson(quantity.value!);
    }
    if (priceCents.isPresent) {
      requireNonNegative(priceCents.value, 'price');
      companion = companion.copyWith(priceCents: Value(priceCents.value));
      changes['price'] = centsToJson(priceCents.value);
    }
    if (categoryId.isPresent) {
      companion = companion.copyWith(categoryId: Value(categoryId.value));
      changes['category_id'] = categoryId.value;
    }

    await (_db.update(
      _db.receiptItems,
    )..where((t) => t.id.equals(id))).write(companion);
    await push(() => _remote.patch(id, changes), () => _markSynced([id]));
    return (await _local(id))!.domain;
  }

  Future<void> deleteReceiptItem(String id) async {
    if (await _local(id) == null) throw NotFoundFailure('item $id not found');
    final now = timestamp(DateTime.now().toUtc());

    await (_db.update(_db.receiptItems)..where((t) => t.id.equals(id))).write(
      ReceiptItemsCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        syncStatus: const Value('pending'),
      ),
    );
    await push(
      () => _remote.patch(id, {'deleted_at': now, 'updated_at': now}),
      () => _markSynced([id]),
    );
  }
}
