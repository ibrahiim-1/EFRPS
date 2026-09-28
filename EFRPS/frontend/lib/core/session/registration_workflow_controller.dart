import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts/account_profile_models.dart';
import '../accounts/account_profile_schema.dart';
import '../accounts/account_profile_service.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import '../auth/auth_models.dart';
import '../auth/auth_service.dart';
import '../auth/auth_session_controller.dart';

void _logRegistrationStage(String stage, {String? detail}) {
  if (!kDebugMode) {
    return;
  }
  final detailPart = detail == null ? '' : ' $detail';
  debugPrint('RegistrationWorkflow stage=$stage$detailPart');
}

/// Phases for Patient/Caretaker registration owned above form/session subtrees.
enum RegistrationWorkflowPhase {
  idle,
  creatingAuth,
  creatingProfile,
  waitingForReady,
  profileSetupFailed,
  complete,
}

/// Coordinates Auth account creation + profile provisioning.
///
/// Survives Auth-session events that would otherwise tear down a form route
/// while `users/{uid}` is still being created. Never deletes Auth accounts.
class RegistrationWorkflowController extends ChangeNotifier {
  RegistrationWorkflowController({
    required AuthSessionController authSession,
    required AccountSessionController accountSession,
    required AccountProfileService profileService,
  }) : _authSession = authSession,
       _accountSession = accountSession,
       _profileService = profileService;

  final AuthSessionController _authSession;
  final AccountSessionController _accountSession;
  final AccountProfileService _profileService;

  RegistrationWorkflowPhase _phase = RegistrationWorkflowPhase.idle;
  String? _pendingDisplayName;
  AccountRole? _pendingRole;
  String? _pendingEmail;
  String? _pendingUid;
  Object? _lastError;
  bool _disposed = false;

  RegistrationWorkflowPhase get phase => _phase;
  String? get pendingDisplayName => _pendingDisplayName;
  AccountRole? get pendingRole => _pendingRole;
  String? get pendingEmail => _pendingEmail;
  String? get pendingUid => _pendingUid;
  Object? get lastError => _lastError;

  bool get isProvisioning =>
      _phase == RegistrationWorkflowPhase.creatingAuth ||
      _phase == RegistrationWorkflowPhase.creatingProfile ||
      _phase == RegistrationWorkflowPhase.waitingForReady;

  bool get needsProfileRetry =>
      _phase == RegistrationWorkflowPhase.profileSetupFailed &&
      _pendingUid != null &&
      _pendingDisplayName != null &&
      _pendingRole != null;

  /// True while registration owns the UI over MissingProfile.
  bool get suppressesMissingProfileGate => isProvisioning || needsProfileRetry;

  Future<void> register({
    required String displayName,
    required String email,
    required String password,
    required AccountRole role,
  }) async {
    if (_disposed || isProvisioning) {
      return;
    }
    if (!AccountRole.clientProvisionable.contains(role)) {
      _lastError = const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Only Patient or Caretaker accounts can be created here.',
      );
      _setPhase(RegistrationWorkflowPhase.idle);
      return;
    }

    final preparedName = prepareDisplayName(displayName);
    final preparedEmail = prepareAuthEmail(email);
    _pendingDisplayName = preparedName;
    _pendingRole = role;
    _pendingEmail = preparedEmail;
    _pendingUid = null;
    _lastError = null;
    _setPhase(RegistrationWorkflowPhase.creatingAuth);
    _logRegistrationStage('creatingAuth');

