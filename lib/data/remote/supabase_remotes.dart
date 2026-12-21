import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/failures.dart';
import '../../domain/models.dart';
import 'remotes.dart';

/// Thin Supabase implementation of the remote interfaces. Every SDK call is
/// wrapped by [_guard] so repositories only ever see [RepositoryFailure].
///
/// Row writes are upserts on `id`: the sync engine can push the same row while
/// a repository's own call is in flight, and an upsert makes that idempotent
/// instead of a `23505` the caller cannot act on (§8).
class SupabaseAuthRemote implements AuthRemote {
  SupabaseAuthRemote(this._client);

  final SupabaseClient _client;

  @override
  AuthAccount? get currentUser {
    final user = _client.auth.currentUser;
    return user == null ? null : AuthAccount(id: user.id, email: user.email);
  }

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  Stream<AuthAccount?> get authStateChanges =>
      _client.auth.onAuthStateChange.map((state) {
        final user = state.session?.user;
        return user == null
            ? null
            : AuthAccount(id: user.id, email: user.email);
      });

  @override
  Future<void> signUp({
    required String email,
    required String password,
    String? displayName,
  }) => _guard(() async {
    await _client.auth.signUp(
      email: email,
      password: password,
      data: displayName == null ? null : {'display_name': displayName},
    );
  });

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) => _guard(() async {
    await _client.auth.signInWithPassword(email: email, password: password);
  });

  @override
  Future<void> signOut() => _guard(() => _client.auth.signOut());

  @override
  Future<void> resetPassword(String email) =>
      _guard(() => _client.auth.resetPasswordForEmail(email));

  @override
  Future<void> updateUser({
    String? email,
    String? password,
    String? displayName,
  }) => _guard(() async {
    await _client.auth.updateUser(
      UserAttributes(
        email: email,
        password: password,
        data: displayName == null ? null : {'display_name': displayName},
      ),
    );
  });
}

class SupabaseProfilesRemote implements ProfilesRemote {
  SupabaseProfilesRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<Map<String, dynamic>?> fetch(String id) => _guard(
    () => _client.from('profiles').select().eq('id', id).maybeSingle(),
  );

  @override
  Future<void> insert(Map<String, Object?> row) => _guard(() async {
    await _client.from('profiles').upsert(row, onConflict: 'id');
  });

  @override
  Future<void> patch(String id, Map<String, Object?> changes) =>
      _guard(() async {
        await _client.from('profiles').update(changes).eq('id', id);
      });

  @override
  Future<void> deleteAccount() => _guard(() async {
    await _client.functions.invoke('delete-account');
  });
}

class SupabaseCategoriesRemote implements CategoriesRemote {
  SupabaseCategoriesRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<void> insert(Map<String, Object?> row) => _guard(() async {
    await _client.from('categories').upsert(row, onConflict: 'id');
  });

  @override
  Future<void> patch(String id, Map<String, Object?> changes) =>
      _guard(() async {
        await _client.from('categories').update(changes).eq('id', id);
      });

  @override
  Future<void> deleteCategory(String id, String? reassignTo) =>
      _guard(() async {
        await _client.rpc<dynamic>(
          'delete_category',
          params: {'p_id': id, 'p_reassign_to': reassignTo},
        );
      });
}

class SupabaseTransactionsRemote implements TransactionsRemote {
  SupabaseTransactionsRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<void> insert(Map<String, Object?> row) => _guard(() async {
    await _client.from('transactions').upsert(row, onConflict: 'id');
  });

  @override
  Future<void> patch(String id, Map<String, Object?> changes) =>
      _guard(() async {
        await _client.from('transactions').update(changes).eq('id', id);
      });

  @override
  Future<List<Map<String, dynamic>>> deleteTransaction(String id) =>
      _guard(() async {
        final result = await _client.rpc<dynamic>(
          'delete_transaction',
          params: {'p_id': id},
        );
        return _rows(result);
      });

  @override
  Future<void> deleteObject(String path) => _guard(() async {
    await _client.storage.from('receipts').remove([path]);
  });
}

class SupabaseBudgetsRemote implements BudgetsRemote {
  SupabaseBudgetsRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<void> insert(Map<String, Object?> row) => _guard(() async {
    await _client.from('budgets').upsert(row, onConflict: 'id');
  });

  @override
  Future<void> patch(String id, Map<String, Object?> changes) =>
      _guard(() async {
        await _client.from('budgets').update(changes).eq('id', id);
      });
}

class SupabaseReceiptsRemote implements ReceiptsRemote {
  SupabaseReceiptsRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<Map<String, dynamic>?> fetchById(String id) => _guard(
    () => _client.from('receipts').select().eq('id', id).maybeSingle(),
  );

  @override
  Future<void> insert(Map<String, Object?> row) => _guard(() async {
    await _client.from('receipts').upsert(row, onConflict: 'id');
  });

