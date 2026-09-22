import 'package:flutter/foundation.dart';

import 'patient_profile_models.dart';
import 'patient_profile_service.dart';

typedef PatientProfileIdGenerator = String Function(String prefix);

/// In-memory [PatientProfileService] for development previews and tests.
///
/// Owned by the development host — not a global singleton. Restarting the app
/// creates a fresh instance. Release builds must not mount this service.
class MockPatientProfileService extends ChangeNotifier
    implements PatientProfileService {
  MockPatientProfileService({
    required PatientProfile seedProfile,
    List<EmergencyContact> seedContacts = const [],
    PatientProfileIdGenerator? idGenerator,
  }) : _idGenerator = idGenerator ?? _defaultIdGenerator {
    _profiles[seedProfile.patientId] = seedProfile;
    for (final contact in seedContacts) {
      if (contact.patientId != seedProfile.patientId) {
        throw ArgumentError(
          'Seed contact ${contact.contactId} belongs to '
          '${contact.patientId}, not ${seedProfile.patientId}.',
        );
      }
      _contacts.add(contact);
    }
  }

  final PatientProfileIdGenerator _idGenerator;

  final Map<String, PatientProfile> _profiles = <String, PatientProfile>{};
  final List<EmergencyContact> _contacts = <EmergencyContact>[];

  int _sequence = 0;
  bool _disposed = false;

  static String _defaultIdGenerator(String prefix) {
    return '$prefix-${DateTime.now().microsecondsSinceEpoch}';
  }

  String _nextId(String prefix) {
    _sequence += 1;
    return _idGenerator('$prefix-$_sequence');
  }

  void _ensureNotDisposed() {
    assert(!_disposed);
    if (_disposed) {
      throw StateError('MockPatientProfileService has been disposed.');
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Never _fail(PatientProfileErrorCode code, String message) {
    throw PatientProfileException(code, message);
  }

  PatientProfile _requireProfile(String patientId) {
    final profile = _profiles[patientId];
    if (profile == null) {
      _fail(
        PatientProfileErrorCode.unknownPatient,
        'Unknown patient account: $patientId',
      );
    }
    return profile;
  }

  String _normalizeDisplayName(String value) {
    final name = value.trim();
    if (name.isEmpty) {
      _fail(PatientProfileErrorCode.validationFailed, 'Full name is required.');
    }
    return name;
  }

  String _normalizeContactName(String value) {
    final name = value.trim();
    if (name.isEmpty) {
      _fail(
        PatientProfileErrorCode.validationFailed,
        'Contact full name is required.',
      );
    }
    return name;
  }

  static final RegExp _contactAllowed = RegExp(r'^[\d\s+\-()]+$');

  String _normalizeContactNumber(String value) {
    final contact = value.trim();
    if (contact.isEmpty) {
      _fail(
        PatientProfileErrorCode.validationFailed,
        'Contact number is required.',
      );
    }
    if (!_contactAllowed.hasMatch(contact)) {
      _fail(
        PatientProfileErrorCode.validationFailed,
        'Enter a valid contact number.',
      );
    }
    final digitCount = contact.replaceAll(RegExp(r'\D'), '').length;
    if (digitCount < 7 || digitCount > 15) {
      _fail(
        PatientProfileErrorCode.validationFailed,
        'Enter a contact number with 7 to 15 digits.',
      );
    }
    return contact;
  }

  EmergencyContact _requireContact(String contactId) {
    for (final contact in _contacts) {
      if (contact.contactId == contactId) {
        return contact;
      }
    }
    _fail(
      PatientProfileErrorCode.unknownContact,
      'Unknown emergency contact: $contactId',
    );
  }

  @override
  PatientProfile profileFor(String patientId) {
    _ensureNotDisposed();
    return _requireProfile(patientId);
  }

  @override
  PatientProfile updateDisplayName({
    required String actorPatientId,
    required String displayName,
  }) {
    _ensureNotDisposed();
    final current = _requireProfile(actorPatientId);
    final updated = current.copyWith(
      displayName: _normalizeDisplayName(displayName),
    );
    _profiles[actorPatientId] = updated;
    _notify();
    return updated;
  }

  @override
  List<EmergencyContact> contactsFor(String patientId) {
    _ensureNotDisposed();
    _requireProfile(patientId);
    return List<EmergencyContact>.unmodifiable(
      _contacts.where((contact) => contact.patientId == patientId).toList(),
    );
  }

  @override
  EmergencyContact addContact({
    required String actorPatientId,
    required String fullName,
    required String contactNumber,
  }) {
    _ensureNotDisposed();
    _requireProfile(actorPatientId);
    final contact = EmergencyContact(
      contactId: _nextId('contact'),
      patientId: actorPatientId,
      fullName: _normalizeContactName(fullName),
      contactNumber: _normalizeContactNumber(contactNumber),
    );
    _contacts.add(contact);
    _notify();
    return contact;
  }

  @override
  EmergencyContact updateContact({
    required String actorPatientId,
    required String contactId,
    required String fullName,
    required String contactNumber,
  }) {
    _ensureNotDisposed();
    _requireProfile(actorPatientId);
    final existing = _requireContact(contactId);
    if (existing.patientId != actorPatientId) {
      _fail(
        PatientProfileErrorCode.wrongPatientScope,
        'Contact $contactId does not belong to patient $actorPatientId.',
      );
    }
    final updated = existing.copyWith(
      fullName: _normalizeContactName(fullName),
      contactNumber: _normalizeContactNumber(contactNumber),
    );
    final index = _contacts.indexWhere((c) => c.contactId == contactId);
    _contacts[index] = updated;
    _notify();
    return updated;
  }

  @override
  void removeContact({
    required String actorPatientId,
    required String contactId,
  }) {
    _ensureNotDisposed();
    _requireProfile(actorPatientId);
    final existing = _requireContact(contactId);
    if (existing.patientId != actorPatientId) {
      _fail(
        PatientProfileErrorCode.wrongPatientScope,
        'Contact $contactId does not belong to patient $actorPatientId.',
      );
    }
    _contacts.removeWhere((contact) => contact.contactId == contactId);
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
