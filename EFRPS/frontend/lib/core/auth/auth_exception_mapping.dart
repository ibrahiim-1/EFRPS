import 'package:firebase_auth/firebase_auth.dart';

import 'auth_models.dart';

/// Maps a [FirebaseAuthException] to an application [AuthException].
///
/// Sign-in credential failures use a single generic message so the UI cannot
/// distinguish unknown accounts from wrong passwords.
AuthException mapFirebaseAuthException(
  FirebaseAuthException error, {
  required AuthOperation operation,
}) {
  switch (error.code) {
    case 'invalid-email':
      return AuthException(
        AuthFailureCode.invalidEmail,
        'Enter a valid email address.',
        cause: error,
      );
    case 'weak-password':
      return AuthException(
        AuthFailureCode.weakPassword,
        'Choose a stronger password.',
        cause: error,
      );
    case 'email-already-in-use':
      return AuthException(
        AuthFailureCode.emailAlreadyInUse,
        'An account already exists for that email address.',
        cause: error,
      );
    case 'user-disabled':
      return AuthException(
        AuthFailureCode.disabledAccount,
        'This account has been disabled.',
        cause: error,
      );
    case 'network-request-failed':
      return AuthException(
        AuthFailureCode.networkFailure,
        'Network request failed. Check your connection and try again.',
        cause: error,
      );
    case 'too-many-requests':
      return AuthException(
        AuthFailureCode.throttled,
        'Too many attempts. Wait a moment and try again.',
        cause: error,
      );
    case 'operation-not-allowed':
      return AuthException(
        AuthFailureCode.providerDisabled,
        'Email and password sign-in is not enabled for this project.',
        cause: error,
      );
    case 'user-not-found':
    case 'wrong-password':
    case 'invalid-credential':
    case 'INVALID_LOGIN_CREDENTIALS':
      if (operation == AuthOperation.signIn) {
        return AuthException(
          AuthFailureCode.invalidCredentials,
          'Invalid email or password.',
          cause: error,
        );
      }
      return AuthException(
        AuthFailureCode.invalidCredentials,
        'Authentication failed.',
        cause: error,
      );
    default:
      return AuthException(
        AuthFailureCode.unexpected,
        'Authentication failed unexpectedly.',
        cause: error,
      );
  }
}

/// Builds an [AuthenticatedIdentity] from Auth SDK user fields.
///
/// Kept separate from [User] construction so identity mapping can be tested
/// without a live Firebase user object.
AuthenticatedIdentity authenticatedIdentityFromFields({
  required String uid,
  String? email,
  bool emailVerified = false,
  String? displayName,
  bool isAnonymous = false,
  String? phoneNumber,
  List<String> providerIds = const <String>[],
}) {
  return AuthenticatedIdentity(
    uid: uid,
    email: email,
    emailVerified: emailVerified,
    displayName: displayName,
    isAnonymous: isAnonymous,
    phoneNumber: phoneNumber,
    providerIds: List<String>.unmodifiable(providerIds),
  );
}

AuthenticatedIdentity authenticatedIdentityFromUser(User user) {
  return authenticatedIdentityFromFields(
    uid: user.uid,
    email: user.email,
    emailVerified: user.emailVerified,
    displayName: user.displayName,
    isAnonymous: user.isAnonymous,
    phoneNumber: user.phoneNumber,
    providerIds: [for (final info in user.providerData) info.providerId],
  );
}
