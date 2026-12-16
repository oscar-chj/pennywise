import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pennywise/core/codecs.dart';
import 'package:pennywise/core/failures.dart';
import 'package:pennywise/data/local/app_database.dart';
import 'package:pennywise/data/remote/remotes.dart';
import 'package:pennywise/data/repositories/budget_repository.dart';
import 'package:pennywise/data/repositories/category_repository.dart';
import 'package:pennywise/data/repositories/receipt_repository.dart';
import 'package:pennywise/data/repositories/transaction_repository.dart';
import 'package:pennywise/domain/models.dart';
import 'package:pennywise/services/sync_gate.dart';

void main() {
  late AppDatabase db;
  late FakeAuth auth;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    auth = FakeAuth('user-1');
    // Force seeding before the tests run.
    await db.customSelect('select 1').get();
  });

  tearDown(() async => db.close());

  test('seeds the 22 predefined categories as synced', () async {
    final repo = CategoryRepository(
      db,
      FakeCategoriesRemote(),
      auth,
      SyncGate(() => true),
    );

    final categories = await repo.getCategories();
    expect(categories, hasLength(22));
    expect(categories.every((c) => c.isPredefined), isTrue);

    final row =
        await (db.select(db.categories)..where(
              (t) => t.id.equals('c0000000-0000-4000-8000-000000000001'),
            ))
            .getSingle();
    expect(row.syncStatus, 'synced');
  });

  test(
    'a pushed category is synced and its payload is server-shaped',
    () async {
      final remote = FakeCategoriesRemote();
      final repo = CategoryRepository(db, remote, auth, SyncGate(() => true));

      final category = await repo.createCategory(
        id: 'c1111111-1111-4111-8111-111111111111',
        name: ' Coffee ',
        type: LedgerType.expense,
        color: '#123ABC',
      );

      expect(category.name, 'Coffee');
      final row = await (db.select(
        db.categories,
      )..where((t) => t.id.equals(category.id))).getSingle();
      expect(row.syncStatus, 'synced');
      expect(row.userId, 'user-1');

      final payload = remote.inserted.single;
      expect(payload['name'], 'Coffee');
      expect(payload.containsKey('user_id'), isFalse);
      expect(payload.containsKey('sync_status'), isFalse);
    },
  );

  test(
    'offline writes stay pending and later writes skip the network',
    () async {
      final remote = FakeCategoriesRemote()..offline = true;
      final repo = CategoryRepository(db, remote, auth, SyncGate(() => true));

      final first = await repo.createCategory(
        id: 'c2222222-2222-4222-8222-222222222222',
        name: 'Offline',
        type: LedgerType.expense,
      );
      final second = await repo.createCategory(
        id: 'c3333333-3333-4333-8333-333333333333',
        name: 'Still offline',
        type: LedgerType.expense,
      );

      final rows = await (db.select(
        db.categories,
      )..where((t) => t.id.isIn([first.id, second.id]))).get();
      expect(rows.every((r) => r.syncStatus == 'pending'), isTrue);
      expect(remote.inserted, isEmpty);
    },
  );

  test('duplicate budgets are rejected locally', () async {
    final repo = BudgetRepository(
      db,
      FakeBudgetsRemote(),
      auth,
      SyncGate(() => true),
    );
    final month = DateTime.utc(2026, 12, 1);

    await repo.createBudget(
      id: 'b1111111-1111-4111-8111-111111111111',
      month: month,
      limitAmountCents: 50000,
    );

    expect(
      () => repo.createBudget(
        id: 'b2222222-2222-4222-8222-222222222222',
        month: month,
        limitAmountCents: 60000,
      ),
      throwsA(isA<ConflictFailure>()),
    );
  });

  test('deleteTransaction cascades to receipts and items locally', () async {
    final transactionId = 't1111111-1111-4111-8111-111111111111';
    final receiptId = 'r1111111-1111-4111-8111-111111111111';
    final itemId = 'i1111111-1111-4111-8111-111111111111';
    final now = timestamp(DateTime.now().toUtc());

    await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            id: transactionId,
            userId: 'user-1',
            type: LedgerType.expense.wire,
            amountCents: 1234,
            transactionDate: dateOnly(DateTime.utc(2026, 12, 14)),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.receipts)
        .insert(
          ReceiptsCompanion.insert(
            id: receiptId,
            userId: 'user-1',
            transactionId: Value(transactionId),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.receiptItems)
        .insert(
          ReceiptItemsCompanion.insert(
            id: itemId,
            receiptId: receiptId,
            name: 'Milk',
            priceCents: 350,
            createdAt: now,
            updatedAt: now,
          ),
        );

    final repo = TransactionRepository(
      db,
      FakeTransactionsRemote(),
      auth,
      SyncGate(() => true),
    );
    await repo.deleteTransaction(transactionId);

    final transaction = await (db.select(
      db.transactions,
    )..where((t) => t.id.equals(transactionId))).getSingle();
    final receipt = await (db.select(
      db.receipts,
    )..where((t) => t.id.equals(receiptId))).getSingle();
    final item = await (db.select(
      db.receiptItems,
    )..where((t) => t.id.equals(itemId))).getSingle();

    expect(transaction.deletedAt, isNotNull);
    expect(receipt.deletedAt, isNotNull);
    expect(item.deletedAt, isNotNull);
  });

  test(
    'uploadReceiptImage records storage_path and bumps updated_at',
    () async {
      final remote = FakeReceiptsRemote();
      final repo = ReceiptRepository(
        db,
        remote,
        FakeReceiptItemsRemote(),
        auth,
        SyncGate(() => true),
      );
      final dir = Directory.systemTemp.createTempSync('pennywise_test');
      final file = File('${dir.path}/receipt.jpg')..writeAsBytesSync([1, 2, 3]);

      final receipt = await repo.captureReceipt(
        id: 'r2222222-2222-4222-8222-222222222222',
        localPath: file.path,
      );
      final uploaded = await repo.uploadReceiptImage(
        id: receipt.id,
        localPath: file.path,
      );

      expect(uploaded.storagePath, 'user-1/${receipt.id}.jpg');
      expect(remote.uploadedPath, uploaded.storagePath);
      expect(remote.patches.last['storage_path'], uploaded.storagePath);
      expect(remote.patches.last.containsKey('updated_at'), isTrue);
      expect(uploaded.updatedAt.isBefore(receipt.updatedAt), isFalse);

      dir.deleteSync(recursive: true);
    },
  );
}

