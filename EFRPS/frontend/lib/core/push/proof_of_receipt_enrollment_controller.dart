import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts/account_profile_schema.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import '../auth/auth_models.dart';
import 'emergency_alert_push_feature.dart';
import 'proof_of_receipt_enrollment_backend.dart';
import 'push_installation_store.dart';
import 'push_registration_credentials.dart';
import 'token_fingerprint.dart';

/// Proposed challenge wait from the backend's `proposed_default` policy.
///
/// This is not an approved or deployed production policy. [enroll] does not
/// apply it unless the caller passes it as [pendingLifetime].
const Duration kProposedEnrollmentPendingLifetime = Duration(seconds: 300);

/// Shown when exact-generation cleanup did not prove the binding is inactive.
///
/// Local cancellation, a dropped callback, or a timed-out deactivate does not
/// roll back a server mutation.
const String kEnrollmentCleanupUncertainMessage =
    'Cleanup did not confirm the server binding is inactive. '
    'Local cancellation does not roll back a server mutation.';

/// One cleanup or lost-confirmation obligation.
///
/// [bindingGeneration] is null when the client does not have a generation it
/// is allowed to deactivate. Status responses do not include a generation.
@immutable
class EnrollmentUnresolvedOperation {
  const EnrollmentUnresolvedOperation({
    required this.operationId,
    required this.ownerUid,
    this.enrollmentRequestId,
    this.bindingGeneration,
    required this.reason,
  });

  final String operationId;
  final String ownerUid;
  final String? enrollmentRequestId;
  final int? bindingGeneration;
  final String reason;

  @override
  String toString() =>
      'EnrollmentUnresolvedOperation(operationId: $operationId, '
      'ownerUid: $ownerUid, enrollmentRequestId: $enrollmentRequestId, '
      'bindingGeneration: $bindingGeneration, reason: $reason)';
}

enum ProofOfReceiptEnrollmentPhase {
  inactive,
  idle,
  pending,
  confirming,
  registered,
  failed,
  expired,
}

/// Public enrollment state.
///
/// No device token, challenge proof, ID token, or clinical navigation target
/// is stored here. [tokenFingerprint] is a SHA-256 hex digest.
@immutable
class ProofOfReceiptEnrollmentState {
  const ProofOfReceiptEnrollmentState({
    required this.phase,
    this.enrollmentRequestId,
    this.installationId,
    this.tokenFingerprint,
    this.registration,
    this.lastError,
    this.unresolvedOperations = const <EnrollmentUnresolvedOperation>[],
  });

  final ProofOfReceiptEnrollmentPhase phase;
  final String? enrollmentRequestId;
  final String? installationId;
  final String? tokenFingerprint;
  final EnrollmentConfirmation? registration;
  final String? lastError;
  final List<EnrollmentUnresolvedOperation> unresolvedOperations;

  bool get cleanupUncertain => unresolvedOperations.isNotEmpty;

  bool get isRegistered =>
      phase == ProofOfReceiptEnrollmentPhase.registered &&
      registration != null &&
      registration!.active;

  ProofOfReceiptEnrollmentState copyWith({
    ProofOfReceiptEnrollmentPhase? phase,
    String? enrollmentRequestId,
    String? installationId,
    String? tokenFingerprint,
    EnrollmentConfirmation? registration,
    String? lastError,
    List<EnrollmentUnresolvedOperation>? unresolvedOperations,
    bool clearEnrollmentRequestId = false,
    bool clearInstallationId = false,
    bool clearTokenFingerprint = false,
    bool clearRegistration = false,
    bool clearLastError = false,
  }) {
    return ProofOfReceiptEnrollmentState(
      phase: phase ?? this.phase,
      enrollmentRequestId: clearEnrollmentRequestId
          ? null
          : (enrollmentRequestId ?? this.enrollmentRequestId),
      installationId: clearInstallationId
          ? null
          : (installationId ?? this.installationId),
      tokenFingerprint: clearTokenFingerprint
          ? null
          : (tokenFingerprint ?? this.tokenFingerprint),
      registration: clearRegistration
          ? null
          : (registration ?? this.registration),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      unresolvedOperations: unresolvedOperations ?? this.unresolvedOperations,
    );
  }

  @override
  String toString() =>
      'ProofOfReceiptEnrollmentState(phase: $phase, '
      'enrollmentRequestId: $enrollmentRequestId, '
      'installationId: $installationId, '
      'tokenFingerprint: $tokenFingerprint, '
      'registered: $isRegistered, '
      'unresolved: $unresolvedOperations, '
      'lastError: $lastError)';
}

