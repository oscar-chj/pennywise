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

class ReceiptRepository with RemotePush {
  ReceiptRepository(
    this._db,
    this._remote,
    this._itemsRemote,
    this._auth,
    this.gate,
  );

  final AppDatabase _db;
  final ReceiptsRemote _remote;
  final ReceiptItemsRemote _itemsRemote;
  final AuthRemote _auth;
  @override
  final SyncGate gate;

  String _uid() {
    final uid = _auth.currentUserId;
    if (uid == null) throw const AuthFailure('not signed in');
    return uid;
  }

  Future<ReceiptRow?> _local(String id) =>
      (_db.select(_db.receipts)..where(
            (t) =>
                t.id.equals(id) &
                t.userId.equals(_uid()) &
                t.deletedAt.isNull(),
          ))
          .getSingleOrNull();

  Future<void> _markSynced(String id, String sentTs) async {
    await (_db.update(_db.receipts)..where(
          (t) => t.id.equals(id) & t.updatedAt.equals(sentTs),
        ))
        .write(const ReceiptsCompanion(syncStatus: Value('synced')));
  }

  /// Offline-safe: only the row is created; the image follows with
  /// `uploadReceiptImage` (§6.5).
  Future<Receipt> captureReceipt({
    required String id,
    required String localPath,
    String? transactionId,
  }) async {
    final path = requireText(localPath, field: 'local_path', max: 4096);
    final now = DateTime.now().toUtc();

    await _db
        .into(_db.receipts)
        .insert(
          ReceiptsCompanion.insert(
            id: id,
            userId: _uid(),
            transactionId: Value(transactionId),
            localPath: Value(path),
            createdAt: timestamp(now),
            updatedAt: timestamp(now),
          ),
        );

    final row = (await _local(id))!;
    await push(
      () => _remote.insert(receiptWire(row)),
      () => _markSynced(id, row.updatedAt),
    );

    return row.domain;
  }

  /// Uploads, then records `storage_path` and marks the row pending. The
  /// server stamps `updated_at`; there is no client-side clock comparison.
  Future<Receipt> uploadReceiptImage({
    required String id,
    required String localPath,
  }) async {
    final receipt = await _local(id);
    if (receipt == null) throw NotFoundFailure('receipt $id not found');

    final List<int> bytes;
    try {
      bytes = await File(localPath).readAsBytes();
    } on FileSystemException catch (error) {
      throw ValidationFailure('receipt image is not readable', error);
    }

    final storagePath = '${_uid()}/$id.jpg';
    await _remote.upload(storagePath, bytes);

    final now = timestamp(DateTime.now().toUtc());
    await (_db.update(_db.receipts)..where((t) => t.id.equals(id))).write(
      ReceiptsCompanion(
        storagePath: Value(storagePath),
        updatedAt: Value(now),
        syncStatus: const Value('pending'),
      ),
    );
    await push(
      () => _remote.patch(id, {'storage_path': storagePath, 'updated_at': now}),
      () => _markSynced(id, now),
    );

    return (await _local(id))!.domain;
  }

