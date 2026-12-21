import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pennywise/core/codecs.dart';
import 'package:pennywise/core/failures.dart';
import 'package:pennywise/data/local/app_database.dart';
import 'package:pennywise/data/remote/remotes.dart';
import 'package:pennywise/data/repositories/auth_repository.dart';
import 'package:pennywise/data/repositories/receipt_repository.dart';
import 'package:pennywise/domain/models.dart';
import 'package:pennywise/services/sync_engine.dart';
import 'package:pennywise/services/sync_gate.dart';
import 'package:pennywise/services/sync_scheduler.dart';
import 'package:pennywise/services/sync_tables.dart';

void main() {
  late AppDatabase db;
  late FakeAuthRemote authRemote;
  late FakeSyncRemote remote;
  late ReceiptRepository receipts;
  late SyncEngine engine;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    authRemote = FakeAuthRemote('user-1');
    remote = FakeSyncRemote();
    final auth = AuthRepository(authRemote);
    final gate = SyncGate(() => authRemote.currentUserId != null);
    receipts = ReceiptRepository(
      db,
      FakeReceiptsRemote(),
      FakeReceiptItemsRemote(),
      authRemote,
      gate,
    );
    engine = SyncEngine(db: db, remote: remote, auth: auth, receipts: receipts);
    // Trigger category seeding before the tests run.
    await db.customSelect('select 1').get();
  });

  tearDown(() async => db.close());

  test('engine reports skipped when no user is signed in', () async {
    final noAuthRemote = FakeAuthRemote(null);
    final noAuth = SyncEngine(
      db: db,
      remote: remote,
      auth: AuthRepository(noAuthRemote),
      receipts: receipts,
    );
    expect(await noAuth.runCycle(), SyncOutcome.skipped);
    expect(remote.upserts, isEmpty);
    expect(remote.pulls, isEmpty);
  });

  test(
    'pushes pending rows in FK order with server-shaped wire rows',
    () async {
      await _insertPendingAll(db);

      expect(await engine.runCycle(), SyncOutcome.ok);
      expect(remote.upserts, syncTableNames);

      for (final batch in remote.upsertBatches) {
        for (final row in batch) {
          expect(row.containsKey('syncStatus'), isFalse);
          expect(row.containsKey('sync_status'), isFalse);
          expect(row.containsKey('user_id'), isFalse);
          expect(row.containsKey('updated_at'), isTrue);
        }
      }

      final savings = await (db.select(
        db.savingsSuggestions,
      )..where((t) => t.id.equals('savings-1'))).getSingle();
      expect(savings.syncStatus, 'synced');
      expect(savings.updatedAt, startsWith('2027-01-01'));
    },
  );

  test('pushes pending rows in batches of at most 500', () async {
    final now = timestamp(DateTime.utc(2026, 12, 16));
    await db.batch((b) {
      b.insertAll(db.savingsSuggestions, [
        for (var i = 0; i < 501; i++)
          SavingsSuggestionsCompanion.insert(
            id: 'batch-$i',
            userId: 'user-1',
            title: 'Title $i',
            description: 'Desc',
            suggestionType: 'alternative',
            estimatedSavingCents: 100,
            period: 'monthly',
            createdAt: now,
            updatedAt: now,
          ),
      ]);
    });

    expect(await engine.runCycle(), SyncOutcome.ok);
    expect(remote.upsertBatches.map((b) => b.length), [500, 1]);
    final pending = await (db.select(
      db.savingsSuggestions,
    )..where((t) => t.syncStatus.equals('pending'))).get();
    expect(pending, isEmpty);
  });

  test('pull skips a local row that is pending', () async {
    final now = timestamp(DateTime.utc(2026, 12, 16));
    await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            id: 'tx-1',
            userId: 'user-1',
            type: 'expense',
            amountCents: 100,
            transactionDate: '2026-12-16',
            createdAt: now,
            updatedAt: now,
            syncStatus: const Value('synced'),
          ),
        );

    final localEditTs = timestamp(DateTime.utc(2026, 12, 17, 1));
    remote.onPull = (table, call) async {
      if (table == 'transactions' && call.afterTs == null) {
        await (db.update(
          db.transactions,
        )..where((t) => t.id.equals('tx-1'))).write(
          TransactionsCompanion(
            note: const Value('local pending'),
            updatedAt: Value(localEditTs),
            syncStatus: const Value('pending'),
          ),
        );
      }
    };
    remote.pullResponder = (table, call) => table == 'transactions'
        ? [_serverTransactionRow(id: 'tx-1', note: 'server')]
        : const [];

    expect(await engine.runCycle(), SyncOutcome.ok);

    final row = await (db.select(
      db.transactions,
    )..where((t) => t.id.equals('tx-1'))).getSingle();
    expect(row.note, 'local pending');
    expect(row.updatedAt, localEditTs);
    expect(row.syncStatus, 'pending');
  });

  test(
    'pull advances cursor to max updated_at and overlaps by 5 seconds',
    () async {
      final t1 = DateTime.utc(2026, 12, 17, 1, 0, 0);
      final t2 = t1.add(const Duration(seconds: 2));
      var round = 0;
      remote.pullResponder = (table, call) {
        if (table != 'categories') return const [];
        if (round == 0) {
          return [
            _serverCategoryRow(id: 'cat-1', updatedAt: timestamp(t1)),
            _serverCategoryRow(id: 'cat-2', updatedAt: timestamp(t2)),
          ];
        }
        return const [];
      };

      expect(await engine.runCycle(), SyncOutcome.ok);
      final meta = await (db.select(
        db.syncMetadata,
      )..where((t) => t.sourceTable.equals('categories'))).getSingle();
      expect(meta.lastPulledAt, timestamp(t2));

      round = 1;
      remote.pulls.clear();
      expect(await engine.runCycle(), SyncOutcome.ok);
      final categoryPulls = remote.pulls
          .where((c) => c.table == 'categories' && c.afterTs == null)
          .toList();
      expect(categoryPulls, hasLength(1));
      expect(
        categoryPulls.single.updatedAtGte,
        timestamp(t2.subtract(const Duration(seconds: 5))),
      );
    },
  );

  test('pull uses keyset pagination until a page is short', () async {
    final base = DateTime.utc(2026, 12, 17, 2);
    final page = [
      for (var i = 0; i < 1000; i++)
        _serverCategoryRow(
          id: 'page-$i',
          updatedAt: timestamp(base.add(Duration(microseconds: i))),
        ),
    ];
    final calls = <PullCall>[];
    remote.pullResponder = (table, call) {
      if (table != 'categories') return const [];
      calls.add(call);
      return call.afterTs == null ? page : const [];
    };

    expect(await engine.runCycle(), SyncOutcome.ok);
    expect(calls, hasLength(2));
    expect(calls.first.limit, 1000);
    expect(
      calls[1].afterTs,
      timestamp(base.add(const Duration(microseconds: 999))),
    );
    expect(calls[1].afterId, 'page-999');
  });

  test('4xx marks rows failed and continues the queue', () async {
    await _insertPendingCategory(db, 'cat-fail');
    await _insertPendingSavings(db, 'savings-ok');
    remote.errors['categories'] = const ValidationFailure('bad row');

    expect(await engine.runCycle(), SyncOutcome.ok);

    final cat = await (db.select(
      db.categories,
    )..where((t) => t.id.equals('cat-fail'))).getSingle();
    final savings = await (db.select(
      db.savingsSuggestions,
    )..where((t) => t.id.equals('savings-ok'))).getSingle();
    expect(cat.syncStatus, 'failed');
    expect(savings.syncStatus, 'synced');
    expect(remote.upserts, contains('savings_suggestions'));
  });

  test('offline or 5xx keeps rows pending and stops the cycle', () async {
    await _insertPendingCategory(db, 'cat-offline');
    await _insertPendingSavings(db, 'savings-offline');
    remote.errors['categories'] = const OfflineFailure('offline');

    expect(await engine.runCycle(), SyncOutcome.retryLater);

    final cat = await (db.select(
      db.categories,
    )..where((t) => t.id.equals('cat-offline'))).getSingle();
    final savings = await (db.select(
      db.savingsSuggestions,
    )..where((t) => t.id.equals('savings-offline'))).getSingle();
    expect(cat.syncStatus, 'pending');
    expect(savings.syncStatus, 'pending');
    expect(remote.upserts, ['categories']);
    expect(remote.pulls, isEmpty);
  });

  test('AuthFailure stops push and pull', () async {
    await _insertPendingCategory(db, 'cat-auth');
    remote.errors['categories'] = const AuthFailure('expired');

    expect(await engine.runCycle(), SyncOutcome.authLost);

    final cat = await (db.select(
      db.categories,
    )..where((t) => t.id.equals('cat-auth'))).getSingle();
    expect(cat.syncStatus, 'pending');
    expect(remote.upserts, ['categories']);
    expect(remote.pulls, isEmpty);
  });

  test(
    'pushes receipt metadata first then uploads its pending image',
    () async {
      final dir = Directory.systemTemp.createTempSync('pennywise_sync_image');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/receipt.jpg')..writeAsBytesSync([1, 2, 3]);

      final receiptsRemote = FakeReceiptsRemote();
      final gate = SyncGate(() => authRemote.currentUserId != null);
      final localReceipts = ReceiptRepository(
        db,
        receiptsRemote,
        FakeReceiptItemsRemote(),
        authRemote,
        gate,
      );
      final localEngine = SyncEngine(
        db: db,
        remote: remote,
        auth: AuthRepository(authRemote),
        receipts: localReceipts,
      );
      final now = timestamp(DateTime.utc(2026, 12, 16));
      await db
          .into(db.receipts)
          .insert(
            ReceiptsCompanion.insert(
              id: 'receipt-1',
              userId: 'user-1',
              localPath: Value(file.path),
              createdAt: now,
              updatedAt: now,
            ),
          );

      expect(await localEngine.runCycle(), SyncOutcome.ok);

      expect(receiptsRemote.uploadedPath, 'user-1/receipt-1.jpg');
      final row = await (db.select(
        db.receipts,
      )..where((t) => t.id.equals('receipt-1'))).getSingle();
      expect(row.storagePath, 'user-1/receipt-1.jpg');
      expect(row.localPath, file.path);
      expect(row.syncStatus, 'synced');
      expect(remote.upserts.first, 'receipts');
    },
  );

  test('scheduler retries failed cycles with the configured backoff', () async {
    expect(SyncScheduler.defaultBackoff, const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(minutes: 1),
      Duration(minutes: 5),
    ]);
    await _insertPendingCategory(db, 'cat-backoff');
    remote.errors['categories'] = const OfflineFailure('offline');
    final scheduler = SyncScheduler(
      engine,
      backoff: const [Duration(milliseconds: 10), Duration(milliseconds: 20)],
      periodic: const Duration(hours: 1),
    );
    addTearDown(scheduler.stop);

    int attempts() =>
        remote.upserts.where((table) => table == 'categories').length;
    scheduler.start();
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (attempts() < 3 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    scheduler.stop();

    expect(attempts(), greaterThanOrEqualTo(3));
  });

  test('scheduler debounces writes after the debounce window', () async {
    final scheduler = SyncScheduler(
      engine,
      debounce: const Duration(milliseconds: 10),
      periodic: const Duration(hours: 1),
    );
    addTearDown(scheduler.stop);

    scheduler.notifyWrite();
    expect(remote.pulls, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(remote.pulls, isNotEmpty);
  });
}

