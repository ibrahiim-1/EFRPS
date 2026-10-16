import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/patient_records/records_access_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/push_installation_store.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_notification_navigation.dart';
import 'package:efrps_mobile/core/push/push_notification_payload.dart';
import 'package:efrps_mobile/core/push/push_registration_backend.dart';
import 'package:efrps_mobile/core/session/app_session_scope.dart';
import 'package:efrps_mobile/core/session/display_name_update_workflow_controller.dart';
import 'package:efrps_mobile/core/session/emergency_contact_workflow_controller.dart';
import 'package:efrps_mobile/core/session/link_workflow_controller.dart';
import 'package:efrps_mobile/core/session/registration_workflow_controller.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/fake_caretaker_directory_service.dart';
import 'support/fake_caretaker_link_service.dart';
import 'support/fake_emergency_alert_service.dart';
import 'support/fake_emergency_contact_service.dart';
import 'support/fake_patient_record_service.dart';

void main() {
  tearDown(() {
    debugEmergencyAlertPushEnabledOverride = null;
    debugEmergencyAlertPushEnvironmentOverride = null;
    debugEmergencyAlertPushForceAndroidOverride = null;
  });

  testWidgets('open waits for session then denies mismatched caretaker alert', (
    tester,
  ) async {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'demo-efrps-accounts';
    debugEmergencyAlertPushForceAndroidOverride = true;

    final auth = FakeAuthService(deferInitialEvent: true);
    final profiles = FakeAccountProfileService();
    profiles.profiles['care_1'] = const AccountProfile(
      uid: 'care_1',
      email: 'care_1@example.com',
      displayName: 'Care',
      role: AccountRole.caretaker,
      status: AccountStatus.active,
    );
    final authSession = AuthSessionController(authService: auth);
    final accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
    final links = FakeCaretakerLinkService();
    final directory = FakeCaretakerDirectoryService();
    final linkWorkflow = LinkWorkflowController(
      accountSession: accountSession,
      linkService: links,
      directoryService: directory,
    );
    final recordsAccess = RecordsAccessController(
      accountSession: accountSession,
      linkWorkflow: linkWorkflow,
      linkService: links,
    );
    final alerts = FakeEmergencyAlertService();
    final messaging = FakePushMessagingAdapter();
    final push = EmergencyAlertPushController(
      accountSession: accountSession,
      messaging: messaging,
      registrationBackend: FakePushRegistrationBackend(),
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: const Scaffold(body: Text('home')),
      ),
    );

    final navigator = PushNotificationNavigator(
      accountSession: accountSession,
      recordsAccess: recordsAccess,
      alertService: alerts,
      pushController: push,
      navigatorKey: navKey,
      accessTimeout: const Duration(milliseconds: 100),
    );
    final payload = EmergencyAlertPushPayload(
      pushDispatchId: 'ab' * 32,
      linkId: 'rel_1',
      fallDocumentId: 'fall_1',
    );

    expect(
      await navigator.openAuthorized(payload),
      PushNavigationOutcome.waitingForSession,
    );

    auth.emitInitial(
      const AuthenticatedIdentity(uid: 'care_1', email: 'care_1@example.com'),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    alerts.seedFetch(
      linkId: 'rel_1',
      fallDocumentId: 'fall_1',
      alert: EmergencyAlert(
        alertId: 'fall_1',
        fallDocumentId: 'fall_1',
        patientId: 'patient_1',
        caretakerId: 'other_care',
        linkId: 'rel_1',
        resolutionStatus: FallConfirmationStatus.emergencyUserRequested,
        resolutionAction: FallConfirmationAction.callForHelp,
        clinicalResolvedAt: DateTime(2026, 3, 2, 10),
        clinicalResolvedAtText: '2026-03-02T10:00:05.995000',
        createdAt: DateTime.utc(2026, 10, 16, 12),
        createdAtText: '2026-10-16T12:00:00.000000Z',
      ),
    );

    expect(
      await navigator.openAuthorized(payload),
      PushNavigationOutcome.denied,
    );
    expect(alerts.fetchCalls, isNotEmpty);

    // Cached alert must not authorize open.
    alerts.seedFetch(
      linkId: 'rel_1',
      fallDocumentId: 'fall_ok',
      alert: EmergencyAlert(
        alertId: 'fall_ok',
        fallDocumentId: 'fall_ok',
        patientId: 'patient_1',
        caretakerId: 'care_1',
        linkId: 'rel_1',
        resolutionStatus: FallConfirmationStatus.emergencyUserRequested,
        resolutionAction: FallConfirmationAction.callForHelp,
        clinicalResolvedAt: DateTime(2026, 3, 2, 10),
        clinicalResolvedAtText: '2026-03-02T10:00:05.995000',
        createdAt: DateTime.utc(2026, 10, 16, 12),
        createdAtText: '2026-10-16T12:00:00.000000Z',
      ),
      isFromCache: true,
    );
    expect(
      await navigator.openAuthorized(
        EmergencyAlertPushPayload(
          pushDispatchId: 'cd' * 32,
          linkId: 'rel_1',
          fallDocumentId: 'fall_ok',
        ),
      ),
      PushNavigationOutcome.waitingForSession,
    );

    push.dispose();
    await messaging.dispose();
    recordsAccess.dispose();
    linkWorkflow.dispose();
    accountSession.dispose();
    authSession.dispose();
  });

  testWidgets('direct fetch opens an alert outside the latest-20 inbox', (
    tester,
  ) async {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'demo-efrps-accounts';
    debugEmergencyAlertPushForceAndroidOverride = true;

    final harness = await _caretakerHarness(tester);
    harness.links.relationships['rel_1'] = const AuthenticatedRelationship(
      linkId: 'rel_1',
      patientId: 'patient_1',
      caretakerId: 'care_1',
      sourceLinkRequestId: 'lr_1',
      status: RelationshipStatus.active,
      patientDisplayName: 'Pat',
      caretakerDisplayName: 'Care',
    );
    harness.links.states['patient_1'] = const PatientLinkState(
      patientId: 'patient_1',
      phase: PatientLinkPhase.linked,
      activeLinkId: 'rel_1',
      activeCaretakerId: 'care_1',
    );
    harness.auth.emitInitial(
      const AuthenticatedIdentity(uid: 'care_1', email: 'care_1@example.com'),
    );
    await tester.pump();
    await tester.pump();

    harness.alerts.seedFetch(
      linkId: 'rel_1',
      fallDocumentId: 'fall_old',
      alert: _alert(
        fallDocumentId: 'fall_old',
        caretakerId: 'care_1',
        linkId: 'rel_1',
      ),
    );

    final opened = harness.navigator.openAuthorized(
      EmergencyAlertPushPayload(
        pushDispatchId: 'ab' * 32,
        linkId: 'rel_1',
        fallDocumentId: 'fall_old',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();

    expect(find.text('‹  Emergency alert'), findsOneWidget);
    expect(harness.alerts.watchCalls, isEmpty);
    expect(harness.alerts.fetchCalls, isNotEmpty);
    harness.navKey.currentState!.pop();
    await tester.pump();
    expect(await opened, PushNavigationOutcome.opened);

    await harness.dispose();
  });

  testWidgets('latest-20 membership alone does not authorize a tap', (
    tester,
  ) async {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'demo-efrps-accounts';
    debugEmergencyAlertPushForceAndroidOverride = true;

    final harness = await _caretakerHarness(tester);
    harness.auth.emitInitial(
      const AuthenticatedIdentity(uid: 'care_1', email: 'care_1@example.com'),
    );
    await tester.pump();
    await tester.pump();

    expect(
      await harness.navigator.openAuthorized(
        EmergencyAlertPushPayload(
          pushDispatchId: 'ef' * 32,
          linkId: 'rel_1',
          fallDocumentId: 'fall_listed_only',
        ),
      ),
      PushNavigationOutcome.denied,
    );
    expect(harness.alerts.fetchCalls, isNotEmpty);
    expect(harness.alerts.watchCalls, isEmpty);
    expect(find.text('‹  Emergency alert'), findsNothing);

    await harness.dispose();
  });

  testWidgets('denied tap restores the previously selected patient', (
    tester,
  ) async {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'demo-efrps-accounts';
    debugEmergencyAlertPushForceAndroidOverride = true;

    final harness = await _caretakerHarness(tester);
    harness.links.relationships['rel_1'] = const AuthenticatedRelationship(
      linkId: 'rel_1',
      patientId: 'patient_1',
      caretakerId: 'care_1',
      sourceLinkRequestId: 'lr_1',
      status: RelationshipStatus.active,
      patientDisplayName: 'Pat',
      caretakerDisplayName: 'Care',
    );
    harness.links.states['patient_1'] = const PatientLinkState(
      patientId: 'patient_1',
      phase: PatientLinkPhase.linked,
      activeLinkId: 'rel_1',
      activeCaretakerId: 'care_1',
    );
    harness.auth.emitInitial(
      const AuthenticatedIdentity(uid: 'care_1', email: 'care_1@example.com'),
    );
    await tester.pump();
    await tester.pump();
    harness.recordsAccess.selectLinkedPatient(
      patientId: 'patient_1',
      patientDisplayName: 'Pat',
    );
    await tester.pump();
    expect(harness.recordsAccess.selectedPatientId, 'patient_1');

    harness.alerts.seedFetch(
      linkId: 'rel_2',
      fallDocumentId: 'fall_other',
      alert: _alert(
        fallDocumentId: 'fall_other',
        caretakerId: 'care_1',
        linkId: 'rel_2',
        patientId: 'patient_2',
      ),
    );
    expect(
      await harness.navigator.openAuthorized(
        EmergencyAlertPushPayload(
          pushDispatchId: '12' * 32,
          linkId: 'rel_2',
          fallDocumentId: 'fall_other',
        ),
      ),
      PushNavigationOutcome.denied,
    );
    expect(harness.recordsAccess.selectedPatientId, 'patient_1');
    expect(harness.alerts.watchCalls, isEmpty);

    await harness.dispose();
  });
}

EmergencyAlert _alert({
  required String fallDocumentId,
  required String caretakerId,
  required String linkId,
  String patientId = 'patient_1',
}) {
  return EmergencyAlert(
    alertId: fallDocumentId,
    fallDocumentId: fallDocumentId,
    patientId: patientId,
    caretakerId: caretakerId,
    linkId: linkId,
    resolutionStatus: FallConfirmationStatus.emergencyUserRequested,
    resolutionAction: FallConfirmationAction.callForHelp,
    clinicalResolvedAt: DateTime(2026, 3, 2, 10),
    clinicalResolvedAtText: '2026-03-02T10:00:05.995000',
    createdAt: DateTime.utc(2026, 10, 16, 12),
    createdAtText: '2026-10-16T12:00:00.000000Z',
  );
}

class _CaretakerHarness {
  _CaretakerHarness({
    required this.auth,
    required this.profiles,
    required this.links,
    required this.directory,
    required this.authSession,
    required this.accountSession,
    required this.linkWorkflow,
    required this.recordsAccess,
    required this.alerts,
    required this.messaging,
    required this.push,
    required this.navigator,
    required this.navKey,
    required this.registration,
    required this.displayNames,
    required this.contacts,
  });

  final FakeAuthService auth;
  final FakeAccountProfileService profiles;
  final FakeCaretakerLinkService links;
  final FakeCaretakerDirectoryService directory;
  final AuthSessionController authSession;
  final AccountSessionController accountSession;
  final LinkWorkflowController linkWorkflow;
  final RecordsAccessController recordsAccess;
  final FakeEmergencyAlertService alerts;
  final FakePushMessagingAdapter messaging;
  final EmergencyAlertPushController push;
  final PushNotificationNavigator navigator;
  final GlobalKey<NavigatorState> navKey;
  final RegistrationWorkflowController registration;
  final DisplayNameUpdateWorkflowController displayNames;
  final EmergencyContactWorkflowController contacts;

  Future<void> dispose() async {
    push.dispose();
    await messaging.dispose();
    recordsAccess.dispose();
    linkWorkflow.dispose();
    contacts.dispose();
    displayNames.dispose();
    registration.dispose();
    accountSession.dispose();
    authSession.dispose();
  }
}

Future<_CaretakerHarness> _caretakerHarness(WidgetTester tester) async {
  final auth = FakeAuthService(deferInitialEvent: true);
  final profiles = FakeAccountProfileService();
  profiles.profiles['care_1'] = const AccountProfile(
    uid: 'care_1',
    email: 'care_1@example.com',
    displayName: 'Care',
    role: AccountRole.caretaker,
    status: AccountStatus.active,
  );
  final authSession = AuthSessionController(authService: auth);
  final accountSession = AccountSessionController(
    authSession: authSession,
    profileService: profiles,
  );
  final links = FakeCaretakerLinkService();
  final directory = FakeCaretakerDirectoryService();
  final linkWorkflow = LinkWorkflowController(
    accountSession: accountSession,
    linkService: links,
    directoryService: directory,
  );
  final recordsAccess = RecordsAccessController(
    accountSession: accountSession,
    linkWorkflow: linkWorkflow,
    linkService: links,
  );
  final alerts = FakeEmergencyAlertService();
  final messaging = FakePushMessagingAdapter();
  final push = EmergencyAlertPushController(
    accountSession: accountSession,
    messaging: messaging,
    registrationBackend: FakePushRegistrationBackend(),
    installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
  );
  final contacts = FakeEmergencyContactService();
  final records = FakePatientRecordService();
  final registration = RegistrationWorkflowController(
    authSession: authSession,
    accountSession: accountSession,
    profileService: profiles,
  );
  final displayNames = DisplayNameUpdateWorkflowController(
    accountSession: accountSession,
    profileService: profiles,
  );
  final contactWorkflow = EmergencyContactWorkflowController(
    accountSession: accountSession,
    contactService: contacts,
  );
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navKey,
      builder: (context, child) {
        return AppSessionScope(
          authSession: authSession,
          accountSession: accountSession,
          profileService: profiles,
          emergencyContactService: contacts,
          caretakerDirectoryService: directory,
          caretakerLinkService: links,
          patientRecordService: records,
          registrationWorkflow: registration,
          displayNameUpdateWorkflow: displayNames,
          emergencyContactWorkflow: contactWorkflow,
          linkWorkflow: linkWorkflow,
          recordsAccess: recordsAccess,
          rootNavigatorKey: navKey,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const Scaffold(body: Text('home')),
    ),
  );
  return _CaretakerHarness(
    auth: auth,
    profiles: profiles,
    links: links,
    directory: directory,
    authSession: authSession,
    accountSession: accountSession,
    linkWorkflow: linkWorkflow,
    recordsAccess: recordsAccess,
    alerts: alerts,
    messaging: messaging,
    push: push,
    navigator: PushNotificationNavigator(
      accountSession: accountSession,
      recordsAccess: recordsAccess,
      alertService: alerts,
      pushController: push,
      navigatorKey: navKey,
      accessTimeout: const Duration(seconds: 2),
    ),
    navKey: navKey,
    registration: registration,
    displayNames: displayNames,
    contacts: contactWorkflow,
  );
}
