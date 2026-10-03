/// In-memory patient profile and emergency-contact records for the demo.
///
/// Field coverage follows FR-02 / FR-04 wording ("permitted" / "supported"
/// fields) plus concrete conventions already used in registration and hospital
/// forms. The report does not lock a full profile or contact attribute list.
class PatientProfile {
  const PatientProfile({
    required this.patientId,
    required this.displayName,
    required this.email,
  });

  /// Stable patient account id (matches the shared link demo patient).
  final String patientId;

  /// Display name shown in the patient preview (registration "Full name").
  final String displayName;

  /// Account email. Identity changes are out of scope for this demo.
  final String email;

  PatientProfile copyWith({String? displayName}) {
    return PatientProfile(
      patientId: patientId,
      displayName: displayName ?? this.displayName,
      email: email,
    );
  }
}

/// External emergency recipient for a patient — not an app account.
///
/// Updating a contact must not grant monitoring access (FR-04). Used by both
/// the in-memory demo service and authenticated Firestore persistence.
class EmergencyContact {
  const EmergencyContact({
    required this.contactId,
    required this.patientId,
    required this.fullName,
    required this.contactNumber,
    this.createdAt,
    this.updatedAt,
  });

  final String contactId;
  final String patientId;

  /// Recipient full name (same naming convention as registration).
  final String fullName;

  /// Reachability number (same validation style as hospital contact number).
  final String contactNumber;

  /// Server-confirmed create time when known; null while pending/unresolved.
  final DateTime? createdAt;

  /// Server-confirmed update time when known; null while pending/unresolved.
  final DateTime? updatedAt;

  EmergencyContact copyWith({
    String? fullName,
    String? contactNumber,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return EmergencyContact(
      contactId: contactId,
      patientId: patientId,
      fullName: fullName ?? this.fullName,
      contactNumber: contactNumber ?? this.contactNumber,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Typed failure from [PatientProfileService] mutations.
enum PatientProfileErrorCode {
  unknownPatient,
  unknownContact,
  validationFailed,
  wrongPatientScope,
}

class PatientProfileException implements Exception {
  const PatientProfileException(this.code, this.message);

  final PatientProfileErrorCode code;
  final String message;

  @override
  String toString() => 'PatientProfileException($code): $message';
}
