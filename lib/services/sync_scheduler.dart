import 'dart:async';

import 'sync_engine.dart';

/// Owns when a cycle runs: on sign-in, on resume, after writes, every 5 minutes,
/// and on backoff after a failure. Retrying is the engine's job now, so this is
/// the only place that knows about time.
class SyncScheduler {
  SyncScheduler(
    this._engine, {
    this.debounce = const Duration(milliseconds: 1500),
    this.periodic = const Duration(minutes: 5),
    this.backoff = defaultBackoff,
  });

  final SyncEngine _engine;
  final Duration debounce;
  final Duration periodic;
  final List<Duration> backoff;

  static const defaultBackoff = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(minutes: 1),
    Duration(minutes: 5),
  ];

  Timer? _timer;
  Timer? _periodic;
  int _attempt = 0;
  bool _running = false;
  bool _stopped = false;

  bool get isRunning => _periodic != null;

  void start() {
    if (_periodic != null) return;
    _stopped = false;
    _periodic = Timer.periodic(periodic, (_) => syncNow());
    syncNow();
  }

  void stop() {
    _stopped = true;
    _periodic?.cancel();
    _periodic = null;
    _timer?.cancel();
    _timer = null;
    _attempt = 0;
  }

  void notifyResumed() => syncNow();

  /// Debounced after a write: the inline push usually did the work already,
  /// this just picks up what it missed.
  void notifyWrite() {
    if (_stopped) return;
    _timer?.cancel();
    _timer = Timer(debounce, syncNow);
  }

  Future<void> syncNow() async {
    if (_stopped || _running) return;
    _running = true;
    try {
      final outcome = await _engine.runCycle();
      if (_stopped) return;
      switch (outcome) {
        case SyncOutcome.ok:
          _attempt = 0;
          _timer?.cancel();
          _timer = null;
        case SyncOutcome.retryLater:
          final delay = backoff[_attempt.clamp(0, backoff.length - 1)];
          _attempt++;
          _timer?.cancel();
          _timer = Timer(delay, syncNow);
        case SyncOutcome.authLost:
          stop();
        case SyncOutcome.skipped || SyncOutcome.busy:
          break;
      }
    } finally {
      _running = false;
    }
  }
}