Future<void> _insertPendingAll(AppDatabase db) async {
  final now = timestamp(DateTime.utc(2026, 12, 16));
  await db
      .into(db.profiles)
      .insert(
        ProfilesCompanion.insert(id: 'user-1', createdAt: now, updatedAt: now),
      );
  await db
      .into(db.categories)
      .insert(
        CategoriesCompanion.insert(
          id: 'cat-1',
          userId: const Value('user-1'),
          name: 'Custom',
          type: 'expense',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          id: 'tx-1',
          userId: 'user-1',
          type: 'expense',
          amountCents: 1234,
          transactionDate: '2026-12-16',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.budgets)
      .insert(
        BudgetsCompanion.insert(
          id: 'budget-1',
          userId: 'user-1',
          month: '2026-12-01',
          limitAmountCents: 50000,
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.receipts)
      .insert(
        ReceiptsCompanion.insert(
          id: 'receipt-1',
          userId: 'user-1',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.receiptItems)
      .insert(
        ReceiptItemsCompanion.insert(
          id: 'item-1',
          receiptId: 'receipt-1',
          name: 'Milk',
          priceCents: 350,
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.savingsSuggestions)
      .insert(
        SavingsSuggestionsCompanion.insert(
          id: 'savings-1',
          userId: 'user-1',
          title: 'Title',
          description: 'Desc',
          suggestionType: 'alternative',
          estimatedSavingCents: 100,
          period: 'monthly',
          createdAt: now,
          updatedAt: now,
        ),
      );
}

Future<void> _insertPendingCategory(AppDatabase db, String id) async {
  final now = timestamp(DateTime.utc(2026, 12, 16));
  await db
      .into(db.categories)
      .insert(
        CategoriesCompanion.insert(
          id: id,
          userId: const Value('user-1'),
          name: 'Pending $id',
          type: 'expense',
          createdAt: now,
          updatedAt: now,
        ),
      );
}

Future<void> _insertPendingSavings(AppDatabase db, String id) async {
  final now = timestamp(DateTime.utc(2026, 12, 16));
  await db
      .into(db.savingsSuggestions)
      .insert(
        SavingsSuggestionsCompanion.insert(
          id: id,
          userId: 'user-1',
          title: 'Title',
          description: 'Desc',
          suggestionType: 'alternative',
          estimatedSavingCents: 100,
          period: 'monthly',
          createdAt: now,
          updatedAt: now,
        ),
      );
}

Map<String, dynamic> _serverCategoryRow({
  required String id,
  required String updatedAt,
  String name = 'Pulled',
}) => {
  'id': id,
  'user_id': 'user-1',
  'name': name,
  'type': 'expense',
  'icon': null,
  'color': null,
  'created_at': updatedAt,
  'updated_at': updatedAt,
  'deleted_at': null,
};

Map<String, dynamic> _serverTransactionRow({
  required String id,
  required String note,
}) => {
  'id': id,
  'user_id': 'user-1',
  'type': 'expense',
  'amount': 1.0,
  'transaction_date': '2026-12-16',
  'category_id': null,
  'note': note,
  'created_at': timestamp(DateTime.utc(2027, 1, 1)),
  'updated_at': timestamp(DateTime.utc(2027, 1, 1)),
  'deleted_at': null,
};

class PullCall {
  PullCall(
    this.table,
    this.updatedAtGte,
    this.afterTs,
    this.afterId,
    this.limit,
  );

  final String table;
  final String? updatedAtGte;
  final String? afterTs;
  final String? afterId;
  final int limit;
}

class FakeAuthRemote implements AuthRemote {
  FakeAuthRemote(this.id);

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

class FakeSyncRemote implements SyncRemote {
  final upserts = <String>[];
  final upsertBatches = <List<Map<String, Object?>>>[];
  final pulls = <PullCall>[];
  final errors = <String, RepositoryFailure>{};
  final pages = <String, List<Map<String, dynamic>>>{};
  Future<void> Function(String table, PullCall call)? onPull;
  List<Map<String, dynamic>> Function(String table, PullCall call)?
  pullResponder;
  int _tick = 0;

  String _serverTs() =>
      timestamp(DateTime.utc(2027, 1, 1).add(Duration(microseconds: ++_tick)));

  @override
  Future<List<Map<String, dynamic>>> upsert(
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    upserts.add(table);
    upsertBatches.add(rows);
    final error = errors[table];
    if (error != null) throw error;
    return [
      for (final row in rows)
        {
          'user_id': 'user-1',
          ...Map<String, dynamic>.from(row),
          'updated_at': _serverTs(),
        },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> pull(
    String table, {
    String? updatedAtGte,
    String? afterTs,
    String? afterId,
    int limit = 1000,
  }) async {
    final call = PullCall(table, updatedAtGte, afterTs, afterId, limit);
    pulls.add(call);
    await onPull?.call(table, call);
    return pullResponder?.call(table, call) ?? pages[table] ?? const [];
  }
}

class FakeReceiptsRemote implements ReceiptsRemote {
  String? uploadedPath;
  final patches = <Map<String, Object?>>[];

  @override
  Future<void> upload(String path, List<int> bytes) async {
    uploadedPath = path;
  }

  @override
  Future<void> patch(String id, Map<String, Object?> changes) async {
    patches.add(changes);
  }

  @override
  Future<void> insert(Map<String, Object?> row) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeReceiptItemsRemote implements ReceiptItemsRemote {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