/// Locally initiated proof-of-receipt enrollment.
///
/// Pending state lives only in this process. App-process death drops it; a
/// new controller does not restore an enrollment. Raw device tokens, challenge
/// proofs, and ID tokens are not written to [state] or logged.
///
/// [enroll] is the only way to create a pending enrollment, and only for a
/// verified active caretaker while emergency-alert push is runtime-eligible.
/// The pending record is stored before [ProofOfReceiptEnrollmentBackend.begin]
/// so a challenge that arrives inside begin can be matched. Begin, status, and
/// transport acceptance do not register the device. Only a successful confirm
/// response does.
///
/// Preparation is tracked before the installation-id or credential lookup.
/// Sign-out, a later sign-in of the same uid, replacement, and [dispose]
/// invalidate that preparation. Both lookups share one deadline. A late
/// credential is released and does not start begin.
///
/// Sign-out, account switch, replacement, and [dispose] invalidate pending
/// work. A late confirm cannot attach a binding to a newer session. If its
/// binding matches this attempt, cleanup uses the initiating credential and
/// that response's generation. A mismatched confirmation does not deactivate
/// another binding. A missing credential is not replaced with the next
/// account's token. Each cleanup obligation is tracked on its own.
/// [ProofOfReceiptEnrollmentState.cleanupUncertain] stays set while any
/// obligation is unresolved.
///
/// A lost confirm response is not a definite rejection. The public status
/// view has no binding generation, so a confirmed status cannot drive
/// exact-generation deactivation. This client does not invent that field,
/// start another enrollment, or claim the server rolled back.
/// [retryUnresolvedConfirmation] replays the same proof and request id once
/// the original call has settled. A status of `pending` after that loss is
/// not proof the server failed to activate: the original confirm may still
/// commit. The retained proof and initiating credential stay available.
/// A confirmed challenge remains replayable after its expiry time while
/// that binding is still active. An expired or rejected retry does not
/// include a generation and does not prove the earlier call never activated
/// a registration.
///
/// A confirmed binding keeps the initiating credential in memory so sign-out,
/// account switch, replacement, and dispose can request exact-generation
/// deactivation. That credential is not written to disk. If that request
/// fails, the local registration is still cleared and cleanup is uncertain.
/// This does not claim the server mutation was rolled back.
///
/// The debug enrollment FCM demo is the only app target that constructs
/// this controller. It does not request notification permission and does
/// not read an FCM token itself.
class ProofOfReceiptEnrollmentController extends ChangeNotifier {
  ProofOfReceiptEnrollmentController({
    required AccountSessionController accountSession,
    required ProofOfReceiptEnrollmentBackend backend,
    required PushRegistrationCredentialProvider credentials,
    required Duration pendingLifetime,
    PushInstallationStore? installationStore,
    DateTime Function()? clock,
    String Function()? requestIdFactory,
    String Function(String token)? fingerprint,
    Duration operationTimeout = const Duration(seconds: 3),
    Duration unverifiedProfileGrace = Duration.zero,
  }) : _accountSession = accountSession,
       _backend = backend,
       _credentials = credentials,
       _pendingLifetime = pendingLifetime,
       _installationStore = installationStore ?? MemoryPushInstallationStore(),
       _clock = clock ?? DateTime.now,
       _fingerprint = fingerprint ?? tokenFingerprint,
       _operationTimeout = operationTimeout,
       _unverifiedProfileGrace = unverifiedProfileGrace {
    // [kProposedEnrollmentPendingLifetime] is not selected here.
    if (pendingLifetime <= Duration.zero) {
      throw ArgumentError.value(
        pendingLifetime,
        'pendingLifetime',
        'must be positive and explicit',
      );
    }
    if (operationTimeout <= Duration.zero) {
      throw ArgumentError.value(
        operationTimeout,
        'operationTimeout',
        'must be positive',
      );
    }
    _requestIdFactory = requestIdFactory ?? _defaultRequestId;
    _accountSession.addListener(_onAccountChanged);
    _onAccountChanged();
  }

  final AccountSessionController _accountSession;
  final ProofOfReceiptEnrollmentBackend _backend;
  final PushRegistrationCredentialProvider _credentials;
  final Duration _pendingLifetime;
  final PushInstallationStore _installationStore;
  final DateTime Function() _clock;
  final String Function(String token) _fingerprint;
  final Duration _operationTimeout;
  final Duration _unverifiedProfileGrace;
  Timer? _profileGraceTimer;
  late final String Function() _requestIdFactory;

  ProofOfReceiptEnrollmentState _state = const ProofOfReceiptEnrollmentState(
    phase: ProofOfReceiptEnrollmentPhase.inactive,
  );
  _Attempt? _pending;
  _Prep? _prep;
  _BoundRegistration? _bound;
  final List<EnrollmentUnresolvedOperation> _operations =
      <EnrollmentUnresolvedOperation>[];
  final Set<String> _verifiedCleanups = <String>{};
  final Map<String, int> _inFlightCleanups = <String, int>{};
  final Map<String, _ReconciliationHold> _holds =
      <String, _ReconciliationHold>{};
  int _generation = 0;
  int _epoch = 0;
  int _requestCounter = 0;
  bool _disposed = false;

  ProofOfReceiptEnrollmentState get state => _state;
  int get generation => _generation;

  /// Applies an exact-generation response from a fresh owner-authenticated
  /// cleanup request. Does not settle unknown confirm outcomes or adopt a
  /// binding. A late failure from the older cleanup cannot undo this receipt.
  void reconcileVerifiedCleanup({
    required String ownerUid,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required int bindingGeneration,
    required EnrollmentDeactivateResult result,
  }) {
    if (_disposed ||
        _credentials.currentUid != ownerUid ||
        _accountSession.currentIdentity?.uid != ownerUid ||
        projectId != emergencyAlertPushEnvironment ||
        androidAppId != kEmergencyAlertPushAndroidAppId ||
        bindingGeneration < 1 ||
        result.bindingGeneration != bindingGeneration) {
      return;
    }
    final inactive =
        result.deactivated &&
        const {'deactivated', 'already_inactive'}.contains(result.outcome);
    final absent =
        !result.deactivated &&
        const {'not_found', 'generation_mismatch'}.contains(result.outcome);
    if (!inactive && !absent) return;
    final operationId = _bindingOperationId(
      ownerUid: ownerUid,
      installationId: installationId,
      bindingGeneration: bindingGeneration,
    );
    final bound = _bound;
    final knownBinding =
        bound != null &&
        bound.ownerUid == ownerUid &&
        bound.installationId == installationId &&
        bound.bindingGeneration == bindingGeneration;
    if (!knownBinding &&
        !_inFlightCleanups.containsKey(operationId) &&
        !_operations.any((operation) => operation.operationId == operationId)) {
      return;
    }
    _verifiedCleanups.add(operationId);
    _operations.removeWhere(
      (operation) => operation.operationId == operationId,
    );
    if (knownBinding) {
      _cancelProfileGrace();
      bound.credential.release();
      _bound = null;
    }
    final registration = _state.registration;
    if (registration != null &&
        registration.ownerUid == ownerUid &&
        registration.installationId == installationId &&
        registration.bindingGeneration == bindingGeneration) {
      _emit(
        const ProofOfReceiptEnrollmentState(
          phase: ProofOfReceiptEnrollmentPhase.idle,
        ),
      );
    } else {
      _emit(_state);
    }
  }