class FakeAuth implements AuthRemote {
  FakeAuth(this.id);

  String? id;

  @override
  AuthAccount? get currentUser => id == null ? null : AuthAccount(id: id!);

  @override
  String? get currentUserId => id;

  @override
  Stream<AuthAccount?> get authStateChanges => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeCategoriesRemote implements CategoriesRemote {
  final inserted = <Map<String, Object?>>[];
  bool offline = false;

  @override
  Future<void> insert(Map<String, Object?> row) async {
    if (offline) throw const OfflineFailure('offline');
    inserted.add(row);
  }

  @override
  Future<void> patch(String id, Map<String, Object?> changes) async {}

  @override
  Future<void> deleteCategory(String id, String? reassignTo) async {}
}

class FakeBudgetsRemote implements BudgetsRemote {
  @override
  Future<void> insert(Map<String, Object?> row) async {}

  @override
  Future<void> patch(String id, Map<String, Object?> changes) async {}
}

class FakeTransactionsRemote implements TransactionsRemote {
  @override
  Future<void> insert(Map<String, Object?> row) async {}

  @override
  Future<void> patch(String id, Map<String, Object?> changes) async {}

  @override
  Future<List<Map<String, dynamic>>> deleteTransaction(String id) async =>
      const [];

  @override
  Future<void> deleteObject(String path) async {}
}

class FakeReceiptsRemote implements ReceiptsRemote {
  String? uploadedPath;
  final patches = <Map<String, Object?>>[];

  @override
  Future<void> insert(Map<String, Object?> row) async {}

  @override
  Future<void> upload(String path, List<int> bytes) async {
    uploadedPath = path;
  }

  @override
  Future<void> patch(String id, Map<String, Object?> changes) async {
    patches.add(changes);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeReceiptItemsRemote implements ReceiptItemsRemote {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
