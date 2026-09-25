import 'package:cloud_firestore/cloud_firestore.dart';

import 'account_profile_models.dart';
import 'account_profile_schema.dart';

/// Parses a Firestore `users/{uid}` document into [AccountProfile].
///
/// Rejects missing/unsupported roles and statuses instead of defaulting.
AccountProfile parseAccountProfileDocument({
  required String uid,
  required Map<String, dynamic> data,
}) {
  final unknownKeys = data.keys
      .where((key) => !AccountProfileFields.all.contains(key))
      .toList(growable: false);
  if (unknownKeys.isNotEmpty) {
    throw AccountProfileException(
      AccountProfileFailureCode.malformedProfile,
      'Account profile contains unsupported fields: ${unknownKeys.join(', ')}.',
    );
  }

  final displayName = data[AccountProfileFields.displayName];
  final email = data[AccountProfileFields.email];
  final role = AccountRole.tryParse(data[AccountProfileFields.role]);
  final status = AccountStatus.tryParse(data[AccountProfileFields.status]);

  if (displayName is! String || displayName.trim().isEmpty) {
    throw const AccountProfileException(
      AccountProfileFailureCode.malformedProfile,
      'Account profile displayName is missing or invalid.',
    );
  }
  if (email is! String || email.trim().isEmpty) {
    throw const AccountProfileException(
      AccountProfileFailureCode.malformedProfile,
      'Account profile email is missing or invalid.',
    );
  }
  if (role == null) {
    throw const AccountProfileException(
      AccountProfileFailureCode.malformedProfile,
      'Account profile role is missing or unsupported.',
    );
  }
  if (status == null) {
    throw const AccountProfileException(
      AccountProfileFailureCode.malformedProfile,
      'Account profile status is missing or unsupported.',
    );
  }

  return AccountProfile(
    uid: uid,
    displayName: displayName,
    email: email,
    role: role,
    status: status,
    createdAt: _readTimestamp(data[AccountProfileFields.createdAt]),
    updatedAt: _readTimestamp(data[AccountProfileFields.updatedAt]),
  );
}

DateTime? _readTimestamp(Object? raw) {
  if (raw == null) {
    return null;
  }
  if (raw is Timestamp) {
    return raw.toDate();
  }
  if (raw is DateTime) {
    return raw;
  }
  throw const AccountProfileException(
    AccountProfileFailureCode.malformedProfile,
    'Account profile timestamp fields are invalid.',
  );
}

bool matchesInitialProfileCreate({
  required AccountProfile existing,
  required String displayName,
  required String email,
  required AccountRole role,
}) {
  return existing.displayName == displayName &&
      existing.email == email &&
      existing.role == role &&
      existing.status == AccountStatus.active;
}

AccountProfileException mapFirestoreAccountError(Object error) {
  if (error is AccountProfileException) {
    return error;
  }
  if (error is FirebaseException) {
    switch (error.code) {
      case 'permission-denied':
        return AccountProfileException(
          AccountProfileFailureCode.permissionDenied,
          'Account profile access was denied.',
          cause: error,
        );
      case 'unavailable':
      case 'deadline-exceeded':
      case 'network-request-failed':
        return AccountProfileException(
          AccountProfileFailureCode.networkFailure,
          'Account profile network request failed.',
          cause: error,
        );
      default:
        return AccountProfileException(
          AccountProfileFailureCode.unexpected,
          'Account profile request failed unexpectedly.',
          cause: error,
        );
    }
  }
  return AccountProfileException(
    AccountProfileFailureCode.unexpected,
    'Account profile request failed unexpectedly.',
    cause: error,
  );
}
