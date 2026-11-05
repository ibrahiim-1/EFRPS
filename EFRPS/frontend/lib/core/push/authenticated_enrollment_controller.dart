import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../accounts/account_profile_schema.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import 'emergency_alert_push_feature.dart';
import 'fcm_token_probe.dart';
import 'http_proof_of_receipt_enrollment_backend.dart';
import 'proof_of_receipt_enrollment_backend.dart';
import 'proof_of_receipt_enrollment_controller.dart';
import 'push_messaging_adapter.dart';
import 'push_installation_store.dart';
import 'push_registration_credentials.dart';

enum AuthenticatedEnrollmentAction {
  idle,
  unavailable,
  caretakerRequired,
  preparing,
  permissionDenied,
  tokenUnavailable,
  requested,
  failed,
}

/// Explicit enrollment for the existing authenticated account session.
///
/// Borrows the account session, credentials, token source, and message stream.
/// Owns the proof controller and its subscriptions. Construction never reads a
/// token, prompts for permission, begins enrollment, or creates an identity.
/// [pendingLifetime] is explicit: this does not approve a production policy.
class AuthenticatedEnrollmentController extends ChangeNotifier {
  AuthenticatedEnrollmentController({
    required this.accountSession,
    required ProofOfReceiptEnrollmentBackend backend,
    required PushRegistrationCredentialProvider credentials,
    required FcmTokenSource tokens,
    required Stream<Map<String, String>> messages,
    required Duration pendingLifetime,
    PushInstallationStore? installationStore,
    Duration operationTimeout = const Duration(seconds: 12),
    Duration tokenStepTimeout = const Duration(seconds: 30),
    Duration unverifiedProfileGrace = Duration.zero,
  }) : _credentials = credentials,
       _tokens = tokens,
       _tokenStepTimeout = tokenStepTimeout {
    if (tokenStepTimeout <= Duration.zero) {
      throw ArgumentError.value(tokenStepTimeout, 'tokenStepTimeout');
    }
    _enrollment = ProofOfReceiptEnrollmentController(
      accountSession: accountSession,
      backend: backend,
      credentials: credentials,
      pendingLifetime: pendingLifetime,
      installationStore: installationStore,
      operationTimeout: operationTimeout,
      unverifiedProfileGrace: unverifiedProfileGrace,
    );
    _enrollment.addListener(_onEnrollmentChanged);
    accountSession.addListener(_onAccountChanged);
    _eligibleUid = _readyUid;
    _messages = messages.listen(
      _enrollment.receiveChallenge,
      onError: (Object _, StackTrace _) {
        if (!_disposed) {
          _action = AuthenticatedEnrollmentAction.failed;
          notifyListeners();
        }
      },
    );
  }

  /// Binds credentials to the explicit FirebaseAuth used by the login service.
  /// No FirebaseAuth.instance fallback and no mocked identity substitution.
  factory AuthenticatedEnrollmentController.firebase({
    required FirebaseAuth auth,
    required AccountSessionController accountSession,
    required ProofOfReceiptEnrollmentBackend backend,
    required FcmTokenSource tokens,
    required Stream<Map<String, String>> messages,
    required Duration pendingLifetime,
    PushInstallationStore? installationStore,
  }) {
    if (auth.app.options.projectId != kEnrollmentHttpProjectId) {
      throw ArgumentError('Enrollment requires the development Auth project.');
    }
    return AuthenticatedEnrollmentController(
      accountSession: accountSession,
      backend: backend,
      credentials: credentialsFromFirebaseAuth(auth),
      tokens: tokens,
      messages: messages,
      pendingLifetime: pendingLifetime,
      installationStore: installationStore,
    );
  }

  final AccountSessionController accountSession;
  final PushRegistrationCredentialProvider _credentials;
  final FcmTokenSource _tokens;
  final Duration _tokenStepTimeout;
  late final ProofOfReceiptEnrollmentController _enrollment;
  StreamSubscription<Map<String, String>>? _messages;
  String? _eligibleUid;
  int _operation = 0;
  bool _busy = false;
  bool _disposed = false;
  AuthenticatedEnrollmentAction _action = AuthenticatedEnrollmentAction.idle;

