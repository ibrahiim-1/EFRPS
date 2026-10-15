import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_service.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_errors.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_observation.dart';
import 'package:efrps_mobile/core/session/app_session_scope.dart';
import 'package:efrps_mobile/features/caretaker/presentation/caretaker_dashboard_screen.dart';
import 'package:efrps_mobile/features/patient/data/patient_fall_event_records.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:efrps_mobile/features/patient/presentation/authenticated_activity_history_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/authenticated_incident_log_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/authenticated_risk_assessment_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_dashboard_screen.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/fake_caretaker_link_service.dart';
import 'support/fake_patient_record_service.dart';
import 'support/test_efrps_app.dart';

AccountProfile seedProfile({
  required String uid,
  required String email,
  required AccountRole role,
  String displayName = 'Display',
}) {
  return AccountProfile(
    uid: uid,
    displayName: displayName,
    email: email,
    role: role,
    status: AccountStatus.active,
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
  );
}

Future<void> useTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 2200));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

Future<TestEfrpsHarness> pumpSignedIn({
  required WidgetTester tester,
  required AccountRole role,
  required String uid,
  required String email,
  String displayName = 'Display',
  FakeCaretakerLinkService? links,
  FakePatientRecordService? records,
  EmergencyAlertService? emergencyAlertService,
}) async {
  final auth = FakeAuthService();
  final profiles = FakeAccountProfileService();
  final linkService = links ?? FakeCaretakerLinkService();
  final recordService = records ?? FakePatientRecordService();
  profiles.profiles[uid] = seedProfile(
    uid: uid,
    email: email,
    role: role,
    displayName: displayName,
  );

  final harness = await pumpTestEfrpsApp(
    tester,
    enableDevelopmentPreviews: false,
    auth: auth,
    profiles: profiles,
    links: linkService,
    records: recordService,
    emergencyAlertService: emergencyAlertService,
  );

  await tester.enterText(
    find.widgetWithText(TextFormField, 'Enter your email address'),
    email,
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Enter your password'),
    'secret',
  );
  await tester.tap(find.text('Sign in'));
  await tester.pumpAndSettle();

  if (uid != 'uid-signed-in') {
    auth.restoreIdentity(
      AuthenticatedIdentity(uid: uid, email: email, emailVerified: true),
    );
    await tester.pumpAndSettle();
  }

  expect(harness.accountSession.state, isA<AccountSessionReady>());
  return harness;
}

