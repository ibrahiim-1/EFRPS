import 'dart:async';

import 'package:flutter/foundation.dart';

import 'auth_models.dart';
import 'auth_service.dart';

/// Observes [AuthService.authStateChanges] and exposes an explicit session
/// state for later UI wiring.
///
/// Starts in [AuthSessionLoading] until the first auth-state event from the
/// Auth SDK stream (after initialization/restoration). A transient
/// `currentUser == null` before that event is not treated as signed out.
/// Does not grant role dashboard access. Uses SDK (or double) persistence only.
class AuthSessionController extends ChangeNotifier {
  AuthSessionController({required AuthService authService})
    : _authService = authService {
    // Subscribe only to authStateChanges — never snapshot currentIdentity
    // synchronously here, which can still be uninitialized on web.
    _subscription = _authService.authStateChanges().listen(
      _onAuthEvent,
      onError: _onAuthError,
      cancelOnError: false,
    );
  }

  final AuthService _authService;
  StreamSubscription<AuthenticatedIdentity?>? _subscription;
  AuthSessionState _state = const AuthSessionLoading();
  bool _disposed = false;

  AuthSessionState get state => _state;

  AuthenticatedIdentity? get currentIdentity {
    final state = _state;
    if (state is AuthSessionAuthenticated) {
      return state.identity;
    }
    return null;
  }

  bool get isLoading => _state is AuthSessionLoading;

  /// Creates an account through the underlying [AuthService].
  Future<AuthenticatedIdentity> createAccount({
    required String email,
    required String password,
  }) {
    return _authService.createAccount(email: email, password: password);
  }

  /// Signs in through the underlying [AuthService].
  Future<AuthenticatedIdentity> signIn({
    required String email,
    required String password,
  }) {
    return _authService.signIn(email: email, password: password);
  }

  /// Signs out through the underlying [AuthService].
  Future<void> signOut() => _authService.signOut();

  /// Requests a password reset through the underlying [AuthService].
  Future<void> requestPasswordReset({required String email}) {
    return _authService.requestPasswordReset(email: email);
  }

  void _onAuthEvent(AuthenticatedIdentity? identity) {
    if (_disposed) {
      return;
    }
    _state = identity == null
        ? const AuthSessionSignedOut()
        : AuthSessionAuthenticated(identity);
    notifyListeners();
  }

  void _onAuthError(Object error, StackTrace stackTrace) {
    if (_disposed) {
      return;
    }
    _state = AuthSessionFailure(error);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final subscription = _subscription;
    _subscription = null;
    unawaited(subscription?.cancel());
    super.dispose();
  }
}
