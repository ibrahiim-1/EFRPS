import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts/account_profile_models.dart';
import '../accounts/account_profile_service.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import '../auth/auth_models.dart';

/// Phases for authenticated display-name updates owned above form routes.
enum DisplayNameUpdatePhase {
  idle,
  saving,
  waitingForConfirmation,
  succeeded,
  failed,
}

/// Coordinates `users/{uid}` display-name writes with server-confirmed Ready.
///
/// Survives profile-route disposal and temporary [AccountSessionProfileUnverified]
/// while a write is pending. Never treats a pending/cache observation as success.
/// Sign-out / account switch invalidates in-flight operations.
class DisplayNameUpdateWorkflowController extends ChangeNotifier {
  DisplayNameUpdateWorkflowController({
    required AccountSessionController accountSession,
    required AccountProfileService profileService,
  }) : _accountSession = accountSession,
       _profileService = profileService;

  final AccountSessionController _accountSession;
  final AccountProfileService _profileService;

  DisplayNameUpdatePhase _phase = DisplayNameUpdatePhase.idle;
  Object? _lastError;
  String? _pendingUid;
  String? _expectedDisplayName;
  String? _confirmedDisplayName;
  int _operationId = 0;
  bool _disposed = false;

  DisplayNameUpdatePhase get phase => _phase;
  Object? get lastError => _lastError;
  String? get pendingUid => _pendingUid;
  String? get expectedDisplayName => _expectedDisplayName;
  String? get confirmedDisplayName => _confirmedDisplayName;

  bool get isInFlight =>
      _phase == DisplayNameUpdatePhase.saving ||
      _phase == DisplayNameUpdatePhase.waitingForConfirmation;

  bool get hasSuccessResult =>
      _phase == DisplayNameUpdatePhase.succeeded &&
      _confirmedDisplayName != null;

  /// Updates only the signed-in user's display name and waits for Ready
  /// confirmation of the matching profile.
  Future<void> save({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) async {
    if (_disposed || isInFlight) {
      return;
    }

    final prepared = prepareDisplayName(displayName);
    if (prepared.isEmpty) {
      _lastError = const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Full name is required.',
      );
      _confirmedDisplayName = null;
      _setPhase(DisplayNameUpdatePhase.failed);
      return;
    }

    final operationId = ++_operationId;
    _pendingUid = identity.uid;
    _expectedDisplayName = prepared;
    _confirmedDisplayName = null;
    _lastError = null;
    _setPhase(DisplayNameUpdatePhase.saving);

    try {
      await _profileService.updateDisplayName(
        identity: identity,
        displayName: prepared,
      );
      if (!_isCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _setPhase(DisplayNameUpdatePhase.waitingForConfirmation);
      final confirmed = await _waitForConfirmedProfile(
        operationId: operationId,
        uid: identity.uid,
        expectedDisplayName: prepared,
      );
      if (!_isCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _confirmedDisplayName = confirmed.displayName;
      _setPhase(DisplayNameUpdatePhase.succeeded);
    } catch (error) {
      if (!_isCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _lastError = error;
      _confirmedDisplayName = null;
      _setPhase(DisplayNameUpdatePhase.failed);
    }
  }

  /// Clears success/error so the UI can show the result once.
  void acknowledgeResult() {
    if (_disposed || isInFlight) {
      return;
    }
    _lastError = null;
    _confirmedDisplayName = null;
    _expectedDisplayName = null;
    _pendingUid = null;
    _setPhase(DisplayNameUpdatePhase.idle);
  }

  /// Invalidates drafts/results when the signed-in account leaves or changes.
  void clearAfterSignOutOrSwitch() {
    _operationId += 1;
    _pendingUid = null;
    _expectedDisplayName = null;
    _confirmedDisplayName = null;
    _lastError = null;
    _phase = DisplayNameUpdatePhase.idle;
    notifyListeners();
  }

  Future<AccountProfile> _waitForConfirmedProfile({
    required int operationId,
    required String uid,
    required String expectedDisplayName,
  }) async {
    final ready = _accountSession.state;
    if (ready is AccountSessionReady &&
        ready.identity.uid == uid &&
        ready.profile.displayName == expectedDisplayName) {
      return ready.profile;
    }

    final completer = Completer<AccountProfile>();
    void listener() {
      if (!_isCurrent(operationId: operationId, uid: uid)) {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('Display-name update was cancelled.'),
          );
        }
        return;
      }

      final state = _accountSession.state;
      if (state is AccountSessionReady &&
          state.identity.uid == uid &&
          state.profile.displayName == expectedDisplayName) {
        if (!completer.isCompleted) {
          completer.complete(state.profile);
        }
        return;
      }

      if (state is AccountSessionSignedOut ||
          (state is AccountSessionFailure && state.identity?.uid != uid) ||
          (state is AccountSessionReady && state.identity.uid != uid) ||
          (state is AccountSessionMissingProfile &&
              state.identity.uid != uid) ||
          (state is AccountSessionBlocked && state.identity.uid != uid) ||
          (state is AccountSessionProfileUnverified &&
              state.identity.uid != uid)) {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('Signed out or switched accounts during profile save.'),
          );
        }
        return;
      }

      if (state is AccountSessionBlocked && state.identity.uid == uid) {
        if (!completer.isCompleted) {
          completer.completeError(state.cause);
        }
        return;
      }

      if (state is AccountSessionFailure && state.identity?.uid == uid) {
        if (!completer.isCompleted) {
          completer.completeError(state.error);
        }
        return;
      }

      if (state is AccountSessionMissingProfile && state.identity.uid == uid) {
        if (!completer.isCompleted) {
          completer.completeError(
            const AccountProfileException(
              AccountProfileFailureCode.missingProfile,
              'Account profile does not exist.',
            ),
          );
        }
      }
    }

    _accountSession.addListener(listener);
    listener();
    try {
      return await completer.future.timeout(const Duration(seconds: 30));
    } finally {
      _accountSession.removeListener(listener);
    }
  }

  bool _isCurrent({required int operationId, required String uid}) {
    return !_disposed && operationId == _operationId && _pendingUid == uid;
  }

  void _setPhase(DisplayNameUpdatePhase next) {
    if (_disposed) {
      return;
    }
    _phase = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _operationId += 1;
    super.dispose();
  }
}
