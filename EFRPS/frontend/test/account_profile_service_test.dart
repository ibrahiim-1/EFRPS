import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_parsing.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';

import 'support/fake_account_profile_service.dart';

void main() {
  const identity = AuthenticatedIdentity(
    uid: 'uid-patient-1',
    email: 'patient@example.com',
    emailVerified: true,
  );

  group('AccountRole parsing', () {
    test('parses supported roles and rejects unknowns without defaulting', () {
      expect(AccountRole.tryParse('patient'), AccountRole.patient);
      expect(AccountRole.tryParse('caretaker'), AccountRole.caretaker);
      expect(AccountRole.tryParse('hospital'), AccountRole.hospital);
      expect(AccountRole.tryParse('admin'), AccountRole.admin);
      expect(AccountRole.tryParse('Patient'), isNull);
      expect(AccountRole.tryParse(null), isNull);
      expect(AccountRole.tryParse(''), isNull);
    });
  });

  group('parseAccountProfileDocument', () {
    test('parses a valid document', () {
      final profile = parseAccountProfileDocument(
        uid: 'uid-1',
        data: {
          'displayName': 'Alex Patient',
          'email': 'alex@example.com',
          'role': 'patient',
          'status': 'active',
        },
      );
      expect(profile.role, AccountRole.patient);
      expect(profile.status, AccountStatus.active);
    });

    test('rejects missing or unsupported role instead of defaulting', () {
      expect(
        () => parseAccountProfileDocument(
          uid: 'uid-1',
          data: {
            'displayName': 'Alex',
            'email': 'alex@example.com',
            'status': 'active',
          },
        ),
        throwsA(
          isA<AccountProfileException>().having(
            (e) => e.code,
            'code',
            AccountProfileFailureCode.malformedProfile,
          ),
        ),
      );
      expect(
        () => parseAccountProfileDocument(
          uid: 'uid-1',
          data: {
            'displayName': 'Alex',
            'email': 'alex@example.com',
            'role': 'superuser',
            'status': 'active',
          },
        ),
        throwsA(
          isA<AccountProfileException>().having(
            (e) => e.code,
            'code',
            AccountProfileFailureCode.malformedProfile,
          ),
        ),
      );
    });

    test('rejects unknown privilege fields', () {
      expect(
        () => parseAccountProfileDocument(
          uid: 'uid-1',
          data: {
            'displayName': 'Alex',
            'email': 'alex@example.com',
            'role': 'patient',
            'status': 'active',
            'hospitalId': 'hospital-1',
          },
        ),
        throwsA(
          isA<AccountProfileException>().having(
            (e) => e.code,
            'code',
            AccountProfileFailureCode.malformedProfile,
          ),
        ),
      );
    });
  });

  group('FakeAccountProfileService', () {
    late FakeAccountProfileService service;

    setUp(() {
      service = FakeAccountProfileService();
    });

    tearDown(() async {
      await service.dispose();
    });

    test(
      'createInitialProfile provisions patient and caretaker only',
      () async {
        final patient = await service.createInitialProfile(
          identity: identity,
          displayName: '  Alex Patient  ',
          role: AccountRole.patient,
        );
        expect(patient.displayName, 'Alex Patient');
        expect(patient.role, AccountRole.patient);
        expect(patient.email, 'patient@example.com');

        await expectLater(
          service.createInitialProfile(
            identity: identity,
            displayName: 'Alex Patient',
            role: AccountRole.admin,
          ),
          throwsA(
            isA<AccountProfileException>().having(
              (e) => e.code,
              'code',
              AccountProfileFailureCode.validationFailed,
            ),
          ),
        );
      },
    );

    test('matching create retry returns existing profile', () async {
      final first = await service.createInitialProfile(
        identity: identity,
        displayName: 'Alex Patient',
        role: AccountRole.patient,
      );
      final second = await service.createInitialProfile(
        identity: identity,
        displayName: 'Alex Patient',
        role: AccountRole.patient,
      );
      expect(identical(first, second) || first == second, isTrue);
      expect(service.profiles.length, 1);
    });

    test('conflicting create retry is rejected', () async {
      await service.createInitialProfile(
        identity: identity,
        displayName: 'Alex Patient',
        role: AccountRole.patient,
      );
      await expectLater(
        service.createInitialProfile(
          identity: identity,
          displayName: 'Alex Caretaker',
          role: AccountRole.caretaker,
        ),
        throwsA(
          isA<AccountProfileException>().having(
            (e) => e.code,
            'code',
            AccountProfileFailureCode.conflictingProfile,
          ),
        ),
      );
    });

    test('fetchOwnProfile distinguishes missing from present', () async {
      expect(await service.fetchOwnProfile(identity: identity), isNull);
      await service.createInitialProfile(
        identity: identity,
        displayName: 'Alex Patient',
        role: AccountRole.patient,
      );
      final loaded = await service.fetchOwnProfile(identity: identity);
      expect(loaded?.uid, 'uid-patient-1');
    });

    test('updateDisplayName requires an existing profile', () async {
      await expectLater(
        service.updateDisplayName(identity: identity, displayName: 'New Name'),
        throwsA(
          isA<AccountProfileException>().having(
            (e) => e.code,
            'code',
            AccountProfileFailureCode.missingProfile,
          ),
        ),
      );

      await service.createInitialProfile(
        identity: identity,
        displayName: 'Alex Patient',
        role: AccountRole.patient,
      );
      final updated = await service.updateDisplayName(
        identity: identity,
        displayName: '  Alex Updated  ',
      );
      expect(updated.displayName, 'Alex Updated');
      expect(updated.role, AccountRole.patient);
      expect(updated.email, 'patient@example.com');
    });

    test('watchOwnProfile emits null then the created profile', () async {
      final values = <AccountProfile?>[];
      final sub = service
          .watchOwnProfile(identity: identity)
          .listen(values.add);
      addTearDown(sub.cancel);

      await pumpEventQueue();
      expect(values.single, isNull);

      await service.createInitialProfile(
        identity: identity,
        displayName: 'Alex Patient',
        role: AccountRole.patient,
      );
      await pumpEventQueue();
      expect(values.last?.displayName, 'Alex Patient');
    });
  });
}
