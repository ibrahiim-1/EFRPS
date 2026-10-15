import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/auth_models.dart';
import '../../features/patient/emergency/fall_confirmation_statuses.dart';
import 'fall_response_errors.dart';
import 'fall_response_models.dart';
import 'fall_response_observation.dart';
import 'fall_response_service.dart';

typedef FallResponseClock = DateTime Function();
typedef FallResponseTickerFactory =
    Timer Function(Duration period, void Function(Timer timer) onTick);

/// Orchestrates one patient-owned fall response for a single fall document.
///
/// Cache/pending snapshots never advance interaction state. Subscriptions are
/// scoped to [bindGeneration] and cancelled on sign-out, role/target change,
/// or access loss.
class FallResponseController extends ChangeNotifier {
  FallResponseController({
    required FallResponseService service,
    FallResponseClock? clock,
    FallResponseTickerFactory? tickerFactory,
    Duration countdownTickInterval = const Duration(seconds: 1),
  }) : _service = service,
       _clock = clock ?? DateTime.now,
       _tickerFactory =
           tickerFactory ??
           ((period, onTick) => Timer.periodic(period, onTick)),
       _countdownTickInterval = countdownTickInterval;

  final FallResponseService _service;
  final FallResponseClock _clock;
  final FallResponseTickerFactory _tickerFactory;
  final Duration _countdownTickInterval;

  StreamSubscription<FallResponseDocumentObservation<FallResponseWorkflow>>?
  _workflowSub;
  StreamSubscription<FallResponseDocumentObservation<FallResponseCommand>>?
  _commandSub;
  StreamSubscription<FallResponseDocumentObservation<FallResponseReceipt>>?
  _receiptSub;
  Timer? _countdownTimer;

  AuthenticatedIdentity? _identity;
  String? _patientId;
  String? _fallDocumentId;
  int _bindGeneration = -1;
  bool _patientSelf = false;
  bool _fallPossible = false;
  bool _fallServerConfirmed = false;

  FallResponseDocumentObservation<FallResponseWorkflow>? _workflowObs;
  FallResponseDocumentObservation<FallResponseCommand>? _commandObs;
  FallResponseDocumentObservation<FallResponseReceipt>? _receiptObs;

  String? _commandId;
  FallResponseInteractionState _interaction = FallResponseInteractionState.idle;
  Object? _lastError;
  bool _submitInFlight = false;
  bool _disposed = false;

  FallResponseInteractionState get interactionState => _interaction;

  Object? get lastError => _lastError;

  String? get commandId => _commandId;

  FallResponseWorkflow? get confirmedWorkflow =>
      _workflowObs?.isConfirmedPresent == true ? _workflowObs!.value : null;

  bool get canRespond =>
      _patientSelf &&
      _fallPossible &&
      _fallServerConfirmed &&
      confirmedWorkflow?.isResponseWindowOpen == true &&
      (remainingSeconds ?? 1) > 0 &&
      (_interaction == FallResponseInteractionState.idle ||
          _interaction == FallResponseInteractionState.failed);

  bool get actionsDisabled =>
      _interaction == FallResponseInteractionState.sending ||
      _interaction == FallResponseInteractionState.acceptedAwaiting ||
      _interaction == FallResponseInteractionState.applied ||
      _interaction == FallResponseInteractionState.rejectedConflict ||
      _interaction == FallResponseInteractionState.rejectedLate;

  /// Display-only countdown; never triggers processor timeout locally.
  int? get remainingSeconds {
    final workflow = confirmedWorkflow;
    if (workflow == null || !workflow.isResponseWindowOpen) {
      return null;
    }
    final ms = workflow.deadlineAt.difference(_clock().toUtc()).inMilliseconds;
    if (ms <= 0) {
      return 0;
    }
    return (ms + 999) ~/ 1000;
  }

  void bind({
    required int accessGeneration,
    required AuthenticatedIdentity identity,
    required String patientId,
    required String fallDocumentId,
    required bool patientSelf,
    required FallConfirmationStatus fallStatus,
    required bool fallServerConfirmed,
  }) {
    if (_disposed) {
      return;
    }
    final possible = fallStatus == FallConfirmationStatus.possibleFall;
    final lostTarget =
        _bindGeneration != accessGeneration ||
        _patientId != patientId ||
        _fallDocumentId != fallDocumentId ||
        !patientSelf ||
        !possible ||
        !fallServerConfirmed;

    _bindGeneration = accessGeneration;
    _identity = identity;
    _patientId = patientId;
    _fallDocumentId = fallDocumentId;
    _patientSelf = patientSelf;
    _fallPossible = possible;
    _fallServerConfirmed = fallServerConfirmed;

    if (lostTarget && (_commandId != null || _interaction != FallResponseInteractionState.idle)) {
      _resetInteraction(clearCommand: true);
    }

    if (!patientSelf || !possible || !fallServerConfirmed) {
      _cancelSubscriptions();
      _stopCountdown();
      _workflowObs = null;
      _interaction = FallResponseInteractionState.unavailable;
      notifyListeners();
      return;
    }

    _startWorkflowWatch();
    unawaited(_reconcileExistingCommand());
    _ensureCountdownTicker();
    _recomputeInteraction();
    notifyListeners();
  }