  /// Starts one enrollment for [registrationToken].
  ///
  /// Does nothing that calls the backend when push is default-off, the
  /// session is not a verified active caretaker, or the token is empty.
  /// A later call is a new enrollment and uses a new request id. It does
  /// not retry a lost confirmation.
  Future<void> enroll({required String registrationToken}) async {
    if (_disposed) {
      return;
    }
    if (!isEmergencyAlertPushRuntimeEligible) {
      _dropLocalContext(ProofOfReceiptEnrollmentPhase.inactive);
      return;
    }
    final ready = _readyCaretaker();
    if (ready == null) {
      _failClosed('caretaker_required');
      return;
    }
    if (!_tokenAcceptable(registrationToken)) {
      if (_pending == null) {
        _failClosed('invalid_argument');
      }
      return;
    }

    final uid = ready.uid;
    _supersede();
    final prep = _Prep(epoch: _epoch, uid: uid);
    _prep = prep;
    final startedAt = DateTime.now();
    Duration remaining() {
      final left = _operationTimeout - DateTime.now().difference(startedAt);
      return left <= Duration.zero ? Duration.zero : left;
    }

    final String installationId;
    try {
      if (remaining() == Duration.zero) {
        throw TimeoutException('preparation');
      }
      installationId = await _installationStore
          .getOrCreateInstallationId()
          .timeout(remaining());
    } on TimeoutException {
      if (_prepCurrent(prep)) {
        _failClosed('preparation_timeout');
      }
      return;
    } catch (_) {
      if (_prepCurrent(prep)) {
        _failClosed('installation_unavailable');
      }
      return;
    }
    if (!_prepCurrent(prep) || !_safeInstallation(installationId)) {
      if (_prepCurrent(prep)) {
        _failClosed('installation_unavailable');
      }
      return;
    }
    if (remaining() == Duration.zero) {
      if (_prepCurrent(prep)) {
        _failClosed('preparation_timeout');
      }
      return;
    }

    final credentialFuture = _credentials.credentialFor(uid);
    final PushAccountCredential? credential;
    try {
      credential = await credentialFuture.timeout(remaining());
    } on TimeoutException {
      unawaited(
        credentialFuture.then<void>((value) {
          value?.release();
        }, onError: (Object _, StackTrace _) {}),
      );
      if (_prepCurrent(prep)) {
        _failClosed('preparation_timeout');
      }
      return;
    } catch (_) {
      if (_prepCurrent(prep)) {
        _failClosed('credential_unavailable');
      }
      return;
    }
    if (!_prepCurrent(prep) || credential == null || credential.uid != uid) {
      credential?.release();
      return;
    }

    final requestId = _requestIdFactory();
    final String fingerprint;
    try {
      fingerprint = _fingerprint(registrationToken);
    } catch (_) {
      credential.release();
      if (_prepCurrent(prep)) {
        _failClosed('invalid_argument');
      }
      return;
    }
    if (!enrollmentSafeId(requestId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint)) {
      credential.release();
      if (_prepCurrent(prep)) {
        _failClosed('invalid_argument');
      }
      return;
    }
    if (!_prepCurrent(prep)) {
      credential.release();
      return;
    }
    if (identical(_prep, prep)) {
      _prep = null;
    }
    final attempt = _Attempt(
      generation: _generation,
      sessionUid: uid,
      projectId: emergencyAlertPushEnvironment,
      androidAppId: kEmergencyAlertPushAndroidAppId,
      installationId: installationId,
      tokenFingerprint: fingerprint,
      enrollmentRequestId: requestId,
      credential: credential,
      registrationToken: registrationToken,
      expiresAt: _clock().toUtc().add(_pendingLifetime),
    );
    _pending = attempt;
    _emit(
      ProofOfReceiptEnrollmentState(
        phase: ProofOfReceiptEnrollmentPhase.pending,
        enrollmentRequestId: requestId,
        installationId: installationId,
        tokenFingerprint: fingerprint,
      ),
    );
    await _begin(attempt);
  }

  /// Matches one incoming data message to the current pending enrollment.
  ///
  /// Unsolicited, malformed, mismatched, and stale-session messages are
  /// ignored. This does not create a pending enrollment and does not navigate.
  void receiveChallenge(Map<String, dynamic> data) {
    if (_disposed || !isEmergencyAlertPushRuntimeEligible) {
      return;
    }
    final message = parseEnrollmentChallengeMessage(data);
    if (message == null) {
      return;
    }
    final pending = _pending;
    if (pending == null || !_messageMatches(pending, message)) {
      return;
    }
    if (!_isCurrent(pending)) {
      return;
    }
    if (pending.confirmStarted) {
      return;
    }
    if (!_clock().toUtc().isBefore(pending.expiresAt)) {
      _expire(pending);
      return;
    }
    pending.confirmStarted = true;
    _emit(
      _state.copyWith(
        phase: ProofOfReceiptEnrollmentPhase.confirming,
        clearRegistration: true,
        clearLastError: true,
      ),
    );
    unawaited(_confirm(pending, message));
  }

  /// Replays confirm for one unresolved confirmation.
  ///
  /// Uses the retained proof, request id, installation, token, project, and
  /// initiating credential. Does not call begin or mint a request id. A
  /// second call does nothing while the original confirmation or a retry is
  /// still running. A timeout or other ambiguous failure leaves the
  /// obligation in place. A definite rejection that does not return a
  /// generation also leaves it in place.
  Future<void> retryUnresolvedConfirmation({
    required String enrollmentRequestId,
  }) async {
    if (_disposed) {
      return;
    }
    final operationId = _confirmOperationId(enrollmentRequestId);
    final hold = _holds[operationId];
    if (hold == null || hold.inFlight || _confirmStillRunning(enrollmentRequestId)) {
      return;
    }
    hold.inFlight = true;
    final future = _backend.confirm(
      credential: hold.credential,
      projectId: hold.projectId,
      androidAppId: hold.androidAppId,
      installationId: hold.installationId,
      registrationToken: hold.registrationToken,
      enrollmentRequestId: hold.enrollmentRequestId,
      proof: hold.proof,
    );
    var finished = false;
    try {
      final confirmation = await future.timeout(_operationTimeout);
      finished = true;
      await _applyRecovery(hold, confirmation);
    } on TimeoutException {
      unawaited(
        future.then<void>(
          (confirmation) async {
            try {
              await _applyRecovery(hold, confirmation);
            } finally {
              hold.inFlight = false;
            }
          },
          onError: (Object _, StackTrace _) {
            hold.inFlight = false;
          },
        ),
      );
    } on EnrollmentBackendException {
      finished = true;
    } catch (_) {
      finished = true;
    } finally {
      if (finished) {
        hold.inFlight = false;
      }
    }
  }

