import 'package:cloud_firestore/cloud_firestore.dart';

import 'emergency_contact_models.dart';
import 'emergency_contact_schema.dart';

/// Parses a Firestore emergency-contact document.
///
/// Unresolved server timestamps (`null`) are allowed on pending snapshots and
/// surface as null [EmergencyContact.createdAt] / [updatedAt] rather than as
/// malformed confirmed records.
EmergencyContact parseEmergencyContactDocument({
  required String contactId,
  required String expectedPatientId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  final unknownKeys = data.keys
      .where((key) => !EmergencyContactFields.all.contains(key))
      .toList(growable: false);
  if (unknownKeys.isNotEmpty) {
    throw EmergencyContactException(
      EmergencyContactFailureCode.malformedContact,
      'Emergency contact contains unsupported fields: '
      '${unknownKeys.join(', ')}.',
    );
  }

  final patientId = data[EmergencyContactFields.patientId];
  final fullName = data[EmergencyContactFields.fullName];
  final contactNumber = data[EmergencyContactFields.contactNumber];

  if (patientId is! String || patientId != expectedPatientId) {
    throw const EmergencyContactException(
      EmergencyContactFailureCode.malformedContact,
      'Emergency contact patientId is missing or does not match the owner.',
    );
  }
  if (fullName is! String || fullName.trim().isEmpty) {
    throw const EmergencyContactException(
      EmergencyContactFailureCode.malformedContact,
      'Emergency contact fullName is missing or invalid.',
    );
  }
  if (contactNumber is! String || contactNumber.trim().isEmpty) {
    throw const EmergencyContactException(
      EmergencyContactFailureCode.malformedContact,
      'Emergency contact contactNumber is missing or invalid.',
    );
  }

  return EmergencyContact(
    contactId: contactId,
    patientId: patientId,
    fullName: fullName,
    contactNumber: contactNumber,
    createdAt: _readTimestamp(
      data[EmergencyContactFields.createdAt],
      requireResolved: requireResolvedTimestamps,
    ),
    updatedAt: _readTimestamp(
      data[EmergencyContactFields.updatedAt],
      requireResolved: requireResolvedTimestamps,
    ),
  );
}

DateTime? _readTimestamp(Object? raw, {required bool requireResolved}) {
  if (raw == null) {
    if (requireResolved) {
      throw const EmergencyContactException(
        EmergencyContactFailureCode.malformedContact,
        'Emergency contact timestamp fields are unresolved.',
      );
    }
    return null;
  }
  if (raw is Timestamp) {
    return raw.toDate();
  }
  if (raw is DateTime) {
    return raw;
  }
  throw const EmergencyContactException(
    EmergencyContactFailureCode.malformedContact,
    'Emergency contact timestamp fields are invalid.',
  );
}

bool matchesEmergencyContactCreate({
  required EmergencyContact existing,
  required String fullName,
  required String contactNumber,
  required String patientId,
}) {
  return existing.patientId == patientId &&
      existing.fullName == fullName &&
      existing.contactNumber == contactNumber;
}

EmergencyContactException mapFirestoreEmergencyContactError(Object error) {
  if (error is EmergencyContactException) {
    return error;
  }
  if (error is EmergencyContactValidationException) {
    return EmergencyContactException(
      EmergencyContactFailureCode.validationFailed,
      error.message,
      cause: error,
    );
  }
  if (error is FirebaseException) {
    switch (error.code) {
      case 'permission-denied':
        return EmergencyContactException(
          EmergencyContactFailureCode.permissionDenied,
          'Emergency contact access was denied.',
          cause: error,
        );
      case 'unavailable':
      case 'deadline-exceeded':
      case 'network-request-failed':
        return EmergencyContactException(
          EmergencyContactFailureCode.unavailable,
          'Emergency contact service is unavailable.',
          cause: error,
        );
      case 'not-found':
        return EmergencyContactException(
          EmergencyContactFailureCode.missingContact,
          'Emergency contact does not exist.',
          cause: error,
        );
      default:
        return EmergencyContactException(
          EmergencyContactFailureCode.unexpected,
          'Emergency contact request failed unexpectedly.',
          cause: error,
        );
    }
  }
  return EmergencyContactException(
    EmergencyContactFailureCode.unexpected,
    'Emergency contact request failed unexpectedly.',
    cause: error,
  );
}
