import 'package:flutter/foundation.dart';

import 'account_profile_schema.dart';

/// Immutable account profile for `users/{uid}`.
///
/// Document ID equals the Firebase Auth UID. Does not include emergency
/// contacts or Auth credentials/tokens.
@immutable
class AccountProfile {
  const AccountProfile({
    required this.uid,
    required this.displayName,
    required this.email,
    required this.role,
    required this.status,
    this.createdAt,
    this.updatedAt,
  });

  final String uid;
  final String displayName;
  final String email;
  final AccountRole role;
  final AccountStatus status;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isClientProvisionableRole =>
      AccountRole.clientProvisionable.contains(role);

  @override
  bool operator ==(Object other) {
    return other is AccountProfile &&
        other.uid == uid &&
        other.displayName == displayName &&
        other.email == email &&
        other.role == role &&
        other.status == status &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode =>
      Object.hash(uid, displayName, email, role, status, createdAt, updatedAt);
}

/// Typed account-profile failures.
enum AccountProfileFailureCode {
  /// No `users/{uid}` document exists.
  missingProfile,

  /// Document exists but cannot be parsed safely.
  malformedProfile,

  /// Create/update rejected by security rules or permission checks.
  permissionDenied,

  /// Transport / Firestore unavailable.
  networkFailure,

  /// Create retry payload conflicts with an existing profile.
  conflictingProfile,

  /// Client-side validation failed before Firestore was called.
  validationFailed,

  /// Unexpected SDK or mapping failure.
  unexpected,
}

@immutable
class AccountProfileException implements Exception {
  const AccountProfileException(this.code, this.message, {this.cause});

  final AccountProfileFailureCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'AccountProfileException($code): $message';
}

/// Trims surrounding whitespace from a display name.
String prepareDisplayName(String displayName) => displayName.trim();
