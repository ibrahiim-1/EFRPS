import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/auth_models.dart';
import '../auth/auth_session_controller.dart';
import 'account_profile_models.dart';
import 'account_profile_observation.dart';
import 'account_profile_schema.dart';
import 'account_profile_service.dart';
import 'account_session_state.dart';

/// Coordinates [AuthSessionController] with account-profile observation.
///
/// **Ownership:** borrows [authSession] and [profileService] (does not dispose
/// them). Owns its auth listener registration and profile stream subscription;
/// [dispose] cancels those only.
///
/// **Role-entry freshness:** [AccountSessionReady] requires a valid active
/// profile whose UID matches the authenticated UID, from a server-confirmed
/// snapshot with no pending writes. Cache-only or pending observations stay
/// [AccountSessionProfileUnverified]. A cache miss is not treated as a
/// confirmed missing profile. Pending server-timestamp documents are not
/// permanently blocked as malformed; they are reassessed when a
/// server-confirmed snapshot arrives.
///
/// Authentication alone never becomes Ready. Profiles are never auto-created.
/// Ready is account context only — not resource authorization or routing.
class AccountSessionController extends ChangeNotifier {
  AccountSessionController({
    required AuthSessionController authSession,
    required AccountProfileService profileService,
  }) : _authSession = authSession,
       _profileService = profileService {
    _authSession.addListener(_onAuthSessionChanged);
    _onAuthSessionChanged();
  }

  final AuthSessionController _authSession;
  final AccountProfileService _profileService;

  StreamSubscription<AccountProfileObservation>? _profileSubscription;
  AccountSessionState _state = const AccountSessionWaitingForAuth();
  int _generation = 0;
  String? _watchedUid;
  bool _disposed = false;

  AccountSessionState get state => _state;

  AuthenticatedIdentity? get currentIdentity {
    final state = _state;
    return switch (state) {
      AccountSessionProfileUnverified(:final identity) => identity,
      AccountSessionMissingProfile(:final identity) => identity,
      AccountSessionReady(:final identity) => identity,
      AccountSessionBlocked(:final identity) => identity,
      AccountSessionFailure(:final identity) => identity,
      _ => null,
    };
  }

  AccountProfile? get currentProfile {
    final state = _state;
    if (state is AccountSessionReady) {
      return state.profile;
    }
    return null;
  }

  /// Restarts profile observation for the current authenticated account.
  void retryProfileObservation() {
    if (_disposed) {
      return;
    }
    final identity = _identityFromAuthSession();
    if (identity == null) {
      return;
    }
    _beginProfileObservation(identity);
  }

  void _onAuthSessionChanged() {
    if (_disposed) {
      return;
    }

    final authState = _authSession.state;
    switch (authState) {
      case AuthSessionLoading():
        _cancelProfileObservation(bumpGeneration: true);
        _setState(const AccountSessionWaitingForAuth());
      case AuthSessionSignedOut():
        _cancelProfileObservation(bumpGeneration: true);
        _setState(const AccountSessionSignedOut());
      case AuthSessionFailure(:final error):
        _cancelProfileObservation(bumpGeneration: true);
        _setState(AccountSessionFailure(error: error));
      case AuthSessionAuthenticated(:final identity):
        if (_watchedUid == identity.uid && _profileSubscription != null) {
          return;
        }
        _beginProfileObservation(identity);
    }
  }

  AuthenticatedIdentity? _identityFromAuthSession() {
    final authState = _authSession.state;
    if (authState is AuthSessionAuthenticated) {
      return authState.identity;
    }
    return null;
  }

  void _beginProfileObservation(AuthenticatedIdentity identity) {
    final generation = ++_generation;
    _watchedUid = identity.uid;
    _cancelProfileObservation(bumpGeneration: false);
    _setState(AccountSessionProfileUnverified(identity));

    _profileSubscription = _profileService
        .watchOwnProfileObservations(identity: identity)
        .listen(
          (observation) {
            if (!_isCurrentObservation(
              generation: generation,
              uid: identity.uid,
            )) {
              return;
            }
            _applyObservation(identity: identity, observation: observation);
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!_isCurrentObservation(
              generation: generation,
              uid: identity.uid,
            )) {
              return;
            }
            _setState(AccountSessionFailure(error: error, identity: identity));
          },
          cancelOnError: false,
        );
  }

  void _applyObservation({
    required AuthenticatedIdentity identity,
    required AccountProfileObservation observation,
  }) {
    if (!observation.isServerConfirmed) {
      _setState(AccountSessionProfileUnverified(identity));
      return;
    }

    if (!observation.exists) {
      _setState(AccountSessionMissingProfile(identity));
      return;
    }

    if (observation.parseError != null) {
      _setState(
        AccountSessionBlocked(
          identity: identity,
          cause: observation.parseError!,
        ),
      );
      return;
    }

    final profile = observation.profile;
    if (profile == null) {
      _setState(
        AccountSessionBlocked(
          identity: identity,
          cause: const AccountProfileException(
            AccountProfileFailureCode.malformedProfile,
            'Account profile is missing after a present observation.',
          ),
        ),
      );
      return;
    }

    if (profile.uid != identity.uid) {
      _setState(
        AccountSessionBlocked(
          identity: identity,
          cause: const AccountProfileException(
            AccountProfileFailureCode.malformedProfile,
            'Account profile UID does not match the authenticated user.',
          ),
        ),
      );
      return;
    }

    if (profile.status != AccountStatus.active) {
      _setState(
        AccountSessionBlocked(
          identity: identity,
          cause: AccountProfileException(
            AccountProfileFailureCode.malformedProfile,
            switch (profile.status) {
              AccountStatus.pending =>
                'Hospital registration is pending Admin approval.',
              AccountStatus.rejected => 'Hospital registration was rejected.',
              _ => 'Account profile is not active.',
            },
          ),
        ),
      );
      return;
    }

    _setState(AccountSessionReady(identity: identity, profile: profile));
  }

  bool _isCurrentObservation({required int generation, required String uid}) {
    return !_disposed && generation == _generation && _watchedUid == uid;
  }

  void _cancelProfileObservation({required bool bumpGeneration}) {
    if (bumpGeneration) {
      _generation += 1;
      _watchedUid = null;
    }
    final subscription = _profileSubscription;
    _profileSubscription = null;
    unawaited(subscription?.cancel());
  }

  void _setState(AccountSessionState next) {
    if (_disposed) {
      return;
    }
    if (_state == next) {
      return;
    }
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _authSession.removeListener(_onAuthSessionChanged);
    _cancelProfileObservation(bumpGeneration: true);
    super.dispose();
  }
}
