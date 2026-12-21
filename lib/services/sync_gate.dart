import '../core/failures.dart';

/// Decides whether a write is worth a network round trip. It used to latch
/// closed after one failure, which silently disabled push for the rest of the
/// session because only a successful push could clear it. The sync engine owns
/// retry now (§8), so this only answers "is anyone signed in".
class SyncGate {
  SyncGate(this._hasSession);

  final bool Function() _hasSession;

  /// Fired on every write attempt so the scheduler can debounce a cycle.
  void Function()? onWrite;

  bool get isOpen => _hasSession();
}

mixin RemotePush {
  SyncGate get gate;

  /// Pushes one row. Offline/5xx keeps it `pending` for the engine; anything
  /// else (conflict, validation, auth) reaches the caller (§7.11).
  Future<void> push(
    Future<void> Function() remote,
    Future<void> Function() markSynced,
  ) async {
    gate.onWrite?.call();
    if (!gate.isOpen) return;
    try {
      await remote();
      await markSynced();
    } on RepositoryFailure catch (e) {
      if (e is OfflineFailure || e is ServerFailure) return;
      rethrow;
    }
  }
}
