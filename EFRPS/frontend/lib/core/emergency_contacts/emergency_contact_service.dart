import '../auth/auth_models.dart';
import '../profile/patient_profile_models.dart';
import 'emergency_contact_observation.dart';

/// Authenticated emergency-contact operations for
/// `users/{uid}/emergencyContacts/{contactId}`.
///
/// Ownership always comes from [AuthenticatedIdentity.uid]. Callers must not
/// pass demo identities or alternate patient owners. Creating a contact does
/// not create an Auth account, caretaker link, monitoring permission, or
/// notification.
abstract class EmergencyContactService {
  /// Observes the signed-in patient's contacts with cache/pending freshness.
  ///
  /// Stream errors are preserved (not converted to empty lists). Cancel the
  /// subscription to stop listening; implementations must not keep global
  /// caches keyed by UID.
  Stream<EmergencyContactListObservation> watchOwnContacts({
    required AuthenticatedIdentity identity,
  });

  /// Allocates a new contact document ID under the signed-in patient without
  /// writing. Callers retain the ID across create retries.
  String allocateContactId({required AuthenticatedIdentity identity});

  /// Creates a contact for the signed-in patient.
  ///
  /// When [contactId] is supplied, retrying the same pending creation returns
  /// the existing matching document instead of silently creating another.
  /// Conflicting data at that ID throws
  /// [EmergencyContactFailureCode.conflictingContact]. When omitted, a new
  /// document ID is allocated.
  Future<EmergencyContact> createContact({
    required AuthenticatedIdentity identity,
    required String fullName,
    required String contactNumber,
    String? contactId,
  });

  /// Updates only [fullName] and [contactNumber] for an owned contact.
  Future<EmergencyContact> updateContact({
    required AuthenticatedIdentity identity,
    required String contactId,
    required String fullName,
    required String contactNumber,
  });

  /// Removes an owned contact document.
  Future<void> removeContact({
    required AuthenticatedIdentity identity,
    required String contactId,
  });
}
