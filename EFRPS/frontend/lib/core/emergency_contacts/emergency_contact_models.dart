import 'package:flutter/foundation.dart';

export '../profile/patient_profile_models.dart' show EmergencyContact;

/// Typed failures for authenticated emergency-contact operations.
enum EmergencyContactFailureCode {
  /// Client-side validation failed before Firestore was called.
  validationFailed,

  /// Missing authentication or security-rules denial.
  permissionDenied,

  /// The contact document does not exist for this patient.
  missingContact,

  /// Transport / Firestore unavailable.
  unavailable,

  /// Document exists but cannot be parsed safely.
  malformedContact,

  /// Create retry payload conflicts with an existing contact document.
  conflictingContact,

  /// Unexpected SDK or mapping failure.
  unexpected,
}

@immutable
class EmergencyContactException implements Exception {
  const EmergencyContactException(this.code, this.message, {this.cause});

  final EmergencyContactFailureCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'EmergencyContactException($code): $message';
}
