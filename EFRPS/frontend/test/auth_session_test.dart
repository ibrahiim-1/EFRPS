import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/auth/auth_exception_mapping.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_service.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';

class FakeAuthService implements AuthService {
  FakeAuthService({AuthenticatedIdentity? initialIdentity})
    : _identity = initialIdentity {
    // Defer the first event so the session controller starts in loading.
    scheduleMicrotask(() => _emit(_identity));
  }

  final _controller = StreamController<AuthenticatedIdentity?>.broadcast();
  AuthenticatedIdentity? _identity;

  String? lastCreateEmail;
  String? lastCreatePassword;
  String? lastSignInEmail;
  String? lastSignInPassword;
  String? lastResetEmail;
  int signOutCount = 0;

  bool failNextSignIn = false;
  Object? streamError;

  @override
  Stream<AuthenticatedIdentity?> authStateChanges() => _controller.stream;

  @override
  AuthenticatedIdentity? get currentIdentity => _identity;

  @override
  Future<AuthenticatedIdentity> createAccount({
    required String email,
    required String password,
  }) async {
    lastCreateEmail = prepareAuthEmail(email);
    lastCreatePassword = password;
    final identity = AuthenticatedIdentity(
      uid: 'uid-created',
      email: lastCreateEmail,
      emailVerified: false,
      providerIds: const ['password'],
    );
    _emit(identity);
    return identity;
  }

  @override
  Future<AuthenticatedIdentity> signIn({
    required String email,
    required String password,
  }) async {
    lastSignInEmail = prepareAuthEmail(email);
    lastSignInPassword = password;
    if (failNextSignIn) {
      failNextSignIn = false;
      throw const AuthException(
        AuthFailureCode.invalidCredentials,
        'Invalid email or password.',
      );
    }
    final identity = AuthenticatedIdentity(
      uid: 'uid-signed-in',
      email: lastSignInEmail,
      emailVerified: true,
      providerIds: const ['password'],
    );
    _emit(identity);
    return identity;
  }

  @override
  Future<void> signOut() async {
    signOutCount += 1;
    _emit(null);
  }

  @override
  Future<void> requestPasswordReset({required String email}) async {
    lastResetEmail = prepareAuthEmail(email);
  }

  void emitStreamError(Object error) {
    streamError = error;
    _controller.addError(error);
  }

  void restoreIdentity(AuthenticatedIdentity identity) {
    _emit(identity);
  }