  bool _confirmStillRunning(String enrollmentRequestId) {
    final pending = _pending;
    return pending != null &&
        pending.enrollmentRequestId == enrollmentRequestId &&
        pending.confirmStarted &&
        !pending.confirmSettled;
  }

  Future<void> _applyRecovery(
    _ReconciliationHold hold,
    EnrollmentConfirmation confirmation,
  ) async {
    if (_disposed || !identical(_holds[_confirmOperationId(hold.enrollmentRequestId)], hold)) {
      return;
    }
    if (!_confirmationMatchesHold(hold, confirmation)) {
      return;
    }
    if (_recoveryContextValid(hold) && _bound == null) {
      _adoptHold(hold, confirmation);
      return;
    }
    await _deactivateExact(
      credential: hold.credential,
      ownerUid: hold.ownerUid,
      projectId: hold.projectId,
      androidAppId: hold.androidAppId,
      installationId: hold.installationId,
      bindingGeneration: confirmation.bindingGeneration,
      enrollmentRequestId: hold.enrollmentRequestId,
      releaseCredential: false,
    );
  }

  bool _recoveryContextValid(_ReconciliationHold hold) {
    if (_disposed || hold.sessionGeneration != _generation) {
      return false;
    }
    if (!isEmergencyAlertPushRuntimeEligible) {
      return false;
    }
    if (emergencyAlertPushEnvironment != hold.projectId) {
      return false;
    }
    final ready = _readyCaretaker();
    return ready != null && ready.uid == hold.ownerUid;
  }

  void _adoptHold(
    _ReconciliationHold hold,
    EnrollmentConfirmation confirmation,
  ) {
    final pending = _pending;
    if (pending != null &&
        pending.enrollmentRequestId == hold.enrollmentRequestId) {
      pending.credentialOwned = false;
      pending.releaseIfOwned();
      _pending = null;
    }
    _bound = _BoundRegistration(
      credential: hold.credential,
      ownerUid: confirmation.ownerUid,
      projectId: confirmation.projectId,
      androidAppId: confirmation.androidAppId,
      installationId: confirmation.installationId,
      bindingGeneration: confirmation.bindingGeneration,
    );
    _holds.remove(_confirmOperationId(hold.enrollmentRequestId));
    hold.discardSecrets();
    _removeOperation(_confirmOperationId(hold.enrollmentRequestId));
    _emit(
      ProofOfReceiptEnrollmentState(
        phase: ProofOfReceiptEnrollmentPhase.registered,
        enrollmentRequestId: confirmation.enrollmentRequestId,
        installationId: confirmation.installationId,
        tokenFingerprint: hold.tokenFingerprint,
        registration: confirmation,
      ),
    );
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _accountSession.removeListener(_onAccountChanged);
    _cancelProfileGrace();
    _cancelPrep();
    _generation += 1;
    final pending = _pending;
    final bound = _bound;
    _pending = null;
    _bound = null;
    if (pending != null && !pending.confirmStarted) {
      pending.releaseIfOwned();
    }
    for (final hold in _holds.values) {
      hold.release();
    }
    _holds.clear();
    if (bound != null) {
      unawaited(_deactivateBound(bound));
    }
    super.dispose();
  }

  Future<void> _begin(_Attempt attempt) async {
    final future = _backend.begin(
      credential: attempt.credential,
      projectId: attempt.projectId,
      androidAppId: attempt.androidAppId,
      installationId: attempt.installationId,
      registrationToken: attempt.registrationToken,
      enrollmentRequestId: attempt.enrollmentRequestId,
    );
    unawaited(
      future
          .then<void>((view) {
            attempt.beginSettled = true;
            _applyBegin(attempt, view);
          })
          .catchError((Object error, StackTrace stackTrace) {
            attempt.beginSettled = true;
            _applyBeginError(attempt, error);
          }),
    );
    try {
      await future.timeout(_operationTimeout);
    } on TimeoutException {
      if (!attempt.beginSettled) {
        _noteBeginUncertain(attempt);
      }
    } catch (_) {
      // The listener above applies the error.
    }
  }

  void _applyBegin(_Attempt attempt, EnrollmentChallengeView view) {
    if (!_isCurrent(attempt) || !_viewMatches(attempt, view)) {
      return;
    }
    attempt.expiresAt = view.expiresAt.toUtc();
    if (attempt.confirmStarted) {
      return;
    }
    switch (view.status) {
      case kEnrollmentStatusPending:
      case kEnrollmentStatusConfirmed:
        _emitPending(attempt);
      case kEnrollmentStatusDeliveryUncertain:
        _emitPending(attempt, lastError: 'challenge_uncertain');
      case kEnrollmentStatusDeliveryRejected:
        _fail(attempt, 'challenge_undelivered');
      case kEnrollmentStatusExpired:
        _expire(attempt);
      case kEnrollmentStatusExhausted:
        _fail(attempt, 'challenge_exhausted');
      default:
        _emitPending(attempt, lastError: 'challenge_uncertain');
    }
  }

  void _applyBeginError(_Attempt attempt, Object error) {
    if (!_isCurrent(attempt) || attempt.confirmStarted) {
      return;
    }
    if (error is EnrollmentBackendException &&
        error.code != 'challenge_uncertain') {
      final code = error.code == 'delivery_rejected'
          ? 'challenge_undelivered'
          : error.code;
      _fail(attempt, code);
      return;
    }
    _noteBeginUncertain(attempt);
  }

