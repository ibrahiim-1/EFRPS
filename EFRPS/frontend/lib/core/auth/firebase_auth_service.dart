import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

import 'auth_exception_mapping.dart';
import 'auth_models.dart';
import 'auth_service.dart';

/// [AuthService] backed by Firebase Authentication.
///
/// Uses the Auth SDK's persistence. Does not create cloud users or send reset
/// emails unless the corresponding methods are invoked by a caller. Does not
/// assign application roles.
class FirebaseAuthService implements AuthService {
  FirebaseAuthService({FirebaseAuth? firebaseAuth})
    : _auth = firebaseAuth ?? FirebaseAuth.instance;

  final FirebaseAuth _auth;

  @override
  Stream<AuthenticatedIdentity?> authStateChanges() {
    return _auth.authStateChanges().map((user) {
      if (user == null) {
        return null;
      }
      return authenticatedIdentityFromUser(user);
    });
  }

  @override
  AuthenticatedIdentity? get currentIdentity {
    final user = _auth.currentUser;
    if (user == null) {
      return null;
    }
    return authenticatedIdentityFromUser(user);
  }

  @override
  Future<AuthenticatedIdentity> createAccount({
    required String email,
    required String password,
  }) {
    return _run(AuthOperation.createAccount, () async {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: prepareAuthEmail(email),
        password: password,
      );
      return _requireIdentity(credential.user);
    });
  }

  @override
  Future<AuthenticatedIdentity> signIn({
    required String email,
    required String password,
  }) {
    return _run(AuthOperation.signIn, () async {
      final credential = await _auth.signInWithEmailAndPassword(
        email: prepareAuthEmail(email),
        password: password,
      );
      return _requireIdentity(credential.user);
    });
  }

  @override
  Future<void> signOut() {
    return _run(AuthOperation.signOut, () => _auth.signOut());
  }

  @override
  Future<void> requestPasswordReset({required String email}) {
    return _run(
      AuthOperation.passwordReset,
      () => _auth.sendPasswordResetEmail(email: prepareAuthEmail(email)),
    );
  }

  Future<T> _run<T>(
    AuthOperation operation,
    Future<T> Function() action,
  ) async {
    try {
      return await action();
    } on FirebaseAuthException catch (error) {
      throw mapFirebaseAuthException(error, operation: operation);
    } on AuthException {
      rethrow;
    } catch (error) {
      throw AuthException(
        AuthFailureCode.unexpected,
        'Authentication failed unexpectedly.',
        cause: error,
      );
    }
  }

  AuthenticatedIdentity _requireIdentity(User? user) {
    if (user == null) {
      throw const AuthException(
        AuthFailureCode.unexpected,
        'Authentication completed without a user identity.',
      );
    }
    return authenticatedIdentityFromUser(user);
  }
}