    try {
      final identity = await _authSession.createAccount(
        email: preparedEmail,
        password: password,
      );
      if (_disposed) {
        return;
      }
      _pendingUid = identity.uid;
      _pendingEmail = identity.email ?? preparedEmail;
      _logRegistrationStage('authSucceeded', detail: 'uidSet=true');
      await _createProfileFor(identity);
    } catch (error) {
      if (_disposed) {
        return;
      }
      _lastError = error;
      final code = error is AuthException
          ? error.code.name
          : error is AccountProfileException
          ? error.code.name
          : 'unknown';
      // Auth did not complete — clear pending secrets-adjacent setup for retry
      // from the form. Do not keep a UID.
      if (_pendingUid == null) {
        _logRegistrationStage('authFailed', detail: 'code=$code');
        _setPhase(RegistrationWorkflowPhase.idle);
      } else {
        _logRegistrationStage('profileFailed', detail: 'code=$code');
        _setPhase(RegistrationWorkflowPhase.profileSetupFailed);
      }
    }
  }

  /// Retries profile creation only (never Auth account creation).
  Future<void> retryProfileCreation() async {
    if (_disposed || !needsProfileRetry) {
      return;
    }
    final identity = _authSession.currentIdentity;
    if (identity == null || identity.uid != _pendingUid) {
      _lastError = StateError(
        'Sign in again to finish account setup for this account.',
      );
      notifyListeners();
      return;
    }
    await _createProfileFor(identity);
  }

  /// Starts profile completion for a restored session with a confirmed missing
  /// profile (Patient/Caretaker only, current UID).
  Future<void> beginMissingProfileCompletion({
    required AuthenticatedIdentity identity,
    required String displayName,
    required AccountRole role,
  }) async {
    if (_disposed || isProvisioning) {
      return;
    }
    if (!AccountRole.clientProvisionable.contains(role)) {
      _lastError = const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Only Patient or Caretaker profiles can be completed here.',
      );
      notifyListeners();
      return;
    }
    _pendingDisplayName = prepareDisplayName(displayName);
    _pendingRole = role;
    _pendingEmail = identity.email;
    _pendingUid = identity.uid;
    _lastError = null;
    await _createProfileFor(identity);
  }

  Future<void> _createProfileFor(AuthenticatedIdentity identity) async {
    final displayName = _pendingDisplayName;
    final role = _pendingRole;
    if (displayName == null || role == null) {
      _setPhase(RegistrationWorkflowPhase.profileSetupFailed);
      return;
    }

    _pendingUid = identity.uid;
    _setPhase(RegistrationWorkflowPhase.creatingProfile);
    try {
      await _profileService.createInitialProfile(
        identity: identity,
        displayName: displayName,
        role: role,
      );
      if (_disposed) {
        return;
      }
      _setPhase(RegistrationWorkflowPhase.waitingForReady);
      await _waitForReady(identity.uid);
      if (_disposed) {
        return;
      }
      _setPhase(RegistrationWorkflowPhase.complete);
      _clearPendingSecrets();
    } catch (error) {
      if (_disposed) {
        return;
      }
      _lastError = error;
      _setPhase(RegistrationWorkflowPhase.profileSetupFailed);
    }
  }

  Future<void> _waitForReady(String uid) async {
    if (_accountSession.state is AccountSessionReady) {
      final ready = _accountSession.state as AccountSessionReady;
      if (ready.identity.uid == uid) {
        return;
      }
    }

    final completer = Completer<void>();
    void listener() {
      if (_disposed) {
        if (!completer.isCompleted) {
          completer.complete();
        }
        return;
      }
      final state = _accountSession.state;
      if (state is AccountSessionReady && state.identity.uid == uid) {
        if (!completer.isCompleted) {
          completer.complete();
        }
        return;
      }
      if (state is AccountSessionBlocked ||
          state is AccountSessionFailure ||
          state is AccountSessionSignedOut) {
        if (!completer.isCompleted) {
          completer.completeError(
            state is AccountSessionFailure
                ? state.error
                : StateError('Account session did not become ready.'),
          );
        }
      }
    }

    _accountSession.addListener(listener);
    listener();
    try {
      await completer.future.timeout(const Duration(seconds: 30));
    } finally {
      _accountSession.removeListener(listener);
    }
  }

  void clearAfterSignOut() {
    _phase = RegistrationWorkflowPhase.idle;
    _pendingDisplayName = null;
    _pendingRole = null;
    _pendingEmail = null;
    _pendingUid = null;
    _lastError = null;
    notifyListeners();
  }

  /// Clears a form-level Auth failure so login/register can start cleanly.
  void clearAuthFailure() {
    if (_disposed || isProvisioning || needsProfileRetry) {
      return;
    }
    if (_lastError == null) {
      return;
    }
    _lastError = null;
    notifyListeners();
  }

  void _clearPendingSecrets() {
    // Passwords are never stored. Keep non-secret fields cleared after success.
    _pendingDisplayName = null;
    _pendingRole = null;
    _pendingEmail = null;
    _pendingUid = null;
    _lastError = null;
  }

  void _setPhase(RegistrationWorkflowPhase next) {
    if (_disposed) {
      return;
    }
    _phase = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