  void _noteBeginUncertain(_Attempt attempt) {
    if (!_isCurrent(attempt) ||
        attempt.confirmStarted ||
        attempt.beginSettled && _state.isRegistered) {
      return;
    }
    if (attempt.beginSettled &&
        _state.phase == ProofOfReceiptEnrollmentPhase.failed) {
      return;
    }
    _emitPending(attempt, lastError: 'challenge_uncertain');
  }

  Future<void> _confirm(
    _Attempt attempt,
    EnrollmentChallengeMessage message,
  ) async {
    attempt.heldProof = message.proof;
    final future = _backend.confirm(
      credential: attempt.credential,
      projectId: attempt.projectId,
      androidAppId: attempt.androidAppId,
      installationId: attempt.installationId,
      registrationToken: attempt.registrationToken,
      enrollmentRequestId: attempt.enrollmentRequestId,
      proof: message.proof,
    );
    unawaited(
      future
          .then<void>((confirmation) async {
            attempt.confirmSettled = true;
            try {
              if (!_confirmationMatches(attempt, confirmation)) {
                _addUnresolvedConfirmation(
                  attempt,
                  reason: 'confirmation_mismatch',
                );
                return;
              }
              _removeOperation(_confirmOperationId(attempt.enrollmentRequestId));
              if (_isCurrent(attempt)) {
                _adopt(attempt, confirmation);
              } else {
                await _cleanupLate(attempt, confirmation);
              }
            } finally {
              attempt.releaseIfOwned();
            }
          })
          .catchError((Object error, StackTrace stackTrace) async {
            attempt.confirmSettled = true;
            try {
              if (error is EnrollmentBackendException) {
                _removeOperation(
                  _confirmOperationId(attempt.enrollmentRequestId),
                );
                if (_isCurrent(attempt)) {
                  _fail(attempt, error.code);
                }
              } else {
                await _handleAmbiguousConfirmation(attempt);
              }
            } finally {
              attempt.releaseIfOwned();
            }
          }),
    );
    try {
      await future.timeout(_operationTimeout);
    } on TimeoutException {
      if (!attempt.confirmSettled) {
        _addOperation(
          EnrollmentUnresolvedOperation(
            operationId: _confirmOperationId(attempt.enrollmentRequestId),
            ownerUid: attempt.sessionUid,
            enrollmentRequestId: attempt.enrollmentRequestId,
            reason: 'confirmation_unresolved',
          ),
        );
        if (_isCurrent(attempt)) {
          _emit(
            _state.copyWith(
              phase: ProofOfReceiptEnrollmentPhase.confirming,
              lastError: 'confirmation_timeout',
            ),
          );
        }
      }
    } catch (_) {
      // The listener above applies a definite confirm error.
    }
  }

  void _adopt(_Attempt attempt, EnrollmentConfirmation confirmation) {
    if (!_isCurrent(attempt) || !_confirmationMatches(attempt, confirmation)) {
      if (_isCurrent(attempt)) {
        _fail(attempt, 'confirmation_rejected');
      }
      return;
    }
    _pending = null;
    _bound = _BoundRegistration(
      credential: attempt.credential,
      ownerUid: confirmation.ownerUid,
      projectId: confirmation.projectId,
      androidAppId: confirmation.androidAppId,
      installationId: confirmation.installationId,
      bindingGeneration: confirmation.bindingGeneration,
    );
    attempt.credentialOwned = false;
    attempt.releaseIfOwned();
    _emit(
      ProofOfReceiptEnrollmentState(
        phase: ProofOfReceiptEnrollmentPhase.registered,
        enrollmentRequestId: confirmation.enrollmentRequestId,
        installationId: confirmation.installationId,
        tokenFingerprint: attempt.tokenFingerprint,
        registration: confirmation,
      ),
    );
  }

  Future<void> _cleanupLate(
    _Attempt attempt,
    EnrollmentConfirmation confirmation,
  ) async {
    if (!_confirmationMatches(attempt, confirmation) ||
        !attempt.credentialOwned) {
      _addUnresolvedConfirmation(attempt, reason: 'confirmation_unresolved');
      return;
    }
    await _deactivateExact(
      credential: attempt.credential,
      ownerUid: attempt.sessionUid,
      projectId: attempt.projectId,
      androidAppId: attempt.androidAppId,
      installationId: attempt.installationId,
      bindingGeneration: confirmation.bindingGeneration,
      enrollmentRequestId: attempt.enrollmentRequestId,
      releaseCredential: false,
    );
  }

  Future<void> _deactivateBound(_BoundRegistration bound) {
    return _deactivateExact(
      credential: bound.credential,
      ownerUid: bound.ownerUid,
      projectId: bound.projectId,
      androidAppId: bound.androidAppId,
      installationId: bound.installationId,
      bindingGeneration: bound.bindingGeneration,
      releaseCredential: true,
    );
  }

