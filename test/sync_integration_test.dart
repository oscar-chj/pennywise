import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pennywise/core/optional.dart';
import 'package:pennywise/data/local/app_database.dart';
import 'package:pennywise/data/remote/supabase_remotes.dart';
import 'package:pennywise/data/repositories/auth_repository.dart';
import 'package:pennywise/data/repositories/category_repository.dart';
import 'package:pennywise/data/repositories/receipt_repository.dart';
import 'package:pennywise/domain/models.dart';
import 'package:pennywise/services/sync_engine.dart';
import 'package:pennywise/services/sync_gate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
const _email = String.fromEnvironment('SUPABASE_TEST_EMAIL');
const _password = String.fromEnvironment('SUPABASE_TEST_PASSWORD');

void main() {
  final skipReason = _url.isEmpty || _anonKey.isEmpty
      ? 'Set --dart-define=SUPABASE_URL=... and --dart-define=SUPABASE_ANON_KEY=...'
      : null;

  group('sync integration', () {
    var started = false;
    late Directory tempDir;
    late SupabaseClient clientA;
    late SupabaseClient clientB;
    late _Device a;
    late _Device b;
    late String dbPathB;
    late String email;
    late String password;
    late bool throwaway;

    setUpAll(() async {
      if (skipReason != null) return;
      tempDir = Directory.systemTemp.createTempSync('pennywise_sync');
      clientA = SupabaseClient(
        _url,
        _anonKey,
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
        ),
      );
      clientB = SupabaseClient(
        _url,
        _anonKey,
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
        ),
      );
      email = _email.isNotEmpty
          ? _email
          : 'sync-${DateTime.now().microsecondsSinceEpoch}@example.com';
      password = _password.isNotEmpty ? _password : 'pennywise-sync-test';
      throwaway = _email.isEmpty;

      if (throwaway) {
        await clientA.auth.signUp(email: email, password: password);
      }
      if (clientA.auth.currentSession == null) {
        await clientA.auth.signInWithPassword(email: email, password: password);
      }
      await clientB.auth.signInWithPassword(email: email, password: password);

      a = _Device.open(clientA, '${tempDir.path}/a.db');
      dbPathB = '${tempDir.path}/b.db';
      b = _Device.open(clientB, dbPathB);
      started = true;
    });

    tearDownAll(() async {
      if (!started) return;
      await a.db.close();
      await b.db.close();
      if (throwaway && clientA.auth.currentSession != null) {
        try {
          await clientA.functions.invoke('delete-account');
        } on Object {
          // Best effort cleanup for a throwaway user.
        }
      }
      await clientA.auth.signOut();
      await clientB.auth.signOut();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('later push wins, devices converge, soft delete propagates, cursor survives reopen', () async {
      // Avoid collisions when a reusable test user is passed in.
      final hex = DateTime.now().toUtc().microsecondsSinceEpoch.toRadixString(
        16,
      );
      final tail = hex.substring(hex.length - 12).padLeft(12, '0');
      final categoryId = 'c1000000-0000-4000-8000-$tail';

      await a.engine.runCycle();
      await b.engine.runCycle();

      await a.categories.createCategory(
        id: categoryId,
        name: 'Sync Original',
        type: LedgerType.expense,
      );
      expect(await a.engine.runCycle(), SyncOutcome.ok);
      expect(await b.engine.runCycle(), SyncOutcome.ok);
      expect((await b.category(categoryId))?.name, 'Sync Original');

      // Both devices edit locally; A pushes first, B pushes later.
      await a.categories.updateCategory(
        id: categoryId,
        name: const Optional.value('From A'),
      );
      await b.categories.updateCategory(
        id: categoryId,
        name: const Optional.value('From B'),
      );
      expect(await a.engine.runCycle(), SyncOutcome.ok);
      expect(await b.engine.runCycle(), SyncOutcome.ok);
      expect(await a.engine.runCycle(), SyncOutcome.ok);
      expect((await a.category(categoryId))?.name, 'From B');
      expect((await b.category(categoryId))?.name, 'From B');

      // Soft delete propagates to the other device.
      await a.categories.deleteCategory(id: categoryId);
      expect(await a.engine.runCycle(), SyncOutcome.ok);
      expect(await b.engine.runCycle(), SyncOutcome.ok);
      expect((await b.category(categoryId))?.deletedAt, isNotNull);
      expect((await a.category(categoryId))?.deletedAt, isNotNull);

      // Cursor survives closing and reopening the local database.
      final cursorBefore = await b.cursor('categories');
      expect(cursorBefore, isNotNull);
      await b.db.close();
      b = _Device.open(clientB, dbPathB);
      expect(await b.cursor('categories'), cursorBefore);
      expect(await b.engine.runCycle(), SyncOutcome.ok);
      expect(await b.cursor('categories'), isNotNull);
    });
  }, skip: skipReason);
}

class _Device {
  _Device._(
    this.db,
    this.authRemote,
    this.auth,
    this.gate,
    this.engine,
    this.categories,
  );

  final AppDatabase db;
  final SupabaseAuthRemote authRemote;
  final AuthRepository auth;
  final SyncGate gate;
  final SyncEngine engine;
  final CategoryRepository categories;

  static _Device open(SupabaseClient client, String path) {
    final db = AppDatabase.forTesting(NativeDatabase(File(path)));
    final authRemote = SupabaseAuthRemote(client);
    final auth = AuthRepository(authRemote);
    // Keep repository inline pushes off so the engine owns all network writes.
    final gate = SyncGate(() => false);
    final receipts = ReceiptRepository(
      db,
      SupabaseReceiptsRemote(client),
      SupabaseReceiptItemsRemote(client),
      authRemote,
      gate,
    );
    final engine = SyncEngine(
      db: db,
      remote: SupabaseSyncRemote(client),
      auth: auth,
      receipts: receipts,
    );
    final categories = CategoryRepository(
      db,
      SupabaseCategoriesRemote(client),
      authRemote,
      gate,
    );
    return _Device._(db, authRemote, auth, gate, engine, categories);
  }

  Future<CategoryRow?> category(String id) => (db.select(
    db.categories,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<String?> cursor(String table) async {
    final row = await (db.select(
      db.syncMetadata,
    )..where((t) => t.sourceTable.equals(table))).getSingleOrNull();
    return row?.lastPulledAt;
  }
}
