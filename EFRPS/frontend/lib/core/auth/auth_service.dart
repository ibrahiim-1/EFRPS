import 'auth_models.dart';

/// Authentication operations for email/password accounts.
///
/// Implementations must not infer application roles. Persistence is owned by
/// the Auth SDK (or the test double), not by custom token storage.
abstract class AuthService {
  /// Emits restored or updated identity. The first event resolves startup.
  ///
  /// `null` means signed out. Does not include passwords or tokens.
  Stream<AuthenticatedIdentity?> authStateChanges();

  /// Current identity from the Auth SDK (or test double), if any.
  AuthenticatedIdentity? get currentIdentity;

  /// Creates an email/password account and signs the user in.
  ///
  /// [email] surrounding whitespace is trimmed. [password] is preserved
  /// exactly and must never be logged or stored on identity models.
  Future<AuthenticatedIdentity> createAccount({
    required String email,
    required String password,
  });

  /// Signs in with email and password.
  ///
  /// [email] surrounding whitespace is trimmed. [password] is preserved
  /// exactly. Failed sign-in uses a generic invalid-credentials message.
  Future<AuthenticatedIdentity> signIn({
    required String email,
    required String password,
  });

  /// Signs out the current user.
  Future<void> signOut();

  /// Requests a password-reset email for [email] (trimmed).
  ///
  /// Does not change the current session by itself.
  Future<void> requestPasswordReset({required String email});
}

/// Trims surrounding whitespace from an auth email. Passwords are never
/// passed through this helper.
String prepareAuthEmail(String email) => email.trim();
