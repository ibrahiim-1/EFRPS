import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_errors.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_feature.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_models.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_observation.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_observation.dart';
import 'package:efrps_mobile/features/caretaker/presentation/authenticated_emergency_alerts_screen.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:efrps_mobile/features/patient/presentation/authenticated_incident_log_screen.dart';

import 'authenticated_records_widget_test.dart'
    show pumpSignedIn, seedActiveLink, useTallSurface;
import 'support/fake_caretaker_link_service.dart';
import 'support/fake_emergency_alert_service.dart';
import 'support/fake_patient_record_service.dart';

EmergencyAlert _sampleAlert({
  String id = 'fall_help_1',
  String linkId = 'rel_1',
}) {
  return EmergencyAlert(
    alertId: id,
    fallDocumentId: id,
    patientId: 'patient-1',
    caretakerId: 'caretaker-1',
    linkId: linkId,
    resolutionStatus: FallConfirmationStatus.emergencyUserRequested,
    resolutionAction: FallConfirmationAction.callForHelp,
    clinicalResolvedAt: DateTime(2026, 3, 2, 10, 0, 5, 995),
    clinicalResolvedAtText: '2026-03-02T10:00:05.995000',
    createdAt: DateTime.utc(2026, 10, 15, 16),
    createdAtText: '2026-10-15T16:00:00.000000Z',
  );
}

