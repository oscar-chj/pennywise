import '../../domain/models.dart';

/// The calls the repositories make. The sync engine has its own cross-table
/// seam, [SyncRemote], because sync is not per-repository work (§7.9, §8).

/// One page of a pull or a batch upsert. The engine owns cursors and the
/// per-table row shapes; this only moves rows.
abstract class SyncRemote {
  Future<List<Map<String, dynamic>>> pull(
    String table, {
    String? updatedAtGte,
    String? afterTs,
    String? afterId,
    int limit = 1000,
  });

  Future<List<Map<String, dynamic>>> upsert(
    String table,
    List<Map<String, Object?>> rows,
  );
}

abstract class ProfilesRemote {
  Future<Map<String, dynamic>?> fetch(String id);
  Future<void> insert(Map<String, Object?> row);
  Future<void> patch(String id, Map<String, Object?> changes);
  Future<void> deleteAccount();
}

abstract class CategoriesRemote {
  Future<void> insert(Map<String, Object?> row);
  Future<void> patch(String id, Map<String, Object?> changes);
  Future<void> deleteCategory(String id, String? reassignTo);
}

abstract class TransactionsRemote {
  Future<void> insert(Map<String, Object?> row);
  Future<void> patch(String id, Map<String, Object?> changes);
  Future<List<Map<String, dynamic>>> deleteTransaction(String id);
  Future<void> deleteObject(String path);
}

abstract class BudgetsRemote {
  Future<void> insert(Map<String, Object?> row);
  Future<void> patch(String id, Map<String, Object?> changes);
}

abstract class ReceiptsRemote {
  Future<Map<String, dynamic>?> fetchById(String id);
  Future<void> insert(Map<String, Object?> row);
  Future<void> patch(String id, Map<String, Object?> changes);
  Future<void> upload(String path, List<int> bytes);
  Future<String> signedUrl(String path, int expiresInSeconds);
  Future<void> deleteObject(String path);
  Future<void> deleteReceipt(String id);
  Future<void> invokeProcessReceipt(String id);
}

abstract class ReceiptItemsRemote {
  Future<List<Map<String, dynamic>>> fetchByReceipt(String receiptId);
  Future<void> insertAll(List<Map<String, Object?>> rows);
  Future<void> patch(String id, Map<String, Object?> changes);
}

abstract class SavingsRemote {
  Future<List<Map<String, dynamic>>> fetchByStatus(SuggestionStatus status);
  Future<void> insertAll(List<Map<String, Object?>> rows);
  Future<void> patch(String id, Map<String, Object?> changes);
  Future<void> patchWhereStatus(
    SuggestionStatus? status,
    Map<String, Object?> changes,
  );
  Future<void> invokeGenerate(int? monthsBack);
}

abstract class AuthRemote {
  AuthAccount? get currentUser;
  String? get currentUserId;
  Stream<AuthAccount?> get authStateChanges;
  Future<void> signUp({
    required String email,
    required String password,
    String? displayName,
  });
  Future<void> signInWithPassword({
    required String email,
    required String password,
  });
  Future<void> signOut();
  Future<void> resetPassword(String email);
  Future<void> updateUser({
    String? email,
    String? password,
    String? displayName,
  });
}
