import 'package:flutter/foundation.dart';

import 'patient_profile_models.dart';

/// Profile and emergency-contact operations for one demo patient scope.
///
/// Separate from [LinkService]. Implementations must return immutable
/// snapshots and must not treat emergency contacts as linked caretakers.
abstract class PatientProfileService implements Listenable {
  /// Current profile for [patientId], or throws when unknown.
  PatientProfile profileFor(String patientId);

  /// Updates the permitted profile display name for [actorPatientId].
  ///
  /// Email and credentials are not modified through this API.
  PatientProfile updateDisplayName({
    required String actorPatientId,
    required String displayName,
  });

  /// Emergency contacts owned by [patientId], newest-last insertion order.
  List<EmergencyContact> contactsFor(String patientId);

  EmergencyContact addContact({
    required String actorPatientId,
    required String fullName,
    required String contactNumber,
  });

  EmergencyContact updateContact({
    required String actorPatientId,
    required String contactId,
    required String fullName,
    required String contactNumber,
  });

  /// Removes [contactId] when it belongs to [actorPatientId].
  void removeContact({
    required String actorPatientId,
    required String contactId,
  });
}
