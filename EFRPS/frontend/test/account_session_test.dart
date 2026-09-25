import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_profile_service.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_service.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';

class ControllableAuthService implements AuthService {
  final _controller = StreamController<AuthenticatedIdentity?>.broadcast();
  AuthenticatedIdentity? _identity;
  int listenerCount = 0;

  @override
  Stream<AuthenticatedIdentity?> authStateChanges() {
    listenerCount += 1;
    return _controller.stream;
  }

  @override
  AuthenticatedIdentity? get currentIdentity => _identity;

  @override
  Future<AuthenticatedIdentity> createAccount({
    required String email,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<AuthenticatedIdentity> signIn({
    required String email,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> signOut() async {
    emit(null);
  }

  @override
  Future<void> requestPasswordReset({required String email}) async {}

  void emit(AuthenticatedIdentity? identity) {
    _identity = identity;
    if (!_controller.isClosed) {
      _controller.add(identity);
    }
  }

  void emitError(Object error) {
    if (!_controller.isClosed) {
      _controller.addError(error);
    }
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}

/// Manual profile observation double — no auto-emit, no network.
///
/// Each watch call captures its listener so tests can [forceEmitOnWatch] onto
/// a cancelled generation (simulating a delayed SDK race).
class ControllableAccountProfileService implements AccountProfileService {
  final watches = <_ProfileWatch>[];
  int watchCallCount = 0;
  final watchUids = <String>[];

  int get activeSubscriptionCount =>
      watches.where((watch) => watch.isListening).length;

  @override
  Future<AccountProfile?> fetchOwnProfile({
    required AuthenticatedIdentity identity,
  }) async {
    return null;
  }

  @override
  Stream<AccountProfileObservation> watchOwnProfileObservations({
    required AuthenticatedIdentity identity,
  }) {
    watchCallCount += 1;
    watchUids.add(identity.uid);
    final watch = _ProfileWatch(uid: identity.uid);
    watches.add(watch);
    return watch.open();
  }

  @override
  Stream<AccountProfile?> watchOwnProfile({
    required AuthenticatedIdentity identity,
  }) {
    return mapOwnProfileObservations(
      watchOwnProfileObservations(identity: identity),
    );
  }

  @override
  Future<AccountProfile> createInitialProfile({
    required AuthenticatedIdentity identity,
    required String displayName,
    required AccountRole role,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<AccountProfile> updateDisplayName({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) {
    throw UnimplementedError();
  }

  void emit(String uid, AccountProfileObservation observation) {
    for (final watch in watches.reversed) {
      if (watch.uid == uid && watch.isListening) {
        watch.deliver(observation);
        return;
      }
    }
  }

  /// Delivers even after subscription cancel — for generation-guard races.
  void forceEmitOnWatch(int index, AccountProfileObservation observation) {
    watches[index].forceDeliver(observation);
  }

  void emitError(String uid, Object error) {
    for (final watch in watches.reversed) {
      if (watch.uid == uid && watch.isListening) {
        watch.deliverError(error);
        return;
      }
    }
  }

  void forceEmitErrorOnWatch(int index, Object error) {
    watches[index].forceDeliverError(error);
  }

  Future<void> dispose() async {
    for (final watch in watches) {
      watch.dispose();
    }
  }
}

class _ProfileWatch {
  _ProfileWatch({required this.uid});

  final String uid;
  bool isListening = false;
  void Function(AccountProfileObservation)? _onData;
  void Function(Object error)? _onError;

  Stream<AccountProfileObservation> open() => _HookedObservationStream(this);

  void deliver(AccountProfileObservation observation) {
    if (isListening) {
      _onData?.call(observation);
    }
  }

  void deliverError(Object error) {
    if (isListening) {
      _onError?.call(error);
    }
  }

  void forceDeliver(AccountProfileObservation observation) {
    _onData?.call(observation);
  }

  void forceDeliverError(Object error) {
    _onError?.call(error);
  }

  void dispose() {
    isListening = false;
  }
}

/// Captures listen callbacks so cancelled generations can still be force-fed.
class _HookedObservationStream extends Stream<AccountProfileObservation> {
  _HookedObservationStream(this._watch);

  final _ProfileWatch _watch;

  @override
  StreamSubscription<AccountProfileObservation> listen(
    void Function(AccountProfileObservation event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    _watch.isListening = true;
    _watch._onData = onData;
    _watch._onError = onError == null
        ? null
        : (Object error) {
            if (onError is void Function(Object, StackTrace)) {
              onError(error, StackTrace.current);
            } else if (onError is void Function(Object)) {
              onError(error);
            } else {
              onError(error, StackTrace.current);
            }
          };
    return _HookedSubscription(
      onCancel: () {
        _watch.isListening = false;
      },
    );
  }
}

class _HookedSubscription
    implements StreamSubscription<AccountProfileObservation> {
  _HookedSubscription({required this.onCancel});

  final void Function() onCancel;
  bool _canceled = false;

  @override
  Future<void> cancel() async {
    if (_canceled) {
      return;
    }
    _canceled = true;
    onCancel();
  }

  @override
  void onData(void Function(AccountProfileObservation data)? handleData) {}

  @override
  void onError(Function? handleError) {}

  @override
  void onDone(void Function()? handleDone) {}

  @override
  void pause([Future<void>? resumeSignal]) {}

  @override
  void resume() {}

  @override
  bool get isPaused => false;

  @override
  Future<E> asFuture<E>([E? futureValue]) => Completer<E>().future;
}

AccountProfile buildProfile({
  required String uid,
  AccountRole role = AccountRole.patient,
  AccountStatus status = AccountStatus.active,
  String displayName = 'Alex Patient',
  String email = 'alex@example.com',
}) {
  return AccountProfile(
    uid: uid,
    displayName: displayName,
    email: email,
    role: role,
    status: status,
    createdAt: DateTime.utc(2026, 9, 26, 1, 0),
    updatedAt: DateTime.utc(2026, 9, 26, 1, 0),
  );
}

const identityA = AuthenticatedIdentity(
  uid: 'uid-a',
  email: 'a@example.com',
  emailVerified: true,
);

const identityB = AuthenticatedIdentity(
  uid: 'uid-b',
  email: 'b@example.com',
  emailVerified: true,
);

void main() {
  late ControllableAuthService auth;
  late ControllableAccountProfileService profiles;
  late AuthSessionController authSession;
  late AccountSessionController accountSession;

  Future<void> pump() => pumpEventQueue();

  setUp(() {
    auth = ControllableAuthService();
    profiles = ControllableAccountProfileService();
    authSession = AuthSessionController(authService: auth);
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
  });

  tearDown(() async {
    accountSession.dispose();
    authSession.dispose();
    await profiles.dispose();
    await auth.dispose();
  });

  test('starts waiting for the initial auth event', () {
    expect(accountSession.state, isA<AccountSessionWaitingForAuth>());
    expect(profiles.watchCallCount, 0);
  });

  test('signed-out auth becomes SignedOut without profiling', () async {
    auth.emit(null);
    await pump();
    expect(accountSession.state, isA<AccountSessionSignedOut>());
    expect(profiles.watchCallCount, 0);
  });

  test('restored identity observes profile and can become Ready', () async {
    auth.emit(identityA);
    await pump();
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());
    expect(
      (accountSession.state as AccountSessionProfileUnverified).identity,
      identityA,
    );
    expect(profiles.watchCallCount, 1);

    final profile = buildProfile(uid: identityA.uid);
    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: profile,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();

    final ready = accountSession.state as AccountSessionReady;
    expect(ready.identity, identityA);
    expect(ready.profile, profile);
    expect(accountSession.currentProfile, profile);
  });

  test('authentication alone never produces Ready', () async {
    auth.emit(identityA);
    await pump();
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());
    expect(accountSession.currentProfile, isNull);
  });

  test('server-confirmed missing profile is MissingProfile', () async {
    auth.emit(identityA);
    await pump();
    profiles.emit(
      identityA.uid,
      const AccountProfileObservation.missing(
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionMissingProfile>());
  });

  test('cache miss stays unverified, not MissingProfile', () async {
    auth.emit(identityA);
    await pump();
    profiles.emit(
      identityA.uid,
      const AccountProfileObservation.missing(
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());
  });

  test('cached then server-confirmed present becomes Ready', () async {
    auth.emit(identityA);
    await pump();
    final profile = buildProfile(uid: identityA.uid);

    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: profile,
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());

    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: profile,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionReady>());
  });

  test('pending writes stay unverified until server-confirmed', () async {
    auth.emit(identityA);
    await pump();
    final profile = buildProfile(uid: identityA.uid);

    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: profile,
        isFromCache: false,
        hasPendingWrites: true,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());

    profiles.emit(
      identityA.uid,
      AccountProfileObservation.malformed(
        parseError: const AccountProfileException(
          AccountProfileFailureCode.malformedProfile,
          'temporary pending parse issue',
        ),
        isFromCache: false,
        hasPendingWrites: true,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());

    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: profile,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionReady>());
  });

  test('server-confirmed malformed profile is Blocked', () async {
    auth.emit(identityA);
    await pump();
    profiles.emit(
      identityA.uid,
      AccountProfileObservation.malformed(
        parseError: const AccountProfileException(
          AccountProfileFailureCode.malformedProfile,
          'bad role',
        ),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionBlocked>());
  });

  test(
    'wrong-owner profile is Blocked, not Ready or Patient default',
    () async {
      auth.emit(identityA);
      await pump();
      profiles.emit(
        identityA.uid,
        AccountProfileObservation.present(
          profile: buildProfile(uid: 'someone-else'),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await pump();
      expect(accountSession.state, isA<AccountSessionBlocked>());
      expect(accountSession.currentProfile, isNull);
    },
  );

  test('sign-out discards Ready and ignores delayed profile results', () async {
    auth.emit(identityA);
    await pump();
    final profile = buildProfile(uid: identityA.uid);
    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: profile,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionReady>());
    final firstWatch = 0;

    auth.emit(null);
    await pump();
    expect(accountSession.state, isA<AccountSessionSignedOut>());
    expect(accountSession.currentProfile, isNull);

    profiles.forceEmitOnWatch(
      firstWatch,
      AccountProfileObservation.present(
        profile: profile,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionSignedOut>());
  });

  test(
    'account switch discards previous Ready while results are delayed',
    () async {
      auth.emit(identityA);
      await pump();
      profiles.emit(
        identityA.uid,
        AccountProfileObservation.present(
          profile: buildProfile(uid: identityA.uid),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await pump();
      expect(accountSession.state, isA<AccountSessionReady>());
      final watchA = 0;

      auth.emit(identityB);
      await pump();
      expect(accountSession.state, isA<AccountSessionProfileUnverified>());
      expect(
        (accountSession.state as AccountSessionProfileUnverified).identity,
        identityB,
      );
      expect(accountSession.currentProfile, isNull);
      expect(profiles.watchCallCount, 2);

      profiles.forceEmitOnWatch(
        watchA,
        AccountProfileObservation.present(
          profile: buildProfile(uid: identityA.uid, displayName: 'Stale A'),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await pump();
      expect(accountSession.state, isA<AccountSessionProfileUnverified>());

      profiles.emit(
        identityB.uid,
        AccountProfileObservation.present(
          profile: buildProfile(
            uid: identityB.uid,
            displayName: 'Blake',
            email: 'b@example.com',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await pump();
      final ready = accountSession.state as AccountSessionReady;
      expect(ready.identity, identityB);
      expect(ready.profile.displayName, 'Blake');
    },
  );

  test('A → B → A rejects stale results from the original A session', () async {
    auth.emit(identityA);
    await pump();
    expect(profiles.watchCallCount, 1);
    final originalAWatch = 0;

    auth.emit(identityB);
    await pump();
    expect(profiles.watchCallCount, 2);

    auth.emit(identityA);
    await pump();
    expect(profiles.watchCallCount, 3);
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());

    // Stale observation from the original A generation must be ignored.
    profiles.forceEmitOnWatch(
      originalAWatch,
      AccountProfileObservation.present(
        profile: buildProfile(uid: identityA.uid, displayName: 'Stale A'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());

    // Current A generation may become Ready.
    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: buildProfile(uid: identityA.uid, displayName: 'Current A'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(
      (accountSession.state as AccountSessionReady).profile.displayName,
      'Current A',
    );

    // Stale error from original A must not overwrite Ready.
    profiles.forceEmitErrorOnWatch(
      originalAWatch,
      const AccountProfileException(
        AccountProfileFailureCode.networkFailure,
        'stale A error',
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionReady>());
  });

  test('profile deletion after Ready removes Ready', () async {
    auth.emit(identityA);
    await pump();
    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: buildProfile(uid: identityA.uid),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionReady>());

    profiles.emit(
      identityA.uid,
      const AccountProfileObservation.missing(
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionMissingProfile>());
    expect(accountSession.currentProfile, isNull);
  });

  test('stream error after Ready becomes Failure', () async {
    auth.emit(identityA);
    await pump();
    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: buildProfile(uid: identityA.uid),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();

    profiles.emitError(
      identityA.uid,
      const AccountProfileException(
        AccountProfileFailureCode.permissionDenied,
        'denied',
      ),
    );
    await pump();
    final failure = accountSession.state as AccountSessionFailure;
    expect(failure.identity, identityA);
    expect(accountSession.currentProfile, isNull);
  });

  test('auth stream failure clears profile state', () async {
    auth.emit(identityA);
    await pump();
    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: buildProfile(uid: identityA.uid),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionReady>());

    auth.emitError(StateError('auth stream failed'));
    await pump();
    expect(accountSession.state, isA<AccountSessionFailure>());
    expect(accountSession.currentProfile, isNull);
  });

  test('retry restarts profile observation for the current account', () async {
    auth.emit(identityA);
    await pump();
    expect(profiles.watchCallCount, 1);

    profiles.emitError(
      identityA.uid,
      const AccountProfileException(
        AccountProfileFailureCode.networkFailure,
        'transient',
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionFailure>());

    accountSession.retryProfileObservation();
    await pump();
    expect(profiles.watchCallCount, 2);
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());

    profiles.emit(
      identityA.uid,
      AccountProfileObservation.present(
        profile: buildProfile(uid: identityA.uid),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await pump();
    expect(accountSession.state, isA<AccountSessionReady>());
  });

  test(
    'repeated auth events for the same uid do not leak subscriptions',
    () async {
      auth.emit(identityA);
      await pump();
      expect(profiles.watchCallCount, 1);

      auth.emit(identityA);
      await pump();
      expect(profiles.watchCallCount, 1);

      auth.emit(identityA);
      await pump();
      expect(profiles.watchCallCount, 1);
      expect(profiles.activeSubscriptionCount, 1);
    },
  );

  test('dispose cancels owned listeners and ignores later events', () async {
    auth.emit(identityA);
    await pump();
    final watchIndex = 0;
    accountSession.dispose();

    profiles.forceEmitOnWatch(
      watchIndex,
      AccountProfileObservation.present(
        profile: buildProfile(uid: identityA.uid),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    auth.emit(identityB);
    await pump();

    expect(accountSession.state, isA<AccountSessionProfileUnverified>());
    expect(profiles.watchCallCount, 1);

    // Borrowed auth session remains usable after account-session dispose.
    expect(authSession.state, isA<AuthSessionAuthenticated>());
  });
}
