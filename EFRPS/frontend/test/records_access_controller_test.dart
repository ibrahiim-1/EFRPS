import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_observation.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_errors.dart';
import 'package:efrps_mobile/core/patient_records/records_access_controller.dart';
import 'package:efrps_mobile/core/patient_records/records_access_models.dart';
import 'package:efrps_mobile/core/session/link_workflow_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/fake_caretaker_directory_service.dart';
import 'support/fake_caretaker_link_service.dart';

void main() {
  late FakeAuthService auth;
  late FakeAccountProfileService profiles;
  late FakeCaretakerLinkService links;
  late FakeCaretakerDirectoryService directory;
  late AuthSessionController authSession;
  late AccountSessionController accountSession;
  late LinkWorkflowController linkWorkflow;
  late RecordsAccessController recordsAccess;

  const patient = AuthenticatedIdentity(
    uid: 'patient-1',
    email: 'patient@example.com',
    emailVerified: true,
  );
  const caretaker = AuthenticatedIdentity(
    uid: 'caretaker-1',
    email: 'caretaker@example.com',
    emailVerified: true,
  );

  setUp(() async {
    auth = FakeAuthService();
    profiles = FakeAccountProfileService();
    links = FakeCaretakerLinkService();
    directory = FakeCaretakerDirectoryService();
    authSession = AuthSessionController(authService: auth);
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
    linkWorkflow = LinkWorkflowController(
      accountSession: accountSession,
      linkService: links,
      directoryService: directory,
    );
    recordsAccess = RecordsAccessController(
      accountSession: accountSession,
      linkWorkflow: linkWorkflow,
      linkService: links,
    );
    await pumpEventQueue();
  });

  tearDown(() async {
    recordsAccess.dispose();
    linkWorkflow.dispose();
    accountSession.dispose();
    authSession.dispose();
    await profiles.dispose();
    await auth.dispose();
  });

  Future<void> becomeReady({
    required AuthenticatedIdentity identity,
    required AccountRole role,
  }) async {
    profiles.profiles[identity.uid] = AccountProfile(
      uid: identity.uid,
      email: identity.email!,
      displayName: role == AccountRole.patient ? 'Pat' : 'Care',
      role: role,
      status: AccountStatus.active,
    );
    auth.restoreIdentity(identity);
    await pumpEventQueue();
    expect(accountSession.state, isA<AccountSessionReady>());
  }

  void seedActiveLink() {
    links.relationships['rel_1'] = const AuthenticatedRelationship(
      linkId: 'rel_1',
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      sourceLinkRequestId: 'lr_1',
      status: RelationshipStatus.active,
      patientDisplayName: 'Pat Patient',
      caretakerDisplayName: 'Care Caretaker',
    );
    links.states['patient-1'] = const PatientLinkState(
      patientId: 'patient-1',
      phase: PatientLinkPhase.linked,
      activeLinkId: 'rel_1',
      activeCaretakerId: 'caretaker-1',
    );
  }

  Future<void> authorizeCaretaker() async {
    seedActiveLink();
    await becomeReady(identity: caretaker, role: AccountRole.caretaker);
    recordsAccess.selectLinkedPatient(
      patientId: patient.uid,
      patientDisplayName: 'Pat Patient',
    );
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isTrue);
  }

  test('patient Ready session authorizes self records', () async {
    await becomeReady(identity: patient, role: AccountRole.patient);
    expect(recordsAccess.state, isA<RecordsAccessAuthorized>());
    final grant = recordsAccess.authorizedGrant!;
    expect(grant.patientId, patient.uid);
    expect(grant.isPatientSelf, isTrue);
  });

  test('unverified session denies record content', () {
    expect(recordsAccess.state, isA<RecordsAccessDenied>());
    final denied = recordsAccess.state as RecordsAccessDenied;
    expect(denied.reason, RecordsAccessDenialReason.sessionUnverified);
  });

  test('same-UID ProfileUnverified revokes prior patient grant', () async {
    await becomeReady(identity: patient, role: AccountRole.patient);
    expect(recordsAccess.isAuthorized, isTrue);

    profiles.emitObservation(
      patient.uid,
      AccountProfileObservation.present(
        profile: profiles.profiles[patient.uid]!,
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await pumpEventQueue();
    expect(accountSession.state, isA<AccountSessionProfileUnverified>());
    expect(recordsAccess.isAuthorized, isFalse);
    expect(
      (recordsAccess.state as RecordsAccessDenied).reason,
      RecordsAccessDenialReason.sessionUnverified,
    );
  });

  test(
    'caretaker requires selection then matching confirmed link state',
    () async {
      seedActiveLink();
      await becomeReady(identity: caretaker, role: AccountRole.caretaker);
      await pumpEventQueue();

      expect(recordsAccess.state, isA<RecordsAccessDenied>());
      expect(
        (recordsAccess.state as RecordsAccessDenied).reason,
        RecordsAccessDenialReason.noSelection,
      );

      recordsAccess.selectLinkedPatient(
        patientId: patient.uid,
        patientDisplayName: 'Pat Patient',
      );
      await pumpEventQueue();

      expect(recordsAccess.state, isA<RecordsAccessAuthorized>());
      expect(recordsAccess.authorizedGrant!.patientId, patient.uid);
      expect(recordsAccess.authorizedGrant!.isCaretakerView, isTrue);
    },
  );

  test('cache-first link observations do not authorize caretaker', () async {
    seedActiveLink();
    await becomeReady(identity: caretaker, role: AccountRole.caretaker);
    recordsAccess.selectLinkedPatient(
      patientId: patient.uid,
      patientDisplayName: 'Pat Patient',
    );
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isTrue);

    links.emitRelationshipsObservation(
      caretaker.uid,
      RelationshipListObservation(
        items: [links.relationships['rel_1']!],
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isFalse);
    expect(
      (recordsAccess.state as RecordsAccessDenied).reason,
      RecordsAccessDenialReason.accessUnverified,
    );

    links.emitRelationshipsNow(caretaker.uid);
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isTrue);
  });

  test('pending_unlink retains caretaker access', () async {
    await authorizeCaretaker();

    links.states['patient-1'] = const PatientLinkState(
      patientId: 'patient-1',
      phase: PatientLinkPhase.pendingUnlink,
      activeLinkId: 'rel_1',
      activeCaretakerId: 'caretaker-1',
      pendingUnlinkRequestId: 'ul_1',
    );
    links.emitStateNow('patient-1');
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isTrue);
  });

  test('approved unlink / free state revokes caretaker access', () async {
    await authorizeCaretaker();

    links.relationships['rel_1'] = const AuthenticatedRelationship(
      linkId: 'rel_1',
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      sourceLinkRequestId: 'lr_1',
      status: RelationshipStatus.ended,
      patientDisplayName: 'Pat Patient',
      caretakerDisplayName: 'Care Caretaker',
    );
    links.states['patient-1'] = const PatientLinkState(
      patientId: 'patient-1',
      phase: PatientLinkPhase.free,
    );
    links.emitRelationshipsNow(caretaker.uid);
    links.emitStateNow(patient.uid);
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isFalse);
    expect(
      (recordsAccess.state as RecordsAccessDenied).reason,
      RecordsAccessDenialReason.accessRevoked,
    );
  });

  test('mismatched activeCaretakerId revokes access', () async {
    await authorizeCaretaker();
    links.states['patient-1'] = const PatientLinkState(
      patientId: 'patient-1',
      phase: PatientLinkPhase.linked,
      activeLinkId: 'rel_1',
      activeCaretakerId: 'other-caretaker',
    );
    links.emitStateNow(patient.uid);
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isFalse);
    expect(
      (recordsAccess.state as RecordsAccessDenied).reason,
      RecordsAccessDenialReason.accessRevoked,
    );
  });

  test(
    'late selected-state callback after selection change is ignored',
    () async {
      seedActiveLink();
      await becomeReady(identity: caretaker, role: AccountRole.caretaker);
      recordsAccess.selectLinkedPatient(
        patientId: patient.uid,
        patientDisplayName: 'Pat Patient',
      );
      await pumpEventQueue();
      final genBefore = recordsAccess.generation;

      recordsAccess.selectLinkedPatient(
        patientId: 'patient-other',
        patientDisplayName: 'Other',
      );
      expect(recordsAccess.generation, greaterThan(genBefore));

      // Stale observation for the previous patient must not restore access.
      links.emitStateObservation(
        patient.uid,
        PatientLinkStateObservation(
          value: links.states[patient.uid],
          exists: true,
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await pumpEventQueue();
      expect(recordsAccess.authorizedGrant?.patientId, isNot(patient.uid));
      expect(recordsAccess.isAuthorized, isFalse);
    },
  );

  test('clearAfterSignOutOrSwitch hides prior grant', () async {
    await becomeReady(identity: patient, role: AccountRole.patient);
    expect(recordsAccess.isAuthorized, isTrue);
    recordsAccess.clearAfterSignOutOrSwitch();
    auth.restoreIdentity(
      const AuthenticatedIdentity(uid: 'gone', email: 'x@y.com'),
    );
    await auth.signOut();
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isFalse);
  });

  test('account switch clears prior patient grant', () async {
    await becomeReady(identity: patient, role: AccountRole.patient);
    expect(recordsAccess.authorizedGrant!.patientId, patient.uid);
    final gen = recordsAccess.generation;

    await becomeReady(identity: caretaker, role: AccountRole.caretaker);
    recordsAccess.clearAfterSignOutOrSwitch();
    await pumpEventQueue();
    expect(recordsAccess.generation, greaterThan(gen));
    expect(recordsAccess.isAuthorized, isFalse);
  });

  test('generation bumps on selection change', () async {
    seedActiveLink();
    await becomeReady(identity: caretaker, role: AccountRole.caretaker);
    final before = recordsAccess.generation;
    recordsAccess.selectLinkedPatient(
      patientId: patient.uid,
      patientDisplayName: 'Pat Patient',
    );
    expect(recordsAccess.generation, greaterThan(before));
  });

  test('relationship stream failure invalidates prior confirmation', () async {
    await authorizeCaretaker();
    final gen = recordsAccess.generation;

    links.emitRelationshipsError(caretaker.uid, Exception('permission-denied'));
    await pumpEventQueue();

    expect(recordsAccess.isAuthorized, isFalse);
    expect(
      (recordsAccess.state as RecordsAccessDenied).reason,
      RecordsAccessDenialReason.permissionDenied,
    );
    expect(recordsAccess.generation, greaterThan(gen));
    expect(linkWorkflow.relationshipsObservation, isNull);
    expect(linkWorkflow.relationshipsObservationError, isNotNull);

    // Recovery requires a fresh server-confirmed observation.
    links.emitRelationshipsNow(caretaker.uid);
    links.emitStateNow(patient.uid);
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isTrue);
  });

  test('relationship caretakerId must match viewer', () async {
    seedActiveLink();
    links.relationships['rel_1'] = const AuthenticatedRelationship(
      linkId: 'rel_1',
      patientId: 'patient-1',
      caretakerId: 'other-caretaker',
      sourceLinkRequestId: 'lr_1',
      status: RelationshipStatus.active,
      patientDisplayName: 'Pat Patient',
      caretakerDisplayName: 'Other',
    );
    await becomeReady(identity: caretaker, role: AccountRole.caretaker);
    recordsAccess.selectLinkedPatient(
      patientId: patient.uid,
      patientDisplayName: 'Pat Patient',
    );
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isFalse);
    expect(
      (recordsAccess.state as RecordsAccessDenied).reason,
      RecordsAccessDenialReason.accessRevoked,
    );
  });

  test('same-patient relationship replacement bumps generation', () async {
    await authorizeCaretaker();
    final gen = recordsAccess.generation;
    final priorLinkId = recordsAccess.authorizedGrant!.relationship!.linkId;

    links.relationships.remove('rel_1');
    links.relationships['rel_2'] = const AuthenticatedRelationship(
      linkId: 'rel_2',
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      sourceLinkRequestId: 'lr_2',
      status: RelationshipStatus.active,
      patientDisplayName: 'Pat Patient',
      caretakerDisplayName: 'Care Caretaker',
    );
    links.states['patient-1'] = const PatientLinkState(
      patientId: 'patient-1',
      phase: PatientLinkPhase.linked,
      activeLinkId: 'rel_2',
      activeCaretakerId: 'caretaker-1',
    );
    links.emitRelationshipsNow(caretaker.uid);
    links.emitStateNow(patient.uid);
    await pumpEventQueue();

    expect(recordsAccess.isAuthorized, isTrue);
    expect(recordsAccess.authorizedGrant!.relationship!.linkId, 'rel_2');
    expect(
      recordsAccess.authorizedGrant!.relationship!.linkId,
      isNot(priorLinkId),
    );
    expect(recordsAccess.generation, greaterThan(gen));
  });

  test('record permission denial revokes active grant', () async {
    await becomeReady(identity: patient, role: AccountRole.patient);
    expect(recordsAccess.isAuthorized, isTrue);
    final gen = recordsAccess.generation;

    recordsAccess.reportRecordPermissionDenied(
      const PatientRecordException(
        PatientRecordFailureCode.permissionDenied,
        'denied',
      ),
    );
    await pumpEventQueue();

    expect(recordsAccess.isAuthorized, isFalse);
    expect(
      (recordsAccess.state as RecordsAccessDenied).reason,
      RecordsAccessDenialReason.permissionDenied,
    );
    expect(recordsAccess.generation, greaterThan(gen));
  });

  test('malformed record errors do not revoke access', () async {
    await becomeReady(identity: patient, role: AccountRole.patient);
    recordsAccess.reportRecordPermissionDenied(
      const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'bad',
      ),
    );
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isTrue);
  });

  test('late callback after revoke/restore uses new generation', () async {
    await authorizeCaretaker();
    final genAuthorized = recordsAccess.generation;

    links.emitRelationshipsError(caretaker.uid, Exception('boom'));
    await pumpEventQueue();
    final genDenied = recordsAccess.generation;
    expect(genDenied, greaterThan(genAuthorized));
    expect(recordsAccess.isAuthorized, isFalse);

    links.emitRelationshipsNow(caretaker.uid);
    links.emitStateNow(patient.uid);
    await pumpEventQueue();
    expect(recordsAccess.isAuthorized, isTrue);
    // Generation advanced on revoke; restore must not reuse the prior gen.
    expect(recordsAccess.generation, greaterThanOrEqualTo(genDenied));
    expect(recordsAccess.generation, greaterThan(genAuthorized));
  });
}