  void _emit(AuthenticatedIdentity? identity) {
    _identity = identity;
    if (!_controller.isClosed) {
      _controller.add(identity);
    }
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}

void main() {
  group('prepareAuthEmail', () {
    test('trims surrounding whitespace only', () {
      expect(prepareAuthEmail('  user@example.com  '), 'user@example.com');
      expect(prepareAuthEmail('user@example.com'), 'user@example.com');
    });
  });

  group('authenticatedIdentityFromFields', () {
    test('retains SDK identity fields without inventing a role', () {
      final identity = authenticatedIdentityFromFields(
        uid: 'uid-1',
        email: 'patient@example.com',
        emailVerified: true,
        displayName: 'Example Name',
        isAnonymous: false,
        phoneNumber: '+10000000000',
        providerIds: const ['password', 'google.com'],
      );

      expect(identity.uid, 'uid-1');
      expect(identity.email, 'patient@example.com');
      expect(identity.emailVerified, isTrue);
      expect(identity.displayName, 'Example Name');
      expect(identity.providerIds, ['password', 'google.com']);
      expect(identity.toString(), isNot(contains('password-secret')));
      expect(identity.toString(), isNot(contains('token')));
    });
  });

  group('mapFirebaseAuthException', () {
    AuthException map(String code, AuthOperation operation) {
      return mapFirebaseAuthException(
        FirebaseAuthException(code: code, message: 'sdk'),
        operation: operation,
      );
    }

    test('maps expected Firebase codes', () {
      expect(
        map('invalid-email', AuthOperation.signIn).code,
        AuthFailureCode.invalidEmail,
      );
      expect(
        map('weak-password', AuthOperation.createAccount).code,
        AuthFailureCode.weakPassword,
      );
      expect(
        map('email-already-in-use', AuthOperation.createAccount).code,
        AuthFailureCode.emailAlreadyInUse,
      );
      expect(
        map('user-disabled', AuthOperation.signIn).code,
        AuthFailureCode.disabledAccount,
      );
      expect(
        map('network-request-failed', AuthOperation.signIn).code,
        AuthFailureCode.networkFailure,
      );
      expect(
        map('too-many-requests', AuthOperation.signIn).code,
        AuthFailureCode.throttled,
      );
      expect(
        map('operation-not-allowed', AuthOperation.signIn).code,
        AuthFailureCode.providerDisabled,
      );
      expect(
        map('something-new', AuthOperation.signIn).code,
        AuthFailureCode.unexpected,
      );
    });

    test('sign-in credential failures use a generic message', () {
      for (final code in [
        'user-not-found',
        'wrong-password',
        'invalid-credential',
        'INVALID_LOGIN_CREDENTIALS',
      ]) {
        final error = map(code, AuthOperation.signIn);
        expect(error.code, AuthFailureCode.invalidCredentials);
        expect(error.message, 'Invalid email or password.');
      }
    });
  });

  group('AuthSessionController', () {
    test(
      'starts loading then becomes signed out on first null event',
      () async {
        final auth = FakeAuthService();
        addTearDown(auth.dispose);
        final session = AuthSessionController(authService: auth);
        addTearDown(session.dispose);

        expect(session.state, isA<AuthSessionLoading>());

        await pumpEventQueue();

        expect(session.state, isA<AuthSessionSignedOut>());
        expect(session.currentIdentity, isNull);
      },
    );

    test('restores an authenticated identity from the first event', () async {
      const restored = AuthenticatedIdentity(
        uid: 'uid-restored',
        email: 'restored@example.com',
        emailVerified: true,
        providerIds: ['password'],
      );
      final auth = FakeAuthService(initialIdentity: restored);
      addTearDown(auth.dispose);
      final session = AuthSessionController(authService: auth);
      addTearDown(session.dispose);

      expect(session.state, isA<AuthSessionLoading>());
      await pumpEventQueue();

      expect(session.state, isA<AuthSessionAuthenticated>());
      expect(session.currentIdentity?.uid, 'uid-restored');
      expect(session.currentIdentity?.email, 'restored@example.com');
    });

    test('sign-in then sign-out transitions session state', () async {
      final auth = FakeAuthService();
      addTearDown(auth.dispose);
      final session = AuthSessionController(authService: auth);
      addTearDown(session.dispose);
      await pumpEventQueue();

      await session.signIn(
        email: '  member@example.com ',
        password: ' exact-password ',
      );
      await pumpEventQueue();

      expect(session.state, isA<AuthSessionAuthenticated>());
      expect(auth.lastSignInEmail, 'member@example.com');
      expect(auth.lastSignInPassword, ' exact-password ');

      await session.signOut();
      await pumpEventQueue();

      expect(auth.signOutCount, 1);
      expect(session.state, isA<AuthSessionSignedOut>());
      expect(session.currentIdentity, isNull);
    });

    test(
      'createAccount and password reset trim email and keep password',
      () async {
        final auth = FakeAuthService();
        addTearDown(auth.dispose);
        final session = AuthSessionController(authService: auth);
        addTearDown(session.dispose);
        await pumpEventQueue();

        await session.createAccount(
          email: '\tnew@example.com\n',
          password: '  keep-spaces  ',
        );
        await session.requestPasswordReset(email: '  reset@example.com  ');

        expect(auth.lastCreateEmail, 'new@example.com');
        expect(auth.lastCreatePassword, '  keep-spaces  ');
        expect(auth.lastResetEmail, 'reset@example.com');
      },
    );

    test('auth-state stream failure becomes AuthSessionFailure', () async {
      final auth = FakeAuthService();
      addTearDown(auth.dispose);
      final session = AuthSessionController(authService: auth);
      addTearDown(session.dispose);
      await pumpEventQueue();

      auth.emitStreamError(StateError('auth stream broke'));
      await pumpEventQueue();

      expect(session.state, isA<AuthSessionFailure>());
      final failure = session.state as AuthSessionFailure;
      expect(failure.error, isA<StateError>());
    });

    test('dispose cancels updates from later auth events', () async {
      final auth = FakeAuthService();
      addTearDown(auth.dispose);
      final session = AuthSessionController(authService: auth);
      await pumpEventQueue();
      expect(session.state, isA<AuthSessionSignedOut>());

      var notifications = 0;
      session.addListener(() => notifications += 1);
      session.dispose();

      auth.restoreIdentity(
        const AuthenticatedIdentity(uid: 'uid-after-dispose'),
      );
      await pumpEventQueue();

      expect(notifications, 0);
      expect(session.state, isA<AuthSessionSignedOut>());
    });
  });
}
