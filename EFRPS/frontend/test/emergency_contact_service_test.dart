import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_models.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_observation.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_parsing.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_schema.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_write.dart';

import 'support/fake_emergency_contact_service.dart';

const identity = AuthenticatedIdentity(
  uid: 'uid-patient',
  email: 'patient@example.com',
  emailVerified: true,
  providerIds: ['password'],
);

Matcher throwsContactValidation() =>
    throwsA(isA<EmergencyContactValidationException>());

void main() {
  group('production Dart contact-number validator', () {
    test('accepts formatted numbers with exactly 7 and 15 digits', () {
      expect(requireEmergencyContactNumber('123-4567'), '123-4567');
      expect(requireEmergencyContactNumber('(123) 4567'), '(123) 4567');
      expect(
        requireEmergencyContactNumber('+12 345-67890-12345'),
        '+12 345-67890-12345',
      );
      expect(
        requireEmergencyContactNumber('123456789012345'),
        '123456789012345',
      );
    });

    test('rejects six digits padded with separators including 123-456', () {
      expect(
        () => requireEmergencyContactNumber('123-456'),
        throwsContactValidation(),
      );
      expect(
        () => requireEmergencyContactNumber('12-34-56'),
        throwsContactValidation(),
      );
      expect(
        () => requireEmergencyContactNumber('(123) 456'),
        throwsContactValidation(),
      );
    });

    test('rejects sixteen digits', () {
      expect(
        () => requireEmergencyContactNumber('1234567890123456'),
        throwsContactValidation(),
      );
      expect(
        () => requireEmergencyContactNumber('1234-5678-9012-3456'),
        throwsContactValidation(),
      );
    });

    test('rejects formatting-only and whitespace-only values', () {
      expect(
        () => requireEmergencyContactNumber('---'),
        throwsContactValidation(),
      );
      expect(
        () => requireEmergencyContactNumber('() + -'),
        throwsContactValidation(),
      );
      expect(
        () => requireEmergencyContactNumber('   '),
        throwsContactValidation(),
      );
      expect(
        () => requireEmergencyContactNumber(''),
        throwsContactValidation(),
      );
    });

    test('rejects letters and unsupported characters', () {
      expect(
        () => requireEmergencyContactNumber('555-ABCD'),
        throwsContactValidation(),
      );
      expect(
        () => requireEmergencyContactNumber('555.0100'),
        throwsContactValidation(),
      );
      expect(
        () => requireEmergencyContactNumber('555#0100'),
        throwsContactValidation(),
      );
    });

    test('trims name and number and rejects blank names', () {
      expect(requireEmergencyContactName('  Sam  '), 'Sam');
      expect(
        () => requireEmergencyContactName('   '),
        throwsContactValidation(),
      );
      expect(requireEmergencyContactNumber(' 555-0100 '), '555-0100');
    });
  });

  group('production parser', () {
    test('parses valid documents and allows unresolved timestamps', () {
      final pending = parseEmergencyContactDocument(
        contactId: 'c1',
        expectedPatientId: 'uid-patient',
        data: {
          'patientId': 'uid-patient',
          'fullName': 'Sam',
          'contactNumber': '5550100',
          'createdAt': null,
          'updatedAt': null,
        },
      );
      expect(pending.createdAt, isNull);
      expect(pending.fullName, 'Sam');

      expect(
        () => parseEmergencyContactDocument(
          contactId: 'c1',
          expectedPatientId: 'uid-patient',
          data: {
            'patientId': 'uid-patient',
            'fullName': 'Sam',
            'contactNumber': '5550100',
            'createdAt': null,
            'updatedAt': null,
          },
          requireResolvedTimestamps: true,
        ),
        throwsA(
          isA<EmergencyContactException>().having(
            (e) => e.code,
            'code',
            EmergencyContactFailureCode.malformedContact,
          ),
        ),
      );
    });

    test('rejects ownership mismatch and unknown fields', () {
      expect(
        () => parseEmergencyContactDocument(
          contactId: 'c1',
          expectedPatientId: 'uid-patient',
          data: {
            'patientId': 'uid-other',
            'fullName': 'Sam',
            'contactNumber': '5550100',
          },
        ),
        throwsA(isA<EmergencyContactException>()),
      );
      expect(
        () => parseEmergencyContactDocument(
          contactId: 'c1',
          expectedPatientId: 'uid-patient',
          data: {
            'patientId': 'uid-patient',
            'fullName': 'Sam',
            'contactNumber': '5550100',
            'relationship': 'friend',
          },
        ),
        throwsA(isA<EmergencyContactException>()),
      );
    });
  });

  group('production Firestore adapter helpers', () {
    test('UID-derived document paths follow users/{uid}/emergencyContacts', () {
      expect(
        EmergencyContactPaths.collection('uid-patient'),
        'users/uid-patient/emergencyContacts',
      );
      expect(
        EmergencyContactPaths.document('uid-patient', 'stable-1'),
        'users/uid-patient/emergencyContacts/stable-1',
      );
      expect(
        EmergencyContactPaths.document(identity.uid, 'c2'),
        contains(identity.uid),
      );
      expect(
        EmergencyContactPaths.document('uid-a', 'c1'),
        isNot(EmergencyContactPaths.document('uid-b', 'c1')),
      );
    });

    test('matching create retry versus conflicting payload', () {
      final existing = EmergencyContact(
        contactId: 'stable-1',
        patientId: identity.uid,
        fullName: 'Sam Contact',
        contactNumber: '555-0100',
      );
      expect(
        matchesEmergencyContactCreate(
          existing: existing,
          fullName: 'Sam Contact',
          contactNumber: '555-0100',
          patientId: identity.uid,
        ),
        isTrue,
      );
      expect(
        matchesEmergencyContactCreate(
          existing: existing,
          fullName: 'Different',
          contactNumber: '555-0100',
          patientId: identity.uid,
        ),
        isFalse,
      );
      expect(
        matchesEmergencyContactCreate(
          existing: existing,
          fullName: 'Sam Contact',
          contactNumber: '555-0100',
          patientId: 'uid-other',
        ),
        isFalse,
      );
    });

    test('update payload preserves ownership and creation time fields', () {
      final create = buildEmergencyContactCreateData(
        patientId: identity.uid,
        fullName: 'Sam',
        contactNumber: '5550100',
      );
      expect(create.keys.toSet(), EmergencyContactFields.all);
      expect(create[EmergencyContactFields.patientId], identity.uid);
      expect(create[EmergencyContactFields.createdAt], isA<FieldValue>());
      expect(create[EmergencyContactFields.updatedAt], isA<FieldValue>());

      final update = buildEmergencyContactUpdateData(
        fullName: 'Sam Updated',
        contactNumber: '5550199',
      );
      expect(update.keys.toSet(), EmergencyContactFields.updatable);
      expect(update.containsKey(EmergencyContactFields.patientId), isFalse);
      expect(update.containsKey(EmergencyContactFields.createdAt), isFalse);
      expect(update[EmergencyContactFields.fullName], 'Sam Updated');
      expect(update[EmergencyContactFields.contactNumber], '5550199');
      expect(update[EmergencyContactFields.updatedAt], isA<FieldValue>());
    });

    test('read/write failures map to typed failures, not empty success', () {
      expect(
        mapFirestoreEmergencyContactError(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          ),
        ).code,
        EmergencyContactFailureCode.permissionDenied,
      );
      expect(
        mapFirestoreEmergencyContactError(
          FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
        ).code,
        EmergencyContactFailureCode.unavailable,
      );
      expect(
        mapFirestoreEmergencyContactError(
          FirebaseException(plugin: 'cloud_firestore', code: 'not-found'),
        ).code,
        EmergencyContactFailureCode.missingContact,
      );
      expect(
        mapFirestoreEmergencyContactError(
          const EmergencyContactValidationException('bad number'),
        ).code,
        EmergencyContactFailureCode.validationFailed,
      );
      final preserved = mapFirestoreEmergencyContactError(
        const EmergencyContactException(
          EmergencyContactFailureCode.conflictingContact,
          'conflict',
        ),
      );
      expect(preserved.code, EmergencyContactFailureCode.conflictingContact);

      // Mapping never invents an empty contact list / success sentinel.
      final mapped = mapFirestoreEmergencyContactError(StateError('boom'));
      expect(mapped, isA<EmergencyContactException>());
      expect(mapped.code, EmergencyContactFailureCode.unexpected);
    });
  });

  group(
    'FakeEmergencyContactService (double only — not Firestore adapter)',
    () {
      late FakeEmergencyContactService service;

      setUp(() {
        service = FakeEmergencyContactService();
      });

      tearDown(() async {
        await service.dispose();
      });

      test('create update remove and idempotent retry by contactId', () async {
        final created = await service.createContact(
          identity: identity,
          fullName: '  Sam Contact ',
          contactNumber: ' 555-0100 ',
          contactId: 'stable-1',
        );
        expect(created.contactId, 'stable-1');
        expect(created.fullName, 'Sam Contact');
        expect(created.patientId, 'uid-patient');

        final retry = await service.createContact(
          identity: identity,
          fullName: 'Sam Contact',
          contactNumber: '555-0100',
          contactId: 'stable-1',
        );
        expect(retry.contactId, 'stable-1');
        expect(service.createCount, 2);
        expect(service.contactsByUid['uid-patient'], hasLength(1));

        await expectLater(
          service.createContact(
            identity: identity,
            fullName: 'Different',
            contactNumber: '555-0100',
            contactId: 'stable-1',
          ),
          throwsA(
            isA<EmergencyContactException>().having(
              (e) => e.code,
              'code',
              EmergencyContactFailureCode.conflictingContact,
            ),
          ),
        );

        final updated = await service.updateContact(
          identity: identity,
          contactId: 'stable-1',
          fullName: 'Sam Updated',
          contactNumber: '555-0199',
        );
        expect(updated.fullName, 'Sam Updated');

        await service.removeContact(identity: identity, contactId: 'stable-1');
        expect(service.contactsByUid['uid-patient'], isEmpty);
      });

      test(
        'watch distinguishes pending and server-confirmed observations',
        () async {
          service.pendingWriteOnCreate = true;
          final events = <EmergencyContactListObservation>[];
          final sub = service
              .watchOwnContacts(identity: identity)
              .listen(events.add);

          await Future<void>.delayed(Duration.zero);
          expect(events, isNotEmpty);
          expect(events.last.isServerConfirmed, isTrue);
          expect(events.last.isConfirmedEmpty, isTrue);

          await service.createContact(
            identity: identity,
            fullName: 'Sam',
            contactNumber: '5550100',
          );
          await Future<void>.delayed(Duration.zero);

          expect(
            events.any((e) => e.hasPendingWrites && e.contacts.length == 1),
            isTrue,
          );
          expect(events.last.isServerConfirmed, isTrue);
          expect(events.last.contacts.single.fullName, 'Sam');

          await sub.cancel();
        },
      );

      test(
        'stream errors are preserved and not converted to empty lists',
        () async {
          final errors = <Object>[];
          final events = <EmergencyContactListObservation>[];
          final sub = service
              .watchOwnContacts(identity: identity)
              .listen(events.add, onError: errors.add);

          await Future<void>.delayed(Duration.zero);
          service.emitError(
            identity.uid,
            const EmergencyContactException(
              EmergencyContactFailureCode.permissionDenied,
              'Emergency contact access was denied.',
            ),
          );
          await Future<void>.delayed(Duration.zero);

          expect(errors, isNotEmpty);
          expect(
            errors.single,
            isA<EmergencyContactException>().having(
              (e) => e.code,
              'code',
              EmergencyContactFailureCode.permissionDenied,
            ),
          );
          expect(
            events.where((e) => e.isConfirmedEmpty && e.contacts.isEmpty),
            isNotEmpty,
          );

          await sub.cancel();
        },
      );

      test('create failures do not invent contacts', () async {
        service.failNextCreate = true;
        await expectLater(
          service.createContact(
            identity: identity,
            fullName: 'Sam',
            contactNumber: '5550100',
          ),
          throwsA(isA<EmergencyContactException>()),
        );
        expect(service.contactsByUid[identity.uid] ?? [], isEmpty);
      });
    },
  );
}