  Future<void> _deactivateExact({
    required PushAccountCredential credential,
    required String ownerUid,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required int bindingGeneration,
    String? enrollmentRequestId,
    required bool releaseCredential,
  }) async {
    final operationId = _bindingOperationId(
      ownerUid: ownerUid,
      installationId: installationId,
      bindingGeneration: bindingGeneration,
    );
    final future = _backend.deactivate(
      credential: credential,
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      bindingGeneration: bindingGeneration,
    );
    _inFlightCleanups.update(
      operationId,
      (count) => count + 1,
      ifAbsent: () => 1,
    );
    void settle(EnrollmentDeactivateResult result) {
      const settled = <String>{
        'deactivated',
        'already_inactive',
        'not_found',
        'generation_mismatch',
      };
      if (result.deactivated || settled.contains(result.outcome)) {
        _removeOperation(operationId);
        if (enrollmentRequestId != null) {
          _removeOperation(_confirmOperationId(enrollmentRequestId));
          _releaseHold(_confirmOperationId(enrollmentRequestId));
        }
        return;
      }
      _addOperation(
        EnrollmentUnresolvedOperation(
          operationId: operationId,
          ownerUid: ownerUid,
          enrollmentRequestId: enrollmentRequestId,
          bindingGeneration: bindingGeneration,
          reason: 'cleanup_failed',
        ),
      );
    }

    try {
      settle(await future.timeout(_operationTimeout));
    } on TimeoutException {
      _addOperation(
        EnrollmentUnresolvedOperation(
          operationId: operationId,
          ownerUid: ownerUid,
          enrollmentRequestId: enrollmentRequestId,
          bindingGeneration: bindingGeneration,
          reason: 'cleanup_failed',
        ),
      );
      unawaited(
        future.then<void>(
          settle,
          onError: (Object _, StackTrace _) {
            _addOperation(
              EnrollmentUnresolvedOperation(
                operationId: operationId,
                ownerUid: ownerUid,
                enrollmentRequestId: enrollmentRequestId,
                bindingGeneration: bindingGeneration,
                reason: 'cleanup_failed',
              ),
            );
          },
        ),
      );
    } catch (_) {
      _addOperation(
        EnrollmentUnresolvedOperation(
          operationId: operationId,
          ownerUid: ownerUid,
          enrollmentRequestId: enrollmentRequestId,
          bindingGeneration: bindingGeneration,
          reason: 'cleanup_failed',
        ),
      );
    } finally {
      final remaining = (_inFlightCleanups[operationId] ?? 1) - 1;
      if (remaining <= 0) {
        _inFlightCleanups.remove(operationId);
      } else {
        _inFlightCleanups[operationId] = remaining;
      }
      if (releaseCredential) {
        credential.release();
      }
    }
  }

  Future<void> _handleAmbiguousConfirmation(_Attempt attempt) async {
    final activated = await _statusSaysActivated(attempt);
    if (activated == false) {
      _removeOperation(_confirmOperationId(attempt.enrollmentRequestId));
      if (_isCurrent(attempt)) {
        _fail(attempt, 'confirmation_not_activated');
      }
      return;
    }
    _addUnresolvedConfirmation(attempt, reason: 'confirmation_unresolved');
    if (_isCurrent(attempt)) {
      _emit(
        ProofOfReceiptEnrollmentState(
          phase: ProofOfReceiptEnrollmentPhase.confirming,
          enrollmentRequestId: attempt.enrollmentRequestId,
          installationId: attempt.installationId,
          tokenFingerprint: attempt.tokenFingerprint,
        ),
      );
    }
  }

  /// `true` when status shows an outcome that still has no binding generation
  /// the client may deactivate. `false` only for a terminal status the
  /// backend cannot later transition to confirmed. Null when the observation
  /// cannot prove that the registration is absent.
  ///
  /// `pending` is open: the lost confirm may still commit after this read.
  /// `delivery_uncertain` can also still become confirmed. `expired`,
  /// `exhausted`, and `delivery_rejected` are terminal. The public challenge
  /// view has no binding generation, so a confirmed status is not used to
  /// deactivate anything.
  Future<bool?> _statusSaysActivated(_Attempt attempt) async {
    if (!attempt.credentialOwned) {
      return null;
    }
    try {
      final view = await _backend
          .status(
            credential: attempt.credential,
            projectId: attempt.projectId,
            androidAppId: attempt.androidAppId,
            installationId: attempt.installationId,
            enrollmentRequestId: attempt.enrollmentRequestId,
          )
          .timeout(_operationTimeout);
      if (!_viewMatches(attempt, view)) {
        return null;
      }
      switch (view.status) {
        case kEnrollmentStatusExpired:
        case kEnrollmentStatusDeliveryRejected:
        case kEnrollmentStatusExhausted:
          return false;
        case kEnrollmentStatusConfirmed:
        case kEnrollmentStatusDeliveryUncertain:
          return true;
        default:
          return null;
      }
    } catch (_) {
      return null;
    }
  }

  void _expire(_Attempt attempt) {
    if (attempt.confirmStarted) {
      return;
    }
    attempt.releaseIfOwned();
    if (!_isCurrent(attempt)) {
      return;
    }
    _pending = null;
    _emit(
      ProofOfReceiptEnrollmentState(
        phase: ProofOfReceiptEnrollmentPhase.expired,
        enrollmentRequestId: attempt.enrollmentRequestId,
        installationId: attempt.installationId,
        tokenFingerprint: attempt.tokenFingerprint,
      ),
    );
  }

  void _fail(_Attempt attempt, String code) {
    attempt.releaseIfOwned();
    if (_disposed || attempt.generation != _generation || _pending != attempt) {
      return;
    }
    _pending = null;
    _emit(
      ProofOfReceiptEnrollmentState(
        phase: ProofOfReceiptEnrollmentPhase.failed,
        lastError: code,
      ),
    );
  }

  void _emitPending(_Attempt attempt, {String? lastError}) {
    if (!_isCurrent(attempt)) {
      return;
    }
    _emit(
      ProofOfReceiptEnrollmentState(
        phase: attempt.confirmStarted
            ? ProofOfReceiptEnrollmentPhase.confirming
            : ProofOfReceiptEnrollmentPhase.pending,
        enrollmentRequestId: attempt.enrollmentRequestId,
        installationId: attempt.installationId,
        tokenFingerprint: attempt.tokenFingerprint,
        lastError: lastError,
      ),
    );
  }

  void _failClosed(String code) {
    if (_disposed || _pending != null) {
      return;
    }
    _emit(
      ProofOfReceiptEnrollmentState(
      phase: ProofOfReceiptEnrollmentPhase.failed,
      lastError: code,
    ),
  );
  }