  ProofOfReceiptEnrollmentState get state => _enrollment.state;
  AuthenticatedEnrollmentAction get action => _action;
  bool get busy => _busy;

  void reconcileVerifiedCleanup({
    required String ownerUid,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required int bindingGeneration,
    required EnrollmentDeactivateResult result,
  }) => _enrollment.reconcileVerifiedCleanup(
    ownerUid: ownerUid,
    projectId: projectId,
    androidAppId: androidAppId,
    installationId: installationId,
    bindingGeneration: bindingGeneration,
    result: result,
  );

  bool get isEnabled =>
      !_disposed &&
      isEmergencyAlertPushRuntimeEligible &&
      emergencyAlertPushEnvironment == kEnrollmentHttpProjectId;

  bool get isRegistered =>
      state.isRegistered && !state.cleanupUncertain && state.lastError == null;

  bool get canStart =>
      isEnabled &&
      !_busy &&
      !isRegistered &&
      !state.cleanupUncertain &&
      _readyUid != null &&
      _credentials.currentUid == _readyUid;

  String? get _readyUid {
    final current = accountSession.state;
    if (current is! AccountSessionReady ||
        current.profile.uid != current.identity.uid ||
        current.profile.role != AccountRole.caretaker ||
        current.profile.status != AccountStatus.active) {
      return null;
    }
    return current.identity.uid;
  }

  bool _current(int operation, String uid) =>
      !_disposed &&
      operation == _operation &&
      isEnabled &&
      _readyUid == uid &&
      _credentials.currentUid == uid;

  /// Every asynchronous token step stays bound to the initiating session.
  /// A sign-out/re-login of the same uid also invalidates that operation.
  Future<void> startEnrollment() async {
    if (_disposed || _busy || isRegistered || state.cleanupUncertain) {
      return;
    }
    if (!isEnabled) {
      _action = AuthenticatedEnrollmentAction.unavailable;
      notifyListeners();
      return;
    }
    final uid = _readyUid;
    if (uid == null || _credentials.currentUid != uid) {
      _action = AuthenticatedEnrollmentAction.caretakerRequired;
      notifyListeners();
      return;
    }
    final operation = ++_operation;
    _busy = true;
    _action = AuthenticatedEnrollmentAction.preparing;
    notifyListeners();
    try {
      await _tokens.setAutoInitEnabled(false).timeout(_tokenStepTimeout);
      if (!_current(operation, uid)) return;
      final permission = await _tokens.requestPermission().timeout(
        _tokenStepTimeout,
      );
      if (!_current(operation, uid)) return;
      if (permission != PushPermissionStatus.granted) {
        _action = AuthenticatedEnrollmentAction.permissionDenied;
        return;
      }
      final token = await _tokens.getToken().timeout(_tokenStepTimeout);
      if (!_current(operation, uid)) return;
      if (token == null || token.isEmpty) {
        _action = AuthenticatedEnrollmentAction.tokenUnavailable;
        return;
      }
      await _enrollment.enroll(registrationToken: token);
      if (_current(operation, uid)) {
        _action = AuthenticatedEnrollmentAction.requested;
      }
    } catch (_) {
      if (_current(operation, uid)) {
        _action = AuthenticatedEnrollmentAction.failed;
      }
    } finally {
      if (!_disposed && operation == _operation) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  void _onEnrollmentChanged() {
    if (!_disposed) notifyListeners();
  }

  void _onAccountChanged() {
    final uid = _readyUid;
    if (uid != _eligibleUid) {
      _eligibleUid = uid;
      ++_operation;
      _busy = false;
      _action = AuthenticatedEnrollmentAction.idle;
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_operation;
    accountSession.removeListener(_onAccountChanged);
    _enrollment.removeListener(_onEnrollmentChanged);
    unawaited(_messages?.cancel());
    _enrollment.dispose();
    super.dispose();
  }
}
