import 'dart:async';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_service.dart';

class FakeAuthService implements AuthService {
  FakeAuthService({
    AuthenticatedIdentity? initialIdentity,
    this.deferInitialEvent = false,
  }) : _identity = initialIdentity {
    // Defer the first event so the session controller starts in loading.
    // When [deferInitialEvent] is true, tests must call [emitInitial].
    if (!deferInitialEvent) {
      scheduleMicrotask(() => _emit(_identity));
    }
  }

  /// When true, no startup auth-state event is emitted until [emitInitial].
  final bool deferInitialEvent;

  final _controller = StreamController<AuthenticatedIdentity?>.broadcast();
  AuthenticatedIdentity? _identity;

  String? lastCreateEmail;
  String? lastCreatePassword;
  String? lastSignInEmail;
  String? lastSignInPassword;
  String? lastResetEmail;
  int signOutCount = 0;
  int createAccountCount = 0;
  int signInCount = 0;

  bool failNextSignIn = false;
  bool failNextCreate = false;
  Object? failNextCreateWith;
  Object? failNextResetWith;
  Object? streamError;
  Duration? createAccountDelay;

  @override
  Stream<AuthenticatedIdentity?> authStateChanges() => _controller.stream;

  @override
  AuthenticatedIdentity? get currentIdentity => _identity;

  @override
  Future<AuthenticatedIdentity> createAccount({
    required String email,
    required String password,
  }) async {
    createAccountCount += 1;
    lastCreateEmail = prepareAuthEmail(email);
    lastCreatePassword = password;
    final delay = createAccountDelay;
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    if (failNextCreateWith != null) {
      final error = failNextCreateWith!;
      failNextCreateWith = null;
      throw error;
    }
    if (failNextCreate) {
      failNextCreate = false;
      throw const AuthException(
        AuthFailureCode.emailAlreadyInUse,
        'An account already exists for that email.',
      );
    }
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
    signInCount += 1;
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
    if (failNextResetWith != null) {
      final error = failNextResetWith!;
      failNextResetWith = null;
      throw error;
    }
  }

  void emitStreamError(Object error) {
    streamError = error;
    _controller.addError(error);
  }

  /// Emits the deferred first auth-state event (for loading regressions).
  void emitInitial(AuthenticatedIdentity? identity) {
    _emit(identity);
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