  void _onAccountChanged() {
    if (_disposed) {
      return;
    }
    if (!isEmergencyAlertPushRuntimeEligible) {
      _dropLocalContext(ProofOfReceiptEnrollmentPhase.inactive);
      return;
    }
    final session = _accountSession.state;
    final bound = _bound;
    if (_unverifiedProfileGrace > Duration.zero &&
        session is AccountSessionProfileUnverified &&
        bound != null &&
        session.identity.uid == bound.ownerUid &&
        _credentials.currentUid == bound.ownerUid) {
      // An existing binding can survive a brief cache-only snapshot.
      // Enrollment and incident access still require a verified profile.
      _profileGraceTimer ??= Timer(_unverifiedProfileGrace, () {
        if (identical(_bound, bound)) {
          _dropLocalContext(ProofOfReceiptEnrollmentPhase.idle);
        }
      });
      return;
    }
    _cancelProfileGrace();
    final ready = _readyCaretaker();
    if (ready == null) {
      _dropLocalContext(ProofOfReceiptEnrollmentPhase.idle);
      return;
    }
    final pendingUid = _pending?.sessionUid;
    final registeredUid = _state.registration?.ownerUid;
    if ((pendingUid != null && pendingUid != ready.uid) ||
        (registeredUid != null && registeredUid != ready.uid)) {
      _dropLocalContext(ProofOfReceiptEnrollmentPhase.idle);
      return;
    }
    if (_state.phase == ProofOfReceiptEnrollmentPhase.inactive) {
      _emit(
        const ProofOfReceiptEnrollmentState(
          phase: ProofOfReceiptEnrollmentPhase.idle,
        ),
      );
    }
  }

  void _dropLocalContext(ProofOfReceiptEnrollmentPhase phase) {
    _cancelProfileGrace();
    final previous = _pending;
    final bound = _bound;
    final prepActive = _prep != null && _prep!.open;
    final hadWork = previous != null || bound != null;
    if (!hadWork &&
        !prepActive &&
        _state.phase == phase &&
        _state.registration == null &&
        _state.enrollmentRequestId == null) {
      return;
    }
    if (prepActive) {
      _cancelPrep();
    }
    if (hadWork) {
      _generation += 1;
    }
    _pending = null;
    _bound = null;
    if (previous != null && !previous.confirmStarted) {
      previous.releaseIfOwned();
    }
    if (bound != null) {
      unawaited(_deactivateBound(bound));
    }
    if (_disposed) {
      return;
    }
    _emit(
      ProofOfReceiptEnrollmentState(
        phase: phase,
        lastError: _operations.isEmpty ? null : _state.lastError,
      ),
    );
  }

  void _supersede() {
    _cancelProfileGrace();
    _cancelPrep();
    _generation += 1;
    final previous = _pending;
    final bound = _bound;
    _pending = null;
    _bound = null;
    if (previous != null && !previous.confirmStarted) {
      previous.releaseIfOwned();
    }
    if (bound != null) {
      unawaited(_deactivateBound(bound));
    }
  }

  void _cancelProfileGrace() {
    _profileGraceTimer?.cancel();
    _profileGraceTimer = null;
  }

  void _cancelPrep() {
    _epoch += 1;
    final prep = _prep;
    if (prep != null) {
      prep.open = false;
    }
    _prep = null;
  }

  bool _prepCurrent(_Prep prep) {
    return !_disposed &&
        prep.open &&
        identical(_prep, prep) &&
        prep.epoch == _epoch &&
        isEmergencyAlertPushRuntimeEligible &&
        _readyCaretaker()?.uid == prep.uid;
  }

  void _addOperation(EnrollmentUnresolvedOperation operation) {
    if (operation.reason == 'cleanup_failed' &&
        _verifiedCleanups.contains(operation.operationId)) {
      return;
    }
    _operations.removeWhere(
      (item) => item.operationId == operation.operationId,
    );
    _operations.add(operation);
    if (!_disposed) {
      _emit(_state);
    }
  }

  void _removeOperation(String operationId) {
    final before = _operations.length;
    _operations.removeWhere((item) => item.operationId == operationId);
    if (before != _operations.length && !_disposed) {
      _emit(_state);
    }
  }

  /// How many lost confirmations still retain a proof and credential.
  ///
  /// The proof and credential themselves are not exposed.
  @visibleForTesting
  int get debugRetainedRecoveryCount => _holds.length;

  void _addUnresolvedConfirmation(_Attempt attempt, {required String reason}) {
    if (reason == 'confirmation_unresolved' && attempt.credentialOwned) {
      final hold = _ReconciliationHold(
        credential: attempt.credential,
        registrationToken: attempt.registrationToken,
        proof: attempt.heldProof ?? '',
        ownerUid: attempt.sessionUid,
        projectId: attempt.projectId,
        androidAppId: attempt.androidAppId,
        installationId: attempt.installationId,
        tokenFingerprint: attempt.tokenFingerprint,
        enrollmentRequestId: attempt.enrollmentRequestId,
        sessionGeneration: attempt.generation,
      );
      if (hold.retainsReplayMaterial) {
        _holds[_confirmOperationId(attempt.enrollmentRequestId)] = hold;
        attempt.credentialOwned = false;
        attempt.releaseIfOwned();
      } else {
        hold.release();
      }
    }
    _addOperation(
      EnrollmentUnresolvedOperation(
        operationId: _confirmOperationId(attempt.enrollmentRequestId),
        ownerUid: attempt.sessionUid,
        enrollmentRequestId: attempt.enrollmentRequestId,
        reason: reason,
      ),
    );
  }

  String _confirmOperationId(String enrollmentRequestId) =>
      'confirm:$enrollmentRequestId';

  String _bindingOperationId({
    required String ownerUid,
    required String installationId,
    required int bindingGeneration,
  }) => 'binding:$ownerUid:$installationId:$bindingGeneration';

  void _releaseHold(String operationId) {
    final hold = _holds.remove(operationId);
    hold?.release();
  }

  bool _confirmationMatchesHold(
    _ReconciliationHold hold,
    EnrollmentConfirmation confirmation,
  ) {
    return confirmation.active &&
        confirmation.bindingGeneration >= 1 &&
        confirmation.ownerUid == hold.ownerUid &&
        confirmation.projectId == hold.projectId &&
        confirmation.androidAppId == hold.androidAppId &&
        confirmation.installationId == hold.installationId &&
        confirmation.enrollmentRequestId == hold.enrollmentRequestId;
  }

