import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_service.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_service.dart';

import 'fake_account_profile_service.dart';
import 'fake_auth_service.dart';
import 'fake_caretaker_directory_service.dart';
import 'fake_caretaker_link_service.dart';
import 'fake_emergency_contact_service.dart';
import 'fake_patient_record_service.dart';

/// Builds an [EfrpsApp] with controllable auth/profile doubles.
class TestEfrpsHarness {
  TestEfrpsHarness({
    this.enableDevelopmentPreviews = true,
    this.showLocalTestEnvironmentBanner = false,
    FakeAuthService? auth,
    FakeAccountProfileService? profiles,
    FakeEmergencyContactService? contacts,
    FakeCaretakerDirectoryService? directory,
    FakeCaretakerLinkService? links,
    FakePatientRecordService? records,
    this.fallResponseService,
    this.emergencyAlertService,
  }) : auth = auth ?? FakeAuthService(),
       profiles = profiles ?? FakeAccountProfileService(),
       contacts = contacts ?? FakeEmergencyContactService(),
       directory = directory ?? FakeCaretakerDirectoryService(),
       links = links ?? FakeCaretakerLinkService(),
       records = records ?? FakePatientRecordService() {
    authSession = AuthSessionController(authService: this.auth);
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: this.profiles,
    );
  }

  final bool enableDevelopmentPreviews;
  final bool showLocalTestEnvironmentBanner;
  final FakeAuthService auth;
  final FakeAccountProfileService profiles;
  final FakeEmergencyContactService contacts;
  final FakeCaretakerDirectoryService directory;
  final FakeCaretakerLinkService links;
  final FakePatientRecordService records;
  final FallResponseService? fallResponseService;
  final EmergencyAlertService? emergencyAlertService;
  late final AuthSessionController authSession;
  late final AccountSessionController accountSession;

  Widget createApp() {
    return EfrpsApp(
      authSession: authSession,
      accountSession: accountSession,
      profileService: profiles,
      emergencyContactService: contacts,
      caretakerDirectoryService: directory,
      caretakerLinkService: links,
      patientRecordService: records,
      fallResponseService: fallResponseService,
      emergencyAlertService: emergencyAlertService,
      enableDevelopmentPreviews: enableDevelopmentPreviews,
      showLocalTestEnvironmentBanner: showLocalTestEnvironmentBanner,
    );
  }

  Future<void> dispose() async {
    accountSession.dispose();
    authSession.dispose();
    await profiles.dispose();
    await contacts.dispose();
    await records.dispose();
    await auth.dispose();
  }
}

Future<TestEfrpsHarness> pumpTestEfrpsApp(
  WidgetTester tester, {
  bool enableDevelopmentPreviews = true,
  bool showLocalTestEnvironmentBanner = false,
  FakeAuthService? auth,
  FakeAccountProfileService? profiles,
  FakeEmergencyContactService? contacts,
  FakeCaretakerDirectoryService? directory,
  FakeCaretakerLinkService? links,
  FakePatientRecordService? records,
  FallResponseService? fallResponseService,
  EmergencyAlertService? emergencyAlertService,
}) async {
  final harness = TestEfrpsHarness(
    enableDevelopmentPreviews: enableDevelopmentPreviews,
    showLocalTestEnvironmentBanner: showLocalTestEnvironmentBanner,
    auth: auth,
    profiles: profiles,
    contacts: contacts,
    directory: directory,
    links: links,
    records: records,
    fallResponseService: fallResponseService,
    emergencyAlertService: emergencyAlertService,
  );
  addTearDown(harness.dispose);
  await tester.pumpWidget(harness.createApp());
  // FakeAuthService emits the initial auth event on a microtask.
  await tester.pump();
  await tester.pump();
  return harness;
}