  Future<void> submitImOk() => _submit(FallConfirmationAction.imOk);

  Future<void> submitCallForHelp() =>
      _submit(FallConfirmationAction.callForHelp);

  Future<void> _submit(FallConfirmationAction action) async {
    if (_disposed || !canRespond || _submitInFlight) {
      return;
    }
    final identity = _identity;
    final patientId = _patientId;
    final fallDocumentId = _fallDocumentId;
    if (identity == null || patientId == null || fallDocumentId == null) {
      return;
    }
    _commandId ??= _service.allocateCommandId(identity: identity);
    _submitInFlight = true;
    _interaction = FallResponseInteractionState.sending;
    _lastError = null;
    notifyListeners();

    _startCommandWatch(_commandId!);
    _startReceiptWatch(_commandId!);

    try {
      await _service.submitCommand(
        identity: identity,
        patientId: patientId,
        fallDocumentId: fallDocumentId,
        commandId: _commandId!,
        action: action,
      );
    } catch (error) {
      if (_disposed || _bindGeneration < 0) {
        return;
      }
      _submitInFlight = false;
      _lastError = error;
      if (error is FallResponseException &&
          error.code == FallResponseFailureCode.duplicateCommand) {
        _interaction = FallResponseInteractionState.acceptedAwaiting;
      } else {
        _interaction = FallResponseInteractionState.failed;
      }
      _recomputeInteraction();
      notifyListeners();
      return;
    } finally {
      _submitInFlight = false;
    }
    _recomputeInteraction();
    notifyListeners();
  }

