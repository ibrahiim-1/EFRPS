import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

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

  void _logStage(
    AuthOperation operation,
    String stage, {
    String? code,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!kDebugMode) {
      return;
    }
    // Diagnostics must not replace the original Auth failure. The bound Auth
    // app may be a named emulator app, not [Firebase.app] (often the live
    // Google Services default on Android).
    try {
      final projectId = _auth.app.options.projectId;
      final appName = _auth.app.name;
      final codePart = code == null ? '' : ' code=$code';
      final typePart = error == null ? '' : ' type=${error.runtimeType}';
      final reasonPart = error == null
          ? ''
          : ' reason=${sanitizeAuthDiagnosticReason(error)}';
      debugPrint(
        'AuthService stage=$stage operation=$operation '
        'projectId=$projectId app=$appName$codePart$typePart$reasonPart',
      );
      if (stackTrace != null &&
          (stage == 'firebase_error' ||
              stage == 'unexpected_error' ||
              stage == 'auth_error')) {
        debugPrint('AuthService stack=$stackTrace');
      }
    } catch (logError) {
      debugPrint(
        'AuthService stage=$stage operation=$operation '
        'log_failed type=${logError.runtimeType}',
      );
    }
  }

  @override
  Stream<AuthenticatedIdentity?> authStateChanges() {
    // authStateChanges emits only after Auth initialization/restoration.
    // Do not treat a pre-event currentUser == null as a confirmed sign-out.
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
    _logStage(operation, 'start');
    try {
      final result = await action();
      _logStage(operation, 'success');
      return result;
    } on FirebaseAuthException catch (error, stackTrace) {
      _logStage(
        operation,
        'firebase_error',
        code: error.code,
        error: error,
        stackTrace: stackTrace,
      );
      throw mapFirebaseAuthException(error, operation: operation);
    } on AuthException catch (error, stackTrace) {
      _logStage(
        operation,
        'auth_error',
        code: error.code.name,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    } catch (error, stackTrace) {
      _logStage(
        operation,
        'unexpected_error',
        error: error,
        stackTrace: stackTrace,
      );
      throw AuthException(
        AuthFailureCode.unexpected,
        describeUnexpectedAuthFailure(error),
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