void main() {
  setUp(() {
    debugEmergencyAlertInboxEnabledOverride = true;
  });
  tearDown(() {
    debugEmergencyAlertInboxEnabledOverride = null;
  });

  testWidgets('feature-off hides Emergency alerts entry', (tester) async {
    debugEmergencyAlertInboxEnabledOverride = false;
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);
    final alerts = FakeEmergencyAlertService();
    addTearDown(alerts.dispose);

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      displayName: 'Care Caretaker',
      links: links,
      emergencyAlertService: alerts,
    );
    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();

    expect(find.text('Emergency alerts'), findsNothing);
    expect(alerts.watchCalls, isEmpty);
  });

  testWidgets('missing dependency hides entry; no mock or sample alerts', (
    tester,
  ) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      displayName: 'Care Caretaker',
      links: links,
      // Flag on, service omitted — must not fall back to mocks/sample data.
    );
    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    expect(find.text('Emergency alerts'), findsNothing);
    expect(find.text('Help requested'), findsNothing);
    expect(find.textContaining('sample'), findsNothing);
  });

  testWidgets('cache observation stays confirming; confirmed empty distinct', (
    tester,
  ) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);
    final alerts = FakeEmergencyAlertService();
    addTearDown(alerts.dispose);

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      displayName: 'Care Caretaker',
      links: links,
      emergencyAlertService: alerts,
    );
    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emergency alerts'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Confirming emergency alerts'), findsOneWidget);
    expect(find.text('Help requested'), findsNothing);
    expect(find.text('Open incident details ›'), findsNothing);

    alerts.emit(
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      linkId: 'rel_1',
      observation: EmergencyAlertListObservation(
        alerts: [_sampleAlert()],
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Confirming emergency alerts'), findsOneWidget);
    expect(find.text('Help requested'), findsNothing);
    expect(find.text('Open incident details ›'), findsNothing);

    alerts.emit(
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      linkId: 'rel_1',
      observation: const EmergencyAlertListObservation(
        alerts: [],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('No alerts in the latest 20'), findsOneWidget);
    expect(find.text('Help requested'), findsNothing);
  });

  testWidgets('populated list, malformed error, and same-patient relink', (
    tester,
  ) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);
    final alerts = FakeEmergencyAlertService();
    addTearDown(alerts.dispose);

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      displayName: 'Care Caretaker',
      links: links,
      emergencyAlertService: alerts,
    );
    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emergency alerts'));
    await tester.pumpAndSettle();

    alerts.emit(
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      linkId: 'rel_1',
      observation: EmergencyAlertListObservation(
        alerts: [_sampleAlert()],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Help requested'), findsOneWidget);
    expect(find.text('Open incident details ›'), findsOneWidget);
    expect(alerts.watchCalls, hasLength(1));

    alerts.emit(
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      linkId: 'rel_1',
      observation: const EmergencyAlertListObservation(
        alerts: [],
        isFromCache: false,
        hasPendingWrites: false,
        parseError: EmergencyAlertException(
          EmergencyAlertFailureCode.malformedAlert,
          'bad alert',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('malformed'), findsOneWidget);
    expect(find.text('Help requested'), findsNothing);
    expect(find.textContaining('No alerts in the latest 20'), findsNothing);

    // Relink same patient under a new link id — old alerts must not show.
    await tester.tap(find.text('‹  Linked patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();

    links.relationships['rel_1'] = const AuthenticatedRelationship(
      linkId: 'rel_1',
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      sourceLinkRequestId: 'lr_1',
      status: RelationshipStatus.ended,
      patientDisplayName: 'Pat Patient',
      caretakerDisplayName: 'Care Caretaker',
    );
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
    links.emitRelationshipsNow('caretaker-1');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emergency alerts'));
    await tester.pumpAndSettle();

    expect(find.text('Help requested'), findsNothing);
    expect(find.textContaining('Confirming emergency alerts'), findsOneWidget);
    expect(alerts.watchCalls.last['linkId'], 'rel_2');
  });

  testWidgets('open detail stays pinned after access revocation', (
    tester,
  ) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);
    final alerts = FakeEmergencyAlertService();
    addTearDown(alerts.dispose);
    final records = FakePatientRecordService();
    records.emitFallDoc(
      'patient-1',
      'fall_help_1',
      PatientRecordDocumentObservation(
        value: fakeFall(
          patientId: 'patient-1',
          documentId: 'fall_help_1',
          namespace: 'ns:1',
          startedAt: '2026-03-02T10:00:00',
        ),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );

    await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      displayName: 'Care Caretaker',
      links: links,
      records: records,
      emergencyAlertService: alerts,
    );
    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emergency alerts'));
    await tester.pumpAndSettle();

    alerts.emit(
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      linkId: 'rel_1',
      observation: EmergencyAlertListObservation(
        alerts: [_sampleAlert()],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open incident details ›'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticatedIncidentDetailScreen), findsOneWidget);

    // Same patient, new relationship grant — old detail must not adopt it.
    links.relationships['rel_1'] = const AuthenticatedRelationship(
      linkId: 'rel_1',
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      sourceLinkRequestId: 'lr_1',
      status: RelationshipStatus.ended,
      patientDisplayName: 'Pat Patient',
      caretakerDisplayName: 'Care Caretaker',
    );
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
    links.emitRelationshipsNow('caretaker-1');
    links.emitStateNow('patient-1');
    await tester.pumpAndSettle();

    expect(
      find.textContaining('pinned to a prior link context'),
      findsOneWidget,
    );
  });

  testWidgets(
    'stale tile callback cannot open old fall under new patient/link context',
    (tester) async {
      await useTallSurface(tester);
      final links = FakeCaretakerLinkService();
      seedActiveLink(links);
      final alerts = FakeEmergencyAlertService();
      addTearDown(alerts.dispose);
      final records = FakePatientRecordService();
      records.emitFallDoc(
        'patient-1',
        'fall_help_1',
        PatientRecordDocumentObservation(
          value: fakeFall(
            patientId: 'patient-1',
            documentId: 'fall_help_1',
            namespace: 'ns:1',
            startedAt: '2026-03-02T10:00:00',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      records.emitFallDoc(
        'patient-1',
        'fall_new_1',
        PatientRecordDocumentObservation(
          value: fakeFall(
            patientId: 'patient-1',
            documentId: 'fall_new_1',
            namespace: 'ns:2',
            startedAt: '2026-03-02T11:00:00',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );

      await pumpSignedIn(
        tester: tester,
        role: AccountRole.caretaker,
        uid: 'caretaker-1',
        email: 'caretaker@example.com',
        displayName: 'Care Caretaker',
        links: links,
        records: records,
        emergencyAlertService: alerts,
      );
      await tester.tap(find.text('Pat Patient'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Emergency alerts'));
      await tester.pumpAndSettle();

      final oldAlert = _sampleAlert();
      alerts.emit(
        patientId: 'patient-1',
        caretakerId: 'caretaker-1',
        linkId: 'rel_1',
        observation: EmergencyAlertListObservation(
          alerts: [oldAlert],
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Help requested'), findsOneWidget);

      final state = tester.state(
        find.byType(AuthenticatedEmergencyAlertsScreen),
      );
      // Capture the old tile open path before the relationship changes.
      void Function() staleOpen = () =>
          (state as dynamic).openDetailForTest(oldAlert);

      // Same patient, new link — confirmed results replace the old page.
      links.relationships['rel_1'] = const AuthenticatedRelationship(
        linkId: 'rel_1',
        patientId: 'patient-1',
        caretakerId: 'caretaker-1',
        sourceLinkRequestId: 'lr_1',
        status: RelationshipStatus.ended,
        patientDisplayName: 'Pat Patient',
        caretakerDisplayName: 'Care Caretaker',
      );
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
      links.emitRelationshipsNow('caretaker-1');
      links.emitStateNow('patient-1');
      await tester.pumpAndSettle();

      final newAlert = _sampleAlert(id: 'fall_new_1', linkId: 'rel_2');
      alerts.emit(
        patientId: 'patient-1',
        caretakerId: 'caretaker-1',
        linkId: 'rel_2',
        observation: EmergencyAlertListObservation(
          alerts: [newAlert],
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Open incident details ›'), findsOneWidget);

      staleOpen();
      await tester.pumpAndSettle();
      // Old fall must not open under the new relationship grant.
      expect(find.byType(AuthenticatedIncidentDetailScreen), findsNothing);

      // Valid current tile still opens, pinned to the new link.
      await tester.tap(find.text('Open incident details ›'));
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticatedIncidentDetailScreen), findsOneWidget);
      final detail = tester.widget<AuthenticatedIncidentDetailScreen>(
        find.byType(AuthenticatedIncidentDetailScreen),
      );
      expect(detail.documentId, 'fall_new_1');
      expect(detail.requiredLinkId, 'rel_2');
      expect(detail.requiredPatientId, 'patient-1');
    },
  );

  testWidgets('account switch clears inbox watches', (tester) async {
    await useTallSurface(tester);
    final links = FakeCaretakerLinkService();
    seedActiveLink(links);
    final alerts = FakeEmergencyAlertService();
    addTearDown(alerts.dispose);

    final harness = await pumpSignedIn(
      tester: tester,
      role: AccountRole.caretaker,
      uid: 'caretaker-1',
      email: 'caretaker@example.com',
      displayName: 'Care Caretaker',
      links: links,
      emergencyAlertService: alerts,
    );
    await tester.tap(find.text('Pat Patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emergency alerts'));
    await tester.pumpAndSettle();
    final watchesBeforeSignOut = alerts.watchCalls.length;
    expect(watchesBeforeSignOut, greaterThan(0));

    await harness.auth.signOut();
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticatedEmergencyAlertsScreen), findsNothing);

    // Late emission after sign-out must not resurrect content.
    alerts.emit(
      patientId: 'patient-1',
      caretakerId: 'caretaker-1',
      linkId: 'rel_1',
      observation: EmergencyAlertListObservation(
        alerts: [_sampleAlert()],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Help requested'), findsNothing);
  });
}