  bool _isCurrent(_Attempt attempt) {
    if (_disposed ||
        attempt.generation != _generation ||
        !identical(_pending, attempt)) {
      return false;
    }
    if (!isEmergencyAlertPushRuntimeEligible) {
      return false;
    }
    if (emergencyAlertPushEnvironment != attempt.projectId) {
      return false;
    }
    final ready = _readyCaretaker();
    return ready != null && ready.uid == attempt.sessionUid;
  }

  bool _messageMatches(_Attempt attempt, EnrollmentChallengeMessage message) {
    return message.projectId == attempt.projectId &&
        message.androidAppId == attempt.androidAppId &&
        message.ownerUid == attempt.sessionUid &&
        message.installationId == attempt.installationId &&
        message.enrollmentRequestId == attempt.enrollmentRequestId &&
        message.tokenFingerprint == attempt.tokenFingerprint;
  }

  bool _viewMatches(_Attempt attempt, EnrollmentChallengeView view) {
    return view.enrollmentRequestId == attempt.enrollmentRequestId &&
        view.projectId == attempt.projectId &&
        view.androidAppId == attempt.androidAppId &&
        view.ownerUid == attempt.sessionUid &&
        view.installationId == attempt.installationId &&
        view.tokenFingerprint == attempt.tokenFingerprint;
  }

  bool _confirmationMatches(
    _Attempt attempt,
    EnrollmentConfirmation confirmation,
  ) {
    return confirmation.active &&
        confirmation.bindingGeneration >= 1 &&
        confirmation.ownerUid == attempt.sessionUid &&
        confirmation.projectId == attempt.projectId &&
        confirmation.androidAppId == attempt.androidAppId &&
        confirmation.installationId == attempt.installationId &&
        confirmation.enrollmentRequestId == attempt.enrollmentRequestId;
  }

  AuthenticatedIdentity? _readyCaretaker() {
    final session = _accountSession.state;
    if (session is! AccountSessionReady) {
      return null;
    }
    if (session.profile.role != AccountRole.caretaker ||
        session.profile.status != AccountStatus.active) {
      return null;
    }
    return session.identity;
  }

  String _defaultRequestId() {
    _requestCounter += 1;
    final millis = _clock().toUtc().millisecondsSinceEpoch;
    return 'enroll_${millis}_$_requestCounter';
  }

  bool _tokenAcceptable(String token) {
    return token.isNotEmpty &&
        token.length <= 4096 &&
        token == token.trim() &&
        !token.contains(' ') &&
        !token.contains('\r') &&
        !token.contains('\n') &&
        !token.contains('\x00');
  }

  bool _safeInstallation(String installationId) =>
      enrollmentSafeId(installationId);

  void _emit(ProofOfReceiptEnrollmentState next) {
    if (_disposed) {
      return;
    }
    final operationError = _operations.isEmpty
        ? null
        : kEnrollmentCleanupUncertainMessage;
    final nextError = next.lastError == kEnrollmentCleanupUncertainMessage
        ? null
        : next.lastError;
    _state = ProofOfReceiptEnrollmentState(
      phase: next.phase,
      enrollmentRequestId: next.enrollmentRequestId,
      installationId: next.installationId,
      tokenFingerprint: next.tokenFingerprint,
      registration: next.registration,
      lastError: operationError ?? nextError,
      unresolvedOperations: List<EnrollmentUnresolvedOperation>.unmodifiable(
        _operations,
      ),
    );
    notifyListeners();
  }
}

class _Attempt {
  _Attempt({
    required this.generation,
    required this.sessionUid,
    required this.projectId,
    required this.androidAppId,
    required this.installationId,
    required this.tokenFingerprint,
    required this.enrollmentRequestId,
    required this.credential,
    required String registrationToken,
    required this.expiresAt,
  }) : _registrationToken = registrationToken;

  final int generation;
  final String sessionUid;
  final String projectId;
  final String androidAppId;
  final String installationId;
  final String tokenFingerprint;
  final String enrollmentRequestId;
  final PushAccountCredential credential;
  String _registrationToken;
  DateTime expiresAt;
  bool confirmStarted = false;
  bool beginSettled = false;
  bool confirmSettled = false;
  bool credentialOwned = true;
  String? heldProof;

  String get registrationToken => _registrationToken;

  /// Drops the device token. Releases the ID token only if this attempt still
  /// owns it. A confirmed binding transfers ownership to the controller.
  void releaseIfOwned() {
    _registrationToken = '';
    heldProof = null;
    if (!credentialOwned) {
      return;
    }
    credentialOwned = false;
    credential.release();
  }
}

class _Prep {
  _Prep({required this.epoch, required this.uid});

  final int epoch;
  final String uid;
  bool open = true;
}

class _ReconciliationHold {
  _ReconciliationHold({
    required this.credential,
    required this.registrationToken,
    required this.proof,
    required this.ownerUid,
    required this.projectId,
    required this.androidAppId,
    required this.installationId,
    required this.tokenFingerprint,
    required this.enrollmentRequestId,
    required this.sessionGeneration,
  });

  final PushAccountCredential credential;
  String registrationToken;
  String proof;
  final String ownerUid;
  final String projectId;
  final String androidAppId;
  final String installationId;
  final String tokenFingerprint;
  final String enrollmentRequestId;
  final int sessionGeneration;
  bool inFlight = false;

  /// The public status view has no binding generation. Replaying confirm
  /// with this token and proof is the existing way to learn one.
  bool get retainsReplayMaterial =>
      registrationToken.isNotEmpty && proof.isNotEmpty;

  void discardSecrets() {
    registrationToken = '';
    proof = '';
  }

  void release() {
    discardSecrets();
    credential.release();
  }

  @override
  String toString() =>
      'Recovery(request: $enrollmentRequestId, owner: $ownerUid, '
      'generationSession: $sessionGeneration)';
}

class _BoundRegistration {
  _BoundRegistration({
    required this.credential,
    required this.ownerUid,
    required this.projectId,
    required this.androidAppId,
    required this.installationId,
    required this.bindingGeneration,
  });

  final PushAccountCredential credential;
  final String ownerUid;
  final String projectId;
  final String androidAppId;
  final String installationId;
  final int bindingGeneration;
}
