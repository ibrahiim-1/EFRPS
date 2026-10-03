import 'package:cloud_firestore/cloud_firestore.dart';

import 'emergency_contact_schema.dart';

/// Canonical Firestore paths for `users/{uid}/emergencyContacts/{contactId}`.
///
/// [FirestoreEmergencyContactService] builds references from these strings so
/// ownership always follows the authenticated UID, not a caller-selected owner.
abstract final class EmergencyContactPaths {
  static String collection(String uid) => 'users/$uid/emergencyContacts';

  static String document(String uid, String contactId) =>
      '${collection(uid)}/$contactId';
}

/// Create payload written by the Firestore adapter (server timestamps).
Map<String, Object> buildEmergencyContactCreateData({
  required String patientId,
  required String fullName,
  required String contactNumber,
}) {
  return {
    EmergencyContactFields.patientId: patientId,
    EmergencyContactFields.fullName: fullName,
    EmergencyContactFields.contactNumber: contactNumber,
    EmergencyContactFields.createdAt: FieldValue.serverTimestamp(),
    EmergencyContactFields.updatedAt: FieldValue.serverTimestamp(),
  };
}

/// Update payload — only mutable contact fields. Does not touch ownership or
/// [EmergencyContactFields.createdAt].
Map<String, Object> buildEmergencyContactUpdateData({
  required String fullName,
  required String contactNumber,
}) {
  return {
    EmergencyContactFields.fullName: fullName,
    EmergencyContactFields.contactNumber: contactNumber,
    EmergencyContactFields.updatedAt: FieldValue.serverTimestamp(),
  };
}
