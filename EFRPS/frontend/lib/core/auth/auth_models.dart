import 'package:flutter/foundation.dart';

/// Firebase Authentication identity for the signed-in account.
///
/// Holds UID and SDK identity fields only. Does **not** represent an
/// application role, hospital approval, or demo preview identity.
@immutable
class AuthenticatedIdentity {
  const AuthenticatedIdentity({
    required this.uid,
    this.email,
    this.emailVerified = false,
    this.displayName,
    this.isAnonymous = false,
    this.phoneNumber,
    this.providerIds = const <String>[],
  });

  /// Firebase Auth user ID.
  final String uid;

  /// Account email from the Auth SDK, if present.
  final String? email;

  /// Whether the Auth SDK reports the email as verified.
  final bool emailVerified;

  /// Display name from the Auth SDK, if present.
  ///
  /// Not used for role authorization.
  final String? displayName;

  /// Whether the Auth SDK reports an anonymous session.
  final bool isAnonymous;

  /// Phone number from the Auth SDK, if present.
  final String? phoneNumber;

  /// Sign-in provider IDs reported by the Auth SDK (for example `password`).
  final List<String> providerIds;

  @override
  bool operator ==(Object other) {
    return other is AuthenticatedIdentity &&
        other.uid == uid &&
        other.email == email &&
        other.emailVerified == emailVerified &&
        other.displayName == displayName &&
        other.isAnonymous == isAnonymous &&
        other.phoneNumber == phoneNumber &&
        listEquals(other.providerIds, providerIds);
  }

  @override
  int get hashCode => Object.hash(
    uid,
    email,
    emailVerified,
    displayName,
    isAnonymous,
    phoneNumber,
    Object.hashAll(providerIds),
  );

  @override
  String toString() =>
      'AuthenticatedIdentity(uid: $uid, email: $email, '
      'emailVerified: $emailVerified, isAnonymous: $isAnonymous)';
}

/// Typed authentication failure codes.
enum AuthFailureCode {
  invalidCredentials,
  invalidEmail,
  weakPassword,
  emailAlreadyInUse,
  disabledAccount,
  networkFailure,
  throttled,
  providerDisabled,
  configuration,
  unexpected,
}

/// Application-facing authentication failure.
///
/// Messages must not include passwords or tokens.
@immutable
class AuthException implements Exception {
  const AuthException(this.code, this.message, {this.cause});

  final AuthFailureCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'AuthException($code): $message';
}

/// Explicit session states for authentication startup and changes.
///
/// Authentication alone does not authorize any role dashboard.
@immutable
sealed class AuthSessionState {
  const AuthSessionState();
}

/// Waiting for the Auth SDK's initial auth-state event.
final class AuthSessionLoading extends AuthSessionState {
  const AuthSessionLoading();
}

/// No authenticated user after the initial auth-state event (or after sign-out).
final class AuthSessionSignedOut extends AuthSessionState {
  const AuthSessionSignedOut();
}

/// Signed-in Auth identity. Profile/role authorization is a separate layer.
final class AuthSessionAuthenticated extends AuthSessionState {
  const AuthSessionAuthenticated(this.identity);

  final AuthenticatedIdentity identity;
}

/// Auth-state stream failed after subscription.
final class AuthSessionFailure extends AuthSessionState {
  const AuthSessionFailure(this.error);

  final Object error;
}

/// Which Auth call produced a mapped failure (affects messaging).
enum AuthOperation { createAccount, signIn, signOut, passwordReset, authState }
