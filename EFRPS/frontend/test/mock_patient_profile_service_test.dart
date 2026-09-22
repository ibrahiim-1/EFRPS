import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/profile/mock_patient_profile_service.dart';
import 'package:efrps_mobile/core/profile/patient_profile_models.dart';

void main() {
  group('MockPatientProfileService', () {
    late MockPatientProfileService service;

    setUp(() {
      service = MockPatientProfileService(
        seedProfile: const PatientProfile(
          patientId: 'demo-patient-bilal',
          displayName: 'Bilal Ahmed',
          email: 'bilal.ahmed.demo@example.com',
        ),
        idGenerator: (prefix) => prefix,
      );
      addTearDown(service.dispose);
    });

    test('profile updates are immutable snapshots and scoped', () {
      final before = service.profileFor('demo-patient-bilal');
      final updated = service.updateDisplayName(
        actorPatientId: 'demo-patient-bilal',
        displayName: '  Bilal A.  ',
      );

      expect(updated.displayName, 'Bilal A.');
      expect(updated.email, before.email);
      expect(identical(updated, before), isFalse);
      expect(service.profileFor('demo-patient-bilal').displayName, 'Bilal A.');
      expect(
        () => service.profileFor('other-patient'),
        throwsA(
          isA<PatientProfileException>().having(
            (e) => e.code,
            'code',
            PatientProfileErrorCode.unknownPatient,
          ),
        ),
      );
    });

    test('rejects empty display name', () {
      expect(
        () => service.updateDisplayName(
          actorPatientId: 'demo-patient-bilal',
          displayName: '   ',
        ),
        throwsA(
          isA<PatientProfileException>().having(
            (e) => e.code,
            'code',
            PatientProfileErrorCode.validationFailed,
          ),
        ),
      );
      expect(
        service.profileFor('demo-patient-bilal').displayName,
        'Bilal Ahmed',
      );
    });

    test('contact add edit remove with immutable lists and scope checks', () {
      final created = service.addContact(
        actorPatientId: 'demo-patient-bilal',
        fullName: 'Sara Ahmed',
        contactNumber: '+92 300 1234567',
      );
      expect(created.contactId, 'contact-1');
      expect(service.contactsFor('demo-patient-bilal'), [created]);

      final listed = service.contactsFor('demo-patient-bilal');
      expect(() => listed.add(created), throwsUnsupportedError);

      final edited = service.updateContact(
        actorPatientId: 'demo-patient-bilal',
        contactId: created.contactId,
        fullName: 'Sara A.',
        contactNumber: '03001234567',
      );
      expect(edited.fullName, 'Sara A.');
      expect(edited.contactNumber, '03001234567');
      expect(identical(edited, created), isFalse);
      expect(
        identical(edited, service.contactsFor('demo-patient-bilal').single),
        isTrue,
      );

      service.removeContact(
        actorPatientId: 'demo-patient-bilal',
        contactId: created.contactId,
      );
      expect(service.contactsFor('demo-patient-bilal'), isEmpty);
    });

    test('rejects invalid contact numbers and cross-patient contact ids', () {
      expect(
        () => service.addContact(
          actorPatientId: 'demo-patient-bilal',
          fullName: 'Someone',
          contactNumber: 'abc',
        ),
        throwsA(isA<PatientProfileException>()),
      );

      final other = MockPatientProfileService(
        seedProfile: const PatientProfile(
          patientId: 'patient-b',
          displayName: 'Other',
          email: 'other@example.com',
        ),
        seedContacts: const [
          EmergencyContact(
            contactId: 'contact-x',
            patientId: 'patient-b',
            fullName: 'X',
            contactNumber: '03001112233',
          ),
        ],
      );
      addTearDown(other.dispose);

      expect(
        () => service.updateContact(
          actorPatientId: 'demo-patient-bilal',
          contactId: 'contact-x',
          fullName: 'Nope',
          contactNumber: '03001112233',
        ),
        throwsA(
          isA<PatientProfileException>().having(
            (e) => e.code,
            'code',
            PatientProfileErrorCode.unknownContact,
          ),
        ),
      );
    });
  });
}