  Future<void> _reconcileExistingCommand() async {
    if (_disposed || _commandId != null) {
      return;
    }
    final identity = _identity;
    final patientId = _patientId;
    final fallDocumentId = _fallDocumentId;
    if (identity == null || patientId == null || fallDocumentId == null) {
      return;
    }
    final gen = _bindGeneration;
    try {
      final commands = await _service.listRecentCommands(
        identity: identity,
        patientId: patientId,
      );
      if (_disposed || gen != _bindGeneration) {
        return;
      }
      final match = commands
          .where((command) => command.fallDocumentId == fallDocumentId)
          .toList(growable: false);
      if (match.isEmpty) {
        return;
      }
      match.sort((a, b) {
        final aTime = a.submittedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.submittedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime);
      });
      _commandId = match.first.commandId;
      _startCommandWatch(_commandId!);
      _startReceiptWatch(_commandId!);
      _recomputeInteraction();
      notifyListeners();
    } catch (_) {
      // Reconciliation is best-effort; live watches still drive state.
    }
  }

  void _startWorkflowWatch() {
    final identity = _identity;
    final patientId = _patientId;
    final fallDocumentId = _fallDocumentId;
    if (identity == null || patientId == null || fallDocumentId == null) {
      return;
    }
    final gen = _bindGeneration;
    _workflowSub?.cancel();
    _workflowSub = _service
        .watchWorkflow(
          identity: identity,
          patientId: patientId,
          fallDocumentId: fallDocumentId,
        )
        .listen(
          (observation) {
            if (_disposed || gen != _bindGeneration) {
              return;
            }
            _workflowObs = observation;
            _recomputeInteraction();
            notifyListeners();
          },
          onError: (Object error, StackTrace _) {
            if (_disposed || gen != _bindGeneration) {
              return;
            }
            _lastError = error;
            _interaction = FallResponseInteractionState.failed;
            notifyListeners();
          },
          cancelOnError: false,
        );
  }

  void _startCommandWatch(String commandId) {
    final identity = _identity;
    final patientId = _patientId;
    if (identity == null || patientId == null) {
      return;
    }
    final gen = _bindGeneration;
    _commandSub?.cancel();
    _commandSub = _service
        .watchCommand(
          identity: identity,
          patientId: patientId,
          commandId: commandId,
        )
        .listen(
          (observation) {
            if (_disposed || gen != _bindGeneration) {
              return;
            }
            _commandObs = observation;
            _recomputeInteraction();
            notifyListeners();
          },
          onError: (Object error, StackTrace _) {
            if (_disposed || gen != _bindGeneration) {
              return;
            }
            _lastError = error;
            _interaction = FallResponseInteractionState.failed;
            notifyListeners();
          },
          cancelOnError: false,
        );
  }

  void _startReceiptWatch(String receiptId) {
    final identity = _identity;
    final patientId = _patientId;
    if (identity == null || patientId == null) {
      return;
    }
    final gen = _bindGeneration;
    _receiptSub?.cancel();
    _receiptSub = _service
        .watchReceipt(
          identity: identity,
          patientId: patientId,
          receiptId: receiptId,
        )
        .listen(
          (observation) {
            if (_disposed || gen != _bindGeneration) {
              return;
            }
            _receiptObs = observation;
            _recomputeInteraction();
            notifyListeners();
          },
          onError: (Object error, StackTrace _) {
            if (_disposed || gen != _bindGeneration) {
              return;
            }
            _lastError = error;
            _interaction = FallResponseInteractionState.failed;
            notifyListeners();
          },
          cancelOnError: false,
        );
  }

  void _recomputeInteraction() {
    if (!_patientSelf || !_fallPossible || !_fallServerConfirmed) {
      _interaction = FallResponseInteractionState.unavailable;
      return;
    }

    final receipt = _receiptObs;
    if (receipt != null && receipt.isConfirmedPresent && receipt.value != null) {
      _interaction = _interactionForReceipt(receipt.value!);
      return;
    }

    if (_commandId != null) {
      final command = _commandObs;
      if (command == null ||
          command.isMalformed ||
          !command.isServerConfirmed) {
        _interaction = FallResponseInteractionState.sending;
        return;
      }
    }

    final command = _commandObs;
    if (command != null) {
      if (command.isMalformed) {
        _interaction = FallResponseInteractionState.failed;
        return;
      }
      if (!command.isServerConfirmed) {
        if (_submitInFlight || command.exists || _commandId != null) {
          _interaction = FallResponseInteractionState.sending;
        }
        return;
      }
      if (command.isConfirmedPresent) {
        _interaction = FallResponseInteractionState.acceptedAwaiting;
        return;
      }
    } else if (_submitInFlight) {
      _interaction = FallResponseInteractionState.sending;
      return;
    }

    final workflow = _workflowObs;
    if (workflow != null && workflow.isMalformed) {
      _interaction = FallResponseInteractionState.unavailable;
      return;
    }
    if (workflow != null && !workflow.isServerConfirmed) {
      _interaction = FallResponseInteractionState.idle;
      return;
    }
    final confirmed = workflow?.isConfirmedPresent == true
        ? workflow!.value
        : null;
    if (confirmed == null) {
      _interaction = FallResponseInteractionState.unavailable;
      return;
    }
    if (!confirmed.isResponseWindowOpen) {
      if (_commandId != null &&
          _interaction == FallResponseInteractionState.acceptedAwaiting) {
        return;
      }
      _interaction = FallResponseInteractionState.unavailable;
      return;
    }
    if (_interaction == FallResponseInteractionState.failed) {
      return;
    }
    _interaction = FallResponseInteractionState.idle;
  }

  FallResponseInteractionState _interactionForReceipt(
    FallResponseReceipt receipt,
  ) {
    switch (receipt.outcome) {
      case FallResponseOutcomes.applied:
      case FallResponseOutcomes.noopDuplicate:
        return FallResponseInteractionState.applied;
      case FallResponseOutcomes.rejectedConflict:
        return FallResponseInteractionState.rejectedConflict;
      case FallResponseOutcomes.rejectedLate:
        return FallResponseInteractionState.rejectedLate;
      case FallResponseOutcomes.rejectedAlreadyResolved:
        return FallResponseInteractionState.unavailable;
      default:
        if (_commandId != null &&
            receipt.commandId == _commandId &&
            receipt.isTerminalSuccess) {
          return FallResponseInteractionState.applied;
        }
        return FallResponseInteractionState.acceptedAwaiting;
    }
  }

  void _ensureCountdownTicker() {
    if (_countdownTimer != null) {
      return;
    }
    _countdownTimer = _tickerFactory(_countdownTickInterval, (_) {
      if (_disposed) {
        return;
      }
      notifyListeners();
    });
  }

  void _stopCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  void _cancelSubscriptions() {
    unawaited(_workflowSub?.cancel());
    unawaited(_commandSub?.cancel());
    unawaited(_receiptSub?.cancel());
    _workflowSub = null;
    _commandSub = null;
    _receiptSub = null;
  }

  void _resetInteraction({required bool clearCommand}) {
    if (clearCommand) {
      _commandId = null;
      _commandObs = null;
      _receiptObs = null;
    }
    _submitInFlight = false;
    _lastError = null;
    _interaction = FallResponseInteractionState.idle;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelSubscriptions();
    _stopCountdown();
    super.dispose();
  }
}
