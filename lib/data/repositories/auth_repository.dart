import '../../domain/models.dart';
import '../remote/remotes.dart';

/// Thin §7.1 surface over the auth SDK. Nothing here touches Drift.
class AuthRepository {
  AuthRepository(this._remote);

  final AuthRemote _remote;

  AuthAccount? get currentUser => _remote.currentUser;

  String? get currentUserId => currentUser?.id;

  Stream<AuthAccount?> get authStateChanges => _remote.authStateChanges;

  Future<void> signUp({
    required String email,
    required String password,
    String? displayName,
  }) => _remote.signUp(
    email: email,
    password: password,
    displayName: displayName,
  );

  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) => _remote.signInWithPassword(email: email, password: password);

  Future<void> signOut() => _remote.signOut();

  Future<void> resetPasswordForEmail(String email) =>
      _remote.resetPassword(email);

  Future<void> updateUser({
    String? email,
    String? password,
    String? displayName,
  }) => _remote.updateUser(
    email: email,
    password: password,
    displayName: displayName,
  );
}
