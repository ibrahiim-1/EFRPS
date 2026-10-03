/// Firestore field names for `users/{uid}/emergencyContacts/{contactId}`.
abstract final class EmergencyContactFields {
  static const patientId = 'patientId';
  static const fullName = 'fullName';
  static const contactNumber = 'contactNumber';
  static const createdAt = 'createdAt';
  static const updatedAt = 'updatedAt';

  static const Set<String> all = {
    patientId,
    fullName,
    contactNumber,
    createdAt,
    updatedAt,
  };

  /// Fields a client may change on update.
  static const Set<String> updatable = {fullName, contactNumber, updatedAt};
}

/// Shared contact-number character set used by the demo contact form.
final RegExp emergencyContactNumberAllowed = RegExp(r'^[\d\s+\-()]+$');

String prepareEmergencyContactName(String value) => value.trim();

String prepareEmergencyContactNumber(String value) => value.trim();

/// Validates and normalizes a contact full name (trim; reject blank).
String requireEmergencyContactName(String value) {
  final name = prepareEmergencyContactName(value);
  if (name.isEmpty) {
    throw const EmergencyContactValidationException(
      'Contact full name is required.',
    );
  }
  return name;
}

/// Validates and normalizes a contact number (trim; allowed chars; 7–15 digits).
String requireEmergencyContactNumber(String value) {
  final contact = prepareEmergencyContactNumber(value);
  if (contact.isEmpty) {
    throw const EmergencyContactValidationException(
      'Contact number is required.',
    );
  }
  if (!emergencyContactNumberAllowed.hasMatch(contact)) {
    throw const EmergencyContactValidationException(
      'Enter a valid contact number.',
    );
  }
  final digitCount = contact.replaceAll(RegExp(r'\D'), '').length;
  if (digitCount < 7 || digitCount > 15) {
    throw const EmergencyContactValidationException(
      'Enter a contact number with 7 to 15 digits.',
    );
  }
  return contact;
}

/// Lightweight validation failure used before mapping to service exceptions.
class EmergencyContactValidationException implements Exception {
  const EmergencyContactValidationException(this.message);

  final String message;

  @override
  String toString() => 'EmergencyContactValidationException($message)';
}