  @override
  Future<void> patch(String id, Map<String, Object?> changes) =>
      _guard(() async {
        await _client.from('receipts').update(changes).eq('id', id);
      });

  @override
  Future<void> upload(String path, List<int> bytes) => _guard(() async {
    await _client.storage
        .from('receipts')
        .uploadBinary(
          path,
          Uint8List.fromList(bytes),
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: true,
          ),
        );
  });

  @override
  Future<String> signedUrl(String path, int expiresInSeconds) => _guard(
    () => _client.storage
        .from('receipts')
        .createSignedUrl(path, expiresInSeconds),
  );

  @override
  Future<void> deleteObject(String path) => _guard(() async {
    await _client.storage.from('receipts').remove([path]);
  });

  @override
  Future<void> deleteReceipt(String id) => _guard(() async {
    await _client.rpc<dynamic>('delete_receipt', params: {'p_id': id});
  });

  @override
  Future<void> invokeProcessReceipt(String id) => _guard(() async {
    await _client.functions.invoke('process-receipt', body: {'receipt_id': id});
  });
}

class SupabaseReceiptItemsRemote implements ReceiptItemsRemote {
  SupabaseReceiptItemsRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Map<String, dynamic>>> fetchByReceipt(String receiptId) =>
      _guard(() async {
        final rows = await _client
            .from('receipt_items')
            .select()
            .eq('receipt_id', receiptId)
            .isFilter('deleted_at', null)
            .order('created_at');
        return [for (final row in rows) Map<String, dynamic>.from(row)];
      });

  @override
  Future<void> insertAll(List<Map<String, Object?>> rows) => _guard(() async {
    await _client.from('receipt_items').upsert(rows, onConflict: 'id');
  });

  @override
  Future<void> patch(String id, Map<String, Object?> changes) =>
      _guard(() async {
        await _client.from('receipt_items').update(changes).eq('id', id);
      });
}

class SupabaseSavingsRemote implements SavingsRemote {
  SupabaseSavingsRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(SuggestionStatus status) =>
      _guard(() async {
        final rows = await _client
            .from('savings_suggestions')
            .select()
            .eq('status', status.wire)
            .isFilter('deleted_at', null)
            .order('estimated_saving', ascending: false);
        return [for (final row in rows) Map<String, dynamic>.from(row)];
      });

  @override
  Future<void> insertAll(List<Map<String, Object?>> rows) => _guard(() async {
    await _client.from('savings_suggestions').upsert(rows, onConflict: 'id');
  });

  @override
  Future<void> patch(String id, Map<String, Object?> changes) =>
      _guard(() async {
        await _client.from('savings_suggestions').update(changes).eq('id', id);
      });

  @override
  Future<void> patchWhereStatus(
    SuggestionStatus? status,
    Map<String, Object?> changes,
  ) => _guard(() async {
    var query = _client.from('savings_suggestions').update(changes);
    if (status != null) query = query.eq('status', status.wire);
    await query.isFilter('deleted_at', null);
  });

  @override
  Future<void> invokeGenerate(int? monthsBack) => _guard(() async {
    await _client.functions.invoke(
      'generate-savings',
      body: {'months_back': monthsBack},
    );
  });
}

/// The sync engine's transport. Table names come from `sync_tables.dart`; RLS
/// decides what a user can read or write, so there is no user filter here.
class SupabaseSyncRemote implements SyncRemote {
  SupabaseSyncRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Map<String, dynamic>>> pull(
    String table, {
    String? updatedAtGte,
    String? afterTs,
    String? afterId,
    int limit = 1000,
  }) => _guard(() async {
    var query = _client.from(table).select();
    if (afterTs != null) {
      // Keyset, not offset: a bulk push stamps many rows with one timestamp,
      // so offset paging can skip rows that shifted under the cursor.
      query = query.or(
        'updated_at.gt.$afterTs,and(updated_at.eq.$afterTs,id.gt.$afterId)',
      );
    } else if (updatedAtGte != null) {
      query = query.gte('updated_at', updatedAtGte);
    }
    final rows = await query.order('updated_at').order('id').limit(limit);
    return [for (final row in rows) Map<String, dynamic>.from(row)];
  });

  @override
  Future<List<Map<String, dynamic>>> upsert(
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return const [];
    return _guard(() async {
      final stored = await _client
          .from(table)
          .upsert(rows, onConflict: 'id')
          .select();
      return [for (final row in stored) Map<String, dynamic>.from(row)];
    });
  }
}

Future<T> _guard<T>(Future<T> Function() body) async {
  try {
    return await body();
  } catch (error) {
    throw mapException(error);
  }
}

List<Map<String, dynamic>> _rows(dynamic result) => [
  for (final row in (result as List? ?? const []))
    Map<String, dynamic>.from(row as Map),
];
