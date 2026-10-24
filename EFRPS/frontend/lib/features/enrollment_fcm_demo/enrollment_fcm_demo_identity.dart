import 'dart:async';

import '../../core/accounts/account_profile_models.dart';
import '../../core/accounts/account_profile_observation.dart';
import '../../core/accounts/account_profile_schema.dart';
import '../../core/accounts/account_profile_service.dart';
import '../../core/auth/auth_models.dart';
import '../../core/auth/auth_service.dart';
import '../../core/push/push_registration_credentials.dart';

/// Labeled caretaker for this local demo. Not a production Auth user.
const String kEnrollmentFcmDemoOwnerUid = 'careDemoA';

const String kEnrollmentFcmDemoEmail = 'care-demo-a@example.com';

/// Injected session banner. Registration still goes only to the emulator.
const String kEnrollmentFcmDemoBanner =
    'Local enrollment test — test identity, real FCM';

const String kEnrollmentFcmDemoEmulatorExplanation =
    'Registration is stored only in the Firestore emulator on this computer. '
    'This screen does not sign in to production Auth.';

/// In-memory test session. [signIn] and [createAccount] are refused.
class EnrollmentFcmDemoAuth implements AuthService {
  EnrollmentFcmDemoAuth() {
    scheduleMicrotask(() => _emit(_identity));
  }

  final _controller = StreamController<AuthenticatedIdentity?>.broadcast();
  AuthenticatedIdentity? _identity = const AuthenticatedIdentity(
    uid: kEnrollmentFcmDemoOwnerUid,
    email: kEnrollmentFcmDemoEmail,
    emailVerified: false,
    displayName: 'Local enrollment test caretaker',
  );

  @override
  Stream<AuthenticatedIdentity?> authStateChanges() => _controller.stream;

  @override
  AuthenticatedIdentity? get currentIdentity => _identity;

  @override
  Future<AuthenticatedIdentity> createAccount({
    required String email,
    required String password,
  }) {
    throw UnsupportedError('This demo does not create a production account.');
  }

  @override
  Future<AuthenticatedIdentity> signIn({
    required String email,
    required String password,
  }) {
    throw UnsupportedError('This demo does not sign in to production Auth.');
  }

  @override
  Future<void> signOut() async {
    _identity = null;
    _emit(null);
  }

  @override
  Future<void> requestPasswordReset({required String email}) {
    throw UnsupportedError('This demo does not reset a production password.');
  }

  void _emit(AuthenticatedIdentity? identity) {
    if (!_controller.isClosed) {
      _controller.add(identity);
    }
  }

  Future<void> dispose() async {
    await _controller.close();
  }

  @override
  String toString() =>
      'EnrollmentFcmDemoAuth(uid: $kEnrollmentFcmDemoOwnerUid, identity: injected)';
}

/// Server-confirmed shape for the injected caretaker. Not a Firestore read.
class EnrollmentFcmDemoProfileService implements AccountProfileService {
  AccountProfile profileFor(String uid) {
    return AccountProfile(
      uid: uid,
      email: kEnrollmentFcmDemoEmail,
      displayName: 'Local enrollment test caretaker',
      role: AccountRole.caretaker,
      status: AccountStatus.active,
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Future<AccountProfile?> fetchOwnProfile({
    required AuthenticatedIdentity identity,
  }) async {
    if (identity.uid != kEnrollmentFcmDemoOwnerUid) {
      return null;
    }
    return profileFor(identity.uid);
  }

  @override
  Stream<AccountProfileObservation> watchOwnProfileObservations({
    required AuthenticatedIdentity identity,
  }) async* {
    if (identity.uid != kEnrollmentFcmDemoOwnerUid) {
      yield const AccountProfileObservation.missing(
        isFromCache: false,
        hasPendingWrites: false,
      );
      return;
    }
    yield AccountProfileObservation.present(
      profile: profileFor(identity.uid),
      isFromCache: false,
      hasPendingWrites: false,
    );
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
    throw UnsupportedError('This demo does not create a production profile.');
  }

  @override
  Future<AccountProfile> updateDisplayName({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) {
    throw UnsupportedError('This demo does not update a production profile.');
  }
}

class EnrollmentFcmDemoPushSession implements PushAuthSession {
  EnrollmentFcmDemoPushSession(this._auth);

  final EnrollmentFcmDemoAuth _auth;

  @override
  PushAuthUser? get currentUser {
    final identity = _auth.currentIdentity;
    if (identity == null || identity.uid != kEnrollmentFcmDemoOwnerUid) {
      return null;
    }
    return _EnrollmentFcmDemoPushUser(identity.uid);
  }
}

class _EnrollmentFcmDemoPushUser implements PushAuthUser {
  _EnrollmentFcmDemoPushUser(this.uid);

  @override
  final String uid;

  @override
  Future<String?> idToken() async => 'mock:$uid';

  @override
  String toString() => 'EnrollmentFcmDemoPushUser(uid: $uid, bearer: injected)';
}
