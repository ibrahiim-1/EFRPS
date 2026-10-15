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
  final normalized = _normalizeAuthErrorCode(error.code);
  switch (normalized) {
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
    case 'invalid-api-key':
    case 'app-not-authorized':
    case 'api-key-not-valid':
    case 'configuration-not-found':
    case 'project-not-found':
      return AuthException(
        AuthFailureCode.configuration,
        'Sign-in could not reach the configured Auth backend. '
        'If you are using the local emulator preview, reload the app after '
        'Auth emulator connect and try again.',
        cause: error,
      );
    case 'user-not-found':
    case 'wrong-password':
    case 'invalid-credential':
    case 'invalid-login-credentials':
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
        'Authentication failed unexpectedly'
        '${normalized.isEmpty ? '' : ' ($normalized)'}.',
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

/// Sanitizes an error for debug logs — never includes passwords or tokens.
String sanitizeAuthDiagnosticReason(Object error) {
  if (error is FirebaseAuthException) {
    final message = error.message?.trim();
    final safeMessage = message == null || message.isEmpty
        ? ''
        : ' message=${_redactSecrets(message)}';
    return 'FirebaseAuthException(${error.code})$safeMessage';
  }
  if (error is AuthException) {
    return 'AuthException(${error.code.name}): ${_redactSecrets(error.message)}';
  }
  return _redactSecrets(error.toString());
}

/// User-facing message for non-[FirebaseAuthException] failures.
String describeUnexpectedAuthFailure(Object error) {
  final text = error.toString().toLowerCase();
  if (text.contains('api-key') ||
      text.contains('app-not-authorized') ||
      text.contains('configuration')) {
    return 'Sign-in could not reach the configured Auth backend. '
        'If you are using the local emulator preview, reload the app after '
        'Auth emulator connect and try again.';
  }
  return 'Authentication failed unexpectedly. Please try again.';
}

String _normalizeAuthErrorCode(String code) {
  var normalized = code.trim().toLowerCase().replaceAll('_', '-');
  if (normalized.startsWith('auth/')) {
    normalized = normalized.substring('auth/'.length);
  }
  // Some SDK builds emit dotted / punctuated api-key codes.
  if (normalized.startsWith('api-key-not-valid')) {
    return 'api-key-not-valid';
  }
  return normalized;
}

String _redactSecrets(String input) {
  var redacted = input;
  redacted = redacted.replaceAll(
    RegExp(r'(password|passwd|pwd)\s*[:=]\s*\S+', caseSensitive: false),
    r'$1=[redacted]',
  );
  redacted = redacted.replaceAll(
    RegExp(
      r'(token|idToken|refreshToken|accessToken|session)\s*[:=]\s*\S+',
      caseSensitive: false,
    ),
    r'$1=[redacted]',
  );
  redacted = redacted.replaceAll(
    RegExp(r'Bearer\s+\S+', caseSensitive: false),
    'Bearer [redacted]',
  );
  return redacted;
}