  Future<List<Receipt>> getReceiptsByTransaction(String transactionId) async {
    final rows =
        await (_db.select(_db.receipts)
              ..where(
                (t) =>
                    t.transactionId.equals(transactionId) &
                    t.userId.equals(_uid()) &
                    t.deletedAt.isNull(),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
            .get();
    return rows.map((r) => r.domain).toList();
  }

  /// Storage signed URL. The caller should prefer `local_path` when the image
  /// is still on the device (§6.5).
  Future<String> getReceiptImageUrl({
    required String storagePath,
    int expiresInSeconds = 3600,
  }) => _remote.signedUrl(storagePath, expiresInSeconds);

  Future<List<Receipt>> getPendingOcrReceipts() async {
    final rows =
        await (_db.select(_db.receipts)
              ..where(
                (t) =>
                    t.ocrStatus.equals(OcrStatus.pending.wire) &
                    t.userId.equals(_uid()) &
                    t.deletedAt.isNull(),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
            .get();
    return rows.map((r) => r.domain).toList();
  }

  Future<Receipt> attachReceipt({
    required String id,
    String? transactionId,
  }) async {
    if (await _local(id) == null) {
      throw NotFoundFailure('receipt $id not found');
    }
    final now = timestamp(DateTime.now().toUtc());

    await (_db.update(_db.receipts)..where((t) => t.id.equals(id))).write(
      ReceiptsCompanion(
        transactionId: Value(transactionId),
        updatedAt: Value(now),
        syncStatus: const Value('pending'),
      ),
    );
    await push(
      () => _remote.patch(id, {
        'transaction_id': transactionId,
        'updated_at': now,
      }),
      () => _markSynced(id, now),
    );

    return (await _local(id))!.domain;
  }

  Future<Receipt> updateOcrResult({
    required String id,
    required OcrStatus ocrStatus,
    Optional<String?> merchant = const Optional.absent(),
    Optional<DateTime?> extractedDate = const Optional.absent(),
    Optional<int?> extractedTotalCents = const Optional.absent(),
  }) async {
    if (await _local(id) == null) {
      throw NotFoundFailure('receipt $id not found');
    }

    final now = timestamp(DateTime.now().toUtc());
    var companion = ReceiptsCompanion(
      ocrStatus: Value(ocrStatus.wire),
      updatedAt: Value(now),
      syncStatus: const Value('pending'),
    );
    final changes = <String, Object?>{
      'ocr_status': ocrStatus.wire,
      'updated_at': now,
    };

    if (merchant.isPresent) {
      final value = merchant.value == null
          ? null
          : requireText(merchant.value!, field: 'merchant', max: 120);
      companion = companion.copyWith(merchant: Value(value));
      changes['merchant'] = value;
    }
    if (extractedDate.isPresent) {
      final value = extractedDate.value == null
          ? null
          : dateOnly(extractedDate.value!);
      companion = companion.copyWith(extractedDate: Value(value));
      changes['extracted_date'] = value;
    }
    if (extractedTotalCents.isPresent) {
      final value = extractedTotalCents.value;
      if (value != null) requireNonNegative(value, 'extracted_total');
      companion = companion.copyWith(extractedTotalCents: Value(value));
      changes['extracted_total'] = value == null ? null : centsToJson(value);
    }

    await (_db.update(
      _db.receipts,
    )..where((t) => t.id.equals(id))).write(companion);
    await push(() => _remote.patch(id, changes), () => _markSynced(id, now));
    return (await _local(id))!.domain;
  }

  /// Mirrors `delete_receipt`: items and the row locally, then the RPC; the
  /// Storage object and local file are removed best-effort.
  Future<void> deleteReceipt(String id) async {
    final receipt = await _local(id);
    if (receipt == null) throw NotFoundFailure('receipt $id not found');
    final now = timestamp(DateTime.now().toUtc());

    await _db.transaction(() async {
      await (_db.update(
        _db.receiptItems,
      )..where((t) => t.receiptId.equals(id) & t.deletedAt.isNull())).write(
        ReceiptItemsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
      await (_db.update(_db.receipts)..where((t) => t.id.equals(id))).write(
        ReceiptsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          syncStatus: const Value('pending'),
        ),
      );
    });

    await _deleteLocalFile(receipt.localPath);

    await push(
      () async {
        final path = receipt.storagePath;
        if (path != null) {
          try {
            await _remote.deleteObject(path);
          } on RepositoryFailure {
            // Best effort: a missing object must not block the row delete.
          }
        }
        await _remote.deleteReceipt(id);
      },
      () async {
        await _db.transaction(() async {
          await (_db.update(_db.receipts)..where(
                (t) => t.id.equals(id) & t.updatedAt.equals(now),
              ))
              .write(const ReceiptsCompanion(syncStatus: Value('synced')));
          await (_db.update(_db.receiptItems)..where(
                (t) => t.receiptId.equals(id) & t.updatedAt.equals(now),
              ))
              .write(const ReceiptItemsCompanion(syncStatus: Value('synced')));
        });
      },
    );
  }

  /// Runs the Edge Function, then pulls the receipt and items it wrote so the
  /// UI sees the result without a full sync (§7.6).
  Future<Receipt> processReceipt(String id) async {
    if (await _local(id) == null) {
      throw NotFoundFailure('receipt $id not found');
    }

    await _remote.invokeProcessReceipt(id);

    final row = await _remote.fetchById(id);
    if (row == null) throw NotFoundFailure('receipt $id disappeared');
    final items = await _itemsRemote.fetchByReceipt(id);

    await _db.transaction(() async {
      await (_db.update(
        _db.receiptItems,
      )..where((t) => t.receiptId.equals(id) & t.deletedAt.isNull())).write(
        ReceiptItemsCompanion(
          deletedAt: Value(timestamp(DateTime.now().toUtc())),
          updatedAt: Value(timestamp(DateTime.now().toUtc())),
          syncStatus: const Value('pending'),
        ),
      );
      await _db
          .into(_db.receipts)
          .insertOnConflictUpdate(receiptCompanion(row));
      if (items.isNotEmpty) {
        await _db.batch(
          (b) => b.insertAllOnConflictUpdate(
            _db.receiptItems,
            items.map(receiptItemCompanion).toList(),
          ),
        );
      }
    });

    return (await _local(id))!.domain;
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