void seedActiveLink(FakeCaretakerLinkService links) {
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

void main() {
  testWidgets('dashboard risk summary shows confirmed score and clears on loss', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    final harness = await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      displayName: 'Pat',
      records: records,
    );

    expect(find.byType(PatientDashboardScreen), findsOneWidget);
    expect(find.textContaining('10 / 100 — LOW'), findsOneWidget);
    expect(find.textContaining('Assessed: 2026-03-15T10:05:00'), findsOneWidget);

    await harness.auth.signOut();
    await tester.pumpAndSettle();
    expect(find.textContaining('10 / 100 — LOW'), findsNothing);
  });

  testWidgets('dashboard risk summary ignores unconfirmed cache observations', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    expect(find.textContaining('10 / 100'), findsNothing);
    expect(find.textContaining('Confirming'), findsOneWidget);
  });

  testWidgets('dashboard risk summary shows confirmed-empty state', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      const PatientRecordDocumentObservation.missing(
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    expect(find.text('No assessment available'), findsOneWidget);
    expect(
      find.textContaining('No risk assessment snapshot is recorded yet'),
      findsOneWidget,
    );
  });

  testWidgets('patient self-access opens risk with server-confirmed snapshot', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      displayName: 'Pat',
      records: records,
    );

    expect(find.byType(PatientDashboardScreen), findsOneWidget);
    await tester.ensureVisible(find.text('Risk assessment'));
    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();

    expect(find.byType(AuthenticatedRiskAssessmentScreen), findsOneWidget);
    expect(find.textContaining('10 / 100'), findsOneWidget);
    expect(find.textContaining('Persistent shuffling'), findsWidgets);
    expect(find.text('Unavailable'), findsWidgets);
    expect(find.textContaining('Synthetic low-risk fixture'), findsOneWidget);
  });

  testWidgets('cache-first risk observation is not shown as current result', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('still confirming from the server'),
      findsOneWidget,
    );
    expect(find.textContaining('Synthetic low-risk fixture'), findsNothing);
  });

  testWidgets('confirmed-empty activity windows are not labeled as errors', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    records.emitWindows(
      'patient-1',
      const PatientRecordListObservation(
        items: [],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();

    expect(
      find.text('No activity windows are recorded for this patient yet.'),
      findsOneWidget,
    );
    expect(find.textContaining('do not have permission'), findsNothing);
  });

  testWidgets('permission error is not labeled as no records', (tester) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService()
      ..failRiskWith = const PatientRecordException(
        PatientRecordFailureCode.permissionDenied,
        'denied',
      );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();

    expect(find.textContaining('do not have permission'), findsWidgets);
    expect(find.textContaining('No risk assessment'), findsNothing);
  });

  testWidgets('zero-segment complete window opens as entirely unrecorded', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    final window = fakeWindowSummary(patientId: 'patient-1');
    records.emitWindows(
      'patient-1',
      PatientRecordListObservation(
        items: [window],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    records.emitAssembled(
      'patient-1',
      'win_1',
      fakeCompleteZeroWindow(patientId: 'patient-1'),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    expect(find.textContaining('0 segments'), findsOneWidget);
    await tester.tap(find.textContaining('0 segments'));
    await tester.pumpAndSettle();

    expect(find.textContaining('without an'), findsWidgets);
  });

  testWidgets('incident list navigates by document id without exposing it', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    final first = fakeFall(
      patientId: 'patient-1',
      documentId: 'doc_a',
      namespace: 'ns:1',
      runtimeKey: 'PFE_0001',
    );
    final second = AuthenticatedFallEvent(
      identity: const PatientRecordIdentity(
        documentId: 'doc_b',
        sourceNamespace: 'ns:2',
        sourceRecordKey: 'PFE_0001',
      ),
      patientId: 'patient-1',
      record: const PatientFallEventRecord(
        eventId: 'PFE_0001',
        startedAt: '2026-03-15T11:04:12',
        resolvedAt: '2026-03-15T11:04:22',
        status: FallConfirmationStatus.dismissed,
        confirmationResult: FallConfirmationAction.imOk,
      ),
    );
    records.emitFalls(
      'patient-1',
      PatientRecordListObservation(
        items: [first, second],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    records.emitFallDoc(
      'patient-1',
      'doc_b',
      PatientRecordDocumentObservation(
        value: second,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Emergency Incident Log'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Runtime id'), findsNothing);
    expect(find.textContaining('doc_'), findsNothing);
    expect(find.text('2026-03-15T10:04:12'), findsOneWidget);
    expect(find.text('2026-03-15T11:04:12'), findsOneWidget);

    await tester.tap(find.text('2026-03-15T11:04:12'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticatedIncidentDetailScreen), findsOneWidget);
    expect(find.text('PFE_0001'), findsWidgets);
  });

  testWidgets('incident pagination appends the next page', (tester) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    final page1 = fakeFall(
      patientId: 'patient-1',
      documentId: 'doc_1',
      namespace: 'ns:1',
    );
    final page2 = fakeFall(
      patientId: 'patient-1',
      documentId: 'doc_2',
      namespace: 'ns:1',
      runtimeKey: 'PFE_0002',
      startedAt: '2026-03-14T09:00:00',
      resolvedAt: '2026-03-14T09:00:10',
    );
    records.emitFalls(
      'patient-1',
      PatientRecordListObservation(
        items: [page1],
        isFromCache: false,
        hasPendingWrites: false,
        nextCursor: const PatientRecordPageCursor(
          patientId: 'patient-1',
          scope: 'fallEvents',
          documentId: 'doc_1',
          orderValue: '2026-03-15T10:04:12',
        ),
      ),
    );
    records.emitFalls(
      'patient-1',
      PatientRecordListObservation(
        items: [page2],
        isFromCache: false,
        hasPendingWrites: false,
      ),
      afterDocumentId: 'doc_1',
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Emergency Incident Log'));
    await tester.pumpAndSettle();
    expect(find.text('2026-03-15T10:04:12'), findsOneWidget);
    expect(find.text('2026-03-14T09:00:00'), findsNothing);

    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('2026-03-15T10:04:12'), findsOneWidget);
    expect(find.text('2026-03-14T09:00:00'), findsOneWidget);
    expect(records.fallCursorRequests, contains('doc_1'));
  });

  testWidgets('caretaker opens linked patient records with patient context', (
    tester,
  ) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      displayName: 'Care',
      links: links,
      records: records,
    );

    expect(find.byType(CaretakerDashboardScreen), findsOneWidget);
    await tester.ensureVisible(find.text('Pat Patient'));
    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();

    expect(find.text('Linked patient records (read-only)'), findsOneWidget);
    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expect(find.text('Viewing records for Pat Patient'), findsOneWidget);
    expect(find.textContaining('10 / 100'), findsOneWidget);
  });

  testWidgets('sign-out clears open authenticated risk route', (tester) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    final harness = await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticatedRiskAssessmentScreen), findsOneWidget);

    await harness.auth.signOut();
    await tester.pumpAndSettle();

    expect(find.byType(AuthenticatedRiskAssessmentScreen), findsNothing);
    expect(find.text('Sign in'), findsWidgets);
    expect(
      AppSessionScope.maybeOf(
        tester.element(find.text('Sign in').first),
      )?.recordsAccess.isAuthorized,
      isNot(true),
    );
  });

  testWidgets('approved unlink revokes open caretaker record route', (
    tester,
  ) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      links: links,
      records: records,
    );

    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10 / 100'), findsOneWidget);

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
    links.emitRelationshipsNow('caretaker-1');
    links.emitStateNow('patient-1');
    await tester.pumpAndSettle();

    expect(find.textContaining('10 / 100'), findsNothing);
    expect(find.textContaining('Access to this patient ended'), findsWidgets);
  });

  testWidgets('patient switch never briefly shows prior risk snapshot', (
    tester,
  ) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    links.relationships['rel_1'] = const AuthenticatedRelationship(
      linkId: 'rel_1',
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      sourceLinkRequestId: 'lr_1',
      status: RelationshipStatus.active,
      patientDisplayName: 'Pat One',
      caretakerDisplayName: 'Care',
    );
    links.relationships['rel_2'] = const AuthenticatedRelationship(
      linkId: 'rel_2',
      patientId: 'patient-2',
      caretakerId: 'caretaker-1',
      sourceLinkRequestId: 'lr_2',
      status: RelationshipStatus.active,
      patientDisplayName: 'Pat Two',
      caretakerDisplayName: 'Care',
    );
    links.states['patient-1'] = const PatientLinkState(
      patientId: 'patient-1',
      phase: PatientLinkPhase.linked,
      activeLinkId: 'rel_1',
      activeCaretakerId: 'caretaker-1',
    );
    links.states['patient-2'] = const PatientLinkState(
      patientId: 'patient-2',
      phase: PatientLinkPhase.linked,
      activeLinkId: 'rel_2',
      activeCaretakerId: 'caretaker-1',
    );

    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    final harness = await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      links: links,
      records: records,
    );

    await tester.tap(find.text('Pat One'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10 / 100'), findsOneWidget);

    final scope = AppSessionScope.of(
      tester.element(find.byType(AuthenticatedRiskAssessmentScreen)),
    );
    scope.recordsAccess.selectLinkedPatient(
      patientId: 'patient-2',
      patientDisplayName: 'Pat Two',
    );
    await tester.pump();
    expect(find.textContaining('10 / 100'), findsNothing);
    expect(
      find.textContaining('still confirming').evaluate().isNotEmpty ||
          find.textContaining('Loading latest risk').evaluate().isNotEmpty ||
          find.textContaining('No risk assessment').evaluate().isNotEmpty ||
          find.textContaining('Access to this patient').evaluate().isNotEmpty,
      isTrue,
    );
    expect(harness.records.riskWatchCount, greaterThanOrEqualTo(1));
  });

  testWidgets(
    'activity detail clears history on approved unlink and session unverified',
    (tester) async {
      await useTallSurface(tester);
      final links = FakeCaretakerLinkService();
      seedActiveLink(links);
      final records = FakePatientRecordService();
      records.emitWindows(
        'patient-1',
        PatientRecordListObservation(
          items: [fakeWindowSummary(patientId: 'patient-1', segmentCount: 1)],
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      records.emitAssembled(
        'patient-1',
        'win_1',
        fakePopulatedWindow(patientId: 'patient-1'),
      );

      final harness = await pumpSignedIn(
        tester: tester,
        role: AccountRole.caretaker,
        uid: 'caretaker-1',
        email: 'caretaker@example.com',
        links: links,
        records: records,
      );

      await tester.tap(find.text('Pat Patient'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Activity history'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('1 segments'));
      await tester.pumpAndSettle();
      expect(
        find.byType(AuthenticatedActivityHistoryDetailScreen),
        findsOneWidget,
      );
      expect(find.textContaining('Sitting'), findsWidgets);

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
      links.emitRelationshipsNow('caretaker-1');
      links.emitStateNow('patient-1');
      await tester.pumpAndSettle();
      expect(find.textContaining('Sitting'), findsNothing);
      expect(find.textContaining('Access to this patient ended'), findsWidgets);

      // Restore link, reopen, then same-UID unverified.
      seedActiveLink(links);
      links.emitRelationshipsNow('caretaker-1');
      links.emitStateNow('patient-1');
      await tester.pumpAndSettle();
      await tester.tap(find.text('‹  Linked patient'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Activity history'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('1 segments'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sitting'), findsWidgets);

      harness.profiles.emitObservation(
        'caretaker-1',
        AccountProfileObservation.present(
          profile: harness.profiles.profiles['caretaker-1']!,
          isFromCache: true,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Sitting'), findsNothing);
    },
  );

  testWidgets('pending unlink retains open activity detail', (tester) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);
    final records = FakePatientRecordService();
    records.emitWindows(
      'patient-1',
      PatientRecordListObservation(
        items: [fakeWindowSummary(patientId: 'patient-1', segmentCount: 1)],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    records.emitAssembled(
      'patient-1',
      'win_1',
      fakePopulatedWindow(patientId: 'patient-1'),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      links: links,
      records: records,
    );

    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('1 segments'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sitting'), findsWidgets);

    links.states['patient-1'] = const PatientLinkState(
      patientId: 'patient-1',
      phase: PatientLinkPhase.pendingUnlink,
      activeLinkId: 'rel_1',
      activeCaretakerId: 'caretaker-1',
      pendingUnlinkRequestId: 'ul_1',
    );
    links.emitStateNow('patient-1');
    await tester.pumpAndSettle();
    expect(find.textContaining('Sitting'), findsWidgets);
  });

  testWidgets('record denial clears retained risk while incident stays gated', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    records.emitRisk(
      'patient-1',
      PatientRecordDocumentObservation(
        value: fakeRisk(patientId: 'patient-1'),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    records.emitFalls(
      'patient-1',
      PatientRecordListObservation(
        items: [
          fakeFall(
            patientId: 'patient-1',
            documentId: 'doc_1',
            namespace: 'ns:1',
          ),
        ],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    final harness = await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10 / 100'), findsOneWidget);

    // Open incident underneath by popping and pushing, then deny via risk error.
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emergency Incident Log'));
    await tester.pumpAndSettle();
    expect(find.text('View details'), findsOneWidget);

    AppSessionScope.of(
      tester.element(find.text('Emergency Incident Log').first),
    ).recordsAccess.reportRecordPermissionDenied(
      const PatientRecordException(
        PatientRecordFailureCode.permissionDenied,
        'denied',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('View details'), findsNothing);
    expect(find.textContaining('do not have permission'), findsWidgets);
    expect(harness.records.riskWatchCount, greaterThanOrEqualTo(1));
  });

  testWidgets('cache-first load-more waits for server confirmation', (
    tester,
  ) async {
    await useTallSurface(tester);
    final records = FakePatientRecordService();
    final page1 = fakeFall(
      patientId: 'patient-1',
      documentId: 'doc_1',
      namespace: 'ns:1',
    );
    final page2 = fakeFall(
      patientId: 'patient-1',
      documentId: 'doc_2',
      namespace: 'ns:1',
      runtimeKey: 'PFE_0002',
      startedAt: '2026-03-14T09:00:00',
      resolvedAt: '2026-03-14T09:00:10',
    );
    records.emitFalls(
      'patient-1',
      PatientRecordListObservation(
        items: [page1],
        isFromCache: false,
        hasPendingWrites: false,
        nextCursor: const PatientRecordPageCursor(
          patientId: 'patient-1',
          scope: 'fallEvents',
          documentId: 'doc_1',
          orderValue: '2026-03-15T10:04:12',
        ),
      ),
    );
    records.emitFallsSequence('patient-1', 'doc_1', [
      PatientRecordListObservation(
        items: [page2],
        isFromCache: true,
        hasPendingWrites: false,
      ),
      PatientRecordListObservation(
        items: [page2],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    ]);

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.patient,
      uid: 'patient-1',
      email: 'patient@example.com',
      records: records,
    );

    await tester.tap(find.text('Emergency Incident Log'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    // Advance past the fake cache→confirmed gap without treating cache as final.
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.text('2026-03-14T09:00:00'), findsNothing);
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('2026-03-14T09:00:00'), findsOneWidget);
    expect(records.fallCursorRequests, contains('doc_1'));
  });

  testWidgets('leaving linked patient clears selected access watch', (
    tester,
  ) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);

    final harness = await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      links: links,
    );

    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    expect(
      AppSessionScope.of(
        tester.element(find.text('Linked patient records (read-only)')),
      ).recordsAccess.selectedPatientId,
      'patient-1',
    );

    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    expect(harness.accountSession.state, isA<AccountSessionReady>());
    final scope = AppSessionScope.of(
      tester.element(find.byType(CaretakerDashboardScreen)),
    );
    expect(scope.recordsAccess.selectedPatientId, isNull);
  });
}
