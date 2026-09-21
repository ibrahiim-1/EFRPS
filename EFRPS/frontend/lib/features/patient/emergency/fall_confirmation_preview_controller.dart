import 'dart:async';

import 'package:flutter/foundation.dart';

import 'fall_confirmation_demo_config.dart';
import 'fall_confirmation_statuses.dart';

/// Clock and ticker hooks so demo timing can be tested without real sleeps.
typedef FallConfirmationClock = DateTime Function();
typedef FallConfirmationTickerFactory =
    Timer Function(Duration period, void Function(Timer timer) onTick);

/// Separately testable preview controller for the local fall-confirmation demo.
///
/// Uses one fixed [deadline] from [start]. Expiry is rechecked on each tick,
/// on resume, and before accepting an action. Once resolved, further taps and
/// timer callbacks are ignored.
class FallConfirmationPreviewController extends ChangeNotifier {
  FallConfirmationPreviewController({
    this.demoTimeout = FallConfirmationDemoConfig.timeout,
    this.tickInterval = FallConfirmationDemoConfig.tickInterval,
    FallConfirmationClock? clock,
    FallConfirmationTickerFactory? tickerFactory,
  }) : _clock = clock ?? DateTime.now,
       _tickerFactory =
           tickerFactory ??
           ((period, onTick) => Timer.periodic(period, onTick));

  /// Demo-only response window (not a production configuration value).
  final Duration demoTimeout;

  /// Interval used to refresh countdown UI and recheck the fixed deadline.
  final Duration tickInterval;

  final FallConfirmationClock _clock;
  final FallConfirmationTickerFactory _tickerFactory;

  Timer? _timer;
  DateTime? _startedAt;
  DateTime? _deadline;
  FallConfirmationStatus _status = FallConfirmationStatus.possibleFall;
  FallConfirmationAction? _resolvedAction;
  bool _started = false;
  bool _disposed = false;

  FallConfirmationStatus get status => _status;

  FallConfirmationAction? get resolvedAction => _resolvedAction;

  bool get isResolved => _status.isFinal;

  bool get isPending => _started && !isResolved;

  DateTime? get deadline => _deadline;

  DateTime? get startedAt => _startedAt;

  /// Whole seconds remaining until the fixed deadline (ceil, never negative).
  int get remainingSeconds {
    final deadline = _deadline;
    if (deadline == null) {
      return demoTimeout.inSeconds;
    }
    final ms = deadline.difference(_clock()).inMilliseconds;
    if (ms <= 0) {
      return 0;
    }
    return (ms + 999) ~/ 1000;
  }

  /// Starts the demo once. Rebuilds must call this only from first mount.
  void start({DateTime? startedAt}) {
    if (_disposed || _started) {
      return;
    }
    _started = true;
    _startedAt = startedAt ?? _clock();
    _deadline = _startedAt!.add(demoTimeout);
    _timer = _tickerFactory(tickInterval, (_) => handleTick());
    notifyListeners();
  }

  /// Recheck expiry after app resume or before accepting a user action.
  void recheckExpiry() {
    if (_disposed || !_started || isResolved) {
      return;
    }
    final deadline = _deadline;
    if (deadline == null) {
      return;
    }
    if (!_clock().isBefore(deadline)) {
      _resolve(FallConfirmationAction.noResponse);
    }
  }

  /// Attempt I'M OK. Ignored if already resolved; may become NO_RESPONSE if
  /// the deadline has already passed.
  bool selectImOk() => _select(FallConfirmationAction.imOk);

  /// Attempt CALL FOR HELP immediately (does not wait for the countdown).
  bool selectCallForHelp() => _select(FallConfirmationAction.callForHelp);

  /// Timer / test entry point. Safe to call after resolution or disposal.
  @visibleForTesting
  void handleTick() {
    if (_disposed || !_started || isResolved) {
      return;
    }
    recheckExpiry();
    if (!isResolved && !_disposed) {
      notifyListeners();
    }
  }

  bool _select(FallConfirmationAction action) {
    if (_disposed || !_started || isResolved) {
      return false;
    }
    recheckExpiry();
    if (isResolved) {
      // Deadline won; the pending tap must not override NO_RESPONSE.
      return false;
    }
    _resolve(action);
    return true;
  }

  void _resolve(FallConfirmationAction action) {
    if (isResolved) {
      return;
    }
    _resolvedAction = action;
    _status = statusForAction(action);
    _cancelTimer();
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimer();
    super.dispose();
  }
}
