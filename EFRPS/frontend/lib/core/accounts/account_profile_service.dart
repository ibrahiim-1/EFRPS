import '../auth/auth_models.dart';
import 'account_profile_models.dart';
import 'account_profile_observation.dart';
import 'account_profile_schema.dart';

/// Account-profile operations for `users/{uid}`.
///
/// Ownership always comes from [AuthenticatedIdentity.uid] / email. Callers
/// must not pass demo identities or alternate document owners.
abstract class AccountProfileService {
  /// Reads `users/{identity.uid}`.
  ///
  /// Returns `null` when the document is missing. Throws
  /// [AccountProfileFailureCode.malformedProfile] when the document exists
  /// but cannot be parsed.
  Future<AccountProfile?> fetchOwnProfile({
    required AuthenticatedIdentity identity,
  });

  /// Observes `users/{identity.uid}` with cache/pending-write freshness.
  ///
  /// Implementations should emit metadata-only updates (for example cache →
  /// server confirmation) so coordinators can wait for
  /// [AccountProfileObservation.isServerConfirmed].
  Stream<AccountProfileObservation> watchOwnProfileObservations({
    required AuthenticatedIdentity identity,
  });

  /// Observes `users/{identity.uid}` as parsed profiles only.
  ///
  /// Emits `null` while missing. Malformed documents and transport failures
  /// are reported as stream errors where possible.
  ///
  /// Prefer [watchOwnProfileObservations] when cache/pending freshness matters.
  Stream<AccountProfile?> watchOwnProfile({
    required AuthenticatedIdentity identity,
  });

  /// Creates the signed-in user's initial Patient/Caretaker profile.
  ///
  /// Matching retries return the existing profile. Conflicting retries throw
  /// [AccountProfileFailureCode.conflictingProfile]. Admin/Hospital roles are
  /// rejected on the client.
  Future<AccountProfile> createInitialProfile({
    required AuthenticatedIdentity identity,
    required String displayName,
    required AccountRole role,
  });

  /// Updates only the signed-in user's display name.
  Future<AccountProfile> updateDisplayName({
    required AuthenticatedIdentity identity,
    required String displayName,
  });
}

/// Maps observation streams to nullable profiles for [AccountProfileService]
/// implementers that already expose [AccountProfileService.watchOwnProfileObservations].
Stream<AccountProfile?> mapOwnProfileObservations(
  Stream<AccountProfileObservation> observations,
) {
  return observations.map((observation) {
    if (!observation.exists) {
      return null;
    }
    if (observation.parseError != null) {
      final error = observation.parseError!;
      if (error is AccountProfileException) {
        throw error;
      }
      throw AccountProfileException(
        AccountProfileFailureCode.malformedProfile,
        'Account profile is malformed.',
        cause: error,
      );
    }
    return observation.profile;
  });
}
