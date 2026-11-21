/// Central Firestore field names and allowed values for `users/{uid}`.
///
/// Account profiles describe account identity and authorization. They are
/// separate from patient emergency-contact mocks under `lib/core/profile/`.
abstract final class AccountProfileFields {
  static const displayName = 'displayName';
  static const email = 'email';
  static const role = 'role';
  static const status = 'status';
  static const createdAt = 'createdAt';
  static const updatedAt = 'updatedAt';

  /// Fields permitted on client self-create and document reads.
  static const Set<String> all = {
    displayName,
    email,
    role,
    status,
    createdAt,
    updatedAt,
  };
}

/// Application account roles stored on `users/{uid}`.
///
/// Missing or unsupported role strings must not be coerced to [patient].
enum AccountRole {
  patient,
  caretaker,
  hospital,
  admin;

  static const clientProvisionable = {
    AccountRole.patient,
    AccountRole.caretaker,
  };

  String get wireValue => name;

  static AccountRole? tryParse(Object? raw) {
    if (raw is! String) {
      return null;
    }
    for (final role in AccountRole.values) {
      if (role.wireValue == raw) {
        return role;
      }
    }
    return null;
  }
}

/// Account lifecycle status stored on `users/{uid}`.
enum AccountStatus {
  active,
  inactive,
  pending,
  rejected,
  deleting,
  deleted;

  String get wireValue => name;

  static AccountStatus? tryParse(Object? raw) {
    if (raw is! String) {
      return null;
    }
    for (final status in AccountStatus.values) {
      if (status.wireValue == raw) {
        return status;
      }
    }
    return null;
  }
}
