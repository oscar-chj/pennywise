import '../core/failures.dart';

/// Decides whether a write is worth a network round trip. Once a call fails
/// because the device is offline, further writes stay local until one succeeds.
/// The sync engine replaces this seam later (§8).
class SyncGate {
  SyncGate(this._hasSession);

  final bool Function() _hasSession;
  bool _offline = false;

  bool get isOpen => !_offline && _hasSession();

  void record(RepositoryFailure failure) {
    if (failure is OfflineFailure) _offline = true;
  }

  void reset() => _offline = false;
}

mixin RemotePush {
  SyncGate get gate;

  /// Pushes one row. Offline/5xx keeps it `pending` for retry; anything else
  /// (conflict, validation, auth) reaches the caller (§7.11).
  Future<void> push(
    Future<void> Function() remote,
    Future<void> Function() markSynced,
  ) async {
    if (!gate.isOpen) return;
    try {
      await remote();
      await markSynced();
      gate.reset();
    } on RepositoryFailure catch (e) {
      gate.record(e);
      if (e is OfflineFailure || e is ServerFailure) return;
      rethrow;
    }
  }
}
