import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_models.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_observation.dart';
import 'package:efrps_mobile/core/links/development_link_demo.dart';
import 'package:efrps_mobile/core/session/app_session_scope.dart';
import 'package:efrps_mobile/core/session/emergency_contact_workflow_controller.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_profile_screen.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/fake_emergency_contact_service.dart';
import 'support/test_efrps_app.dart';

AccountProfile seedPatient({
  required String uid,
  required String email,
  String displayName = 'Alex Patient',
}) {
  return AccountProfile(
    uid: uid,
    displayName: displayName,
    email: email,
    role: AccountRole.patient,
    status: AccountStatus.active,
    createdAt: DateTime.utc(2026, 9, 26),
    updatedAt: DateTime.utc(2026, 9, 26),
  );
}

Future<TestEfrpsHarness> pumpSignedInPatient(
  WidgetTester tester, {
  FakeAuthService? auth,
  FakeAccountProfileService? profiles,
  FakeEmergencyContactService? contacts,
  String email = 'patient@example.com',
  String displayName = 'Alex Patient',
}) async {
  final authService = auth ?? FakeAuthService();
  final profileService = profiles ?? FakeAccountProfileService();
  final contactService = contacts ?? FakeEmergencyContactService();
  profileService.profiles['uid-signed-in'] = seedPatient(
    uid: 'uid-signed-in',
    email: email,
    displayName: displayName,
  );
  final harness = await pumpTestEfrpsApp(
    tester,
    auth: authService,
    profiles: profileService,
    contacts: contactService,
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
  expect(harness.accountSession.state, isA<AccountSessionReady>());
  return harness;
}

Future<void> openAuthenticatedProfile(WidgetTester tester) async {
  await tester.tap(find.text('Profile'));
  await tester.pumpAndSettle();
  expect(find.byType(PatientProfileScreen), findsOneWidget);
}

Finder contactNameField() =>
    find.widgetWithText(TextFormField, 'Enter contact full name');
Finder contactNumberField() =>
    find.widgetWithText(TextFormField, 'Enter contact number');

void main() {
  testWidgets('loading confirmed empty populated cached and error states', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final contacts = FakeEmergencyContactService();
    final harness = await pumpSignedInPatient(tester, contacts: contacts);
    await openAuthenticatedProfile(tester);

    expect(find.text('No emergency contacts yet.'), findsOneWidget);
    expect(find.text('Add emergency contact'), findsOneWidget);

    contacts.contactsByUid['uid-signed-in'] = [
      const EmergencyContact(
        contactId: 'c1',
        patientId: 'uid-signed-in',
        fullName: 'Sam Contact',
        contactNumber: '555-0100',
      ),
    ];
    contacts.emitObservation(
      'uid-signed-in',
      EmergencyContactListObservation(
        contacts: List.unmodifiable(contacts.contactsByUid['uid-signed-in']!),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sam Contact'), findsOneWidget);
    expect(find.text('555-0100'), findsOneWidget);

    contacts.emitObservation(
      'uid-signed-in',
      const EmergencyContactListObservation(
        contacts: [],
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('still syncing').evaluate().isNotEmpty ||
          find
              .textContaining('Waiting for a server-confirmed')
              .evaluate()
              .isNotEmpty,
      isTrue,
    );
    expect(find.text('No emergency contacts yet.'), findsNothing);

    contacts.emitError(
      'uid-signed-in',
      const EmergencyContactException(
        EmergencyContactFailureCode.permissionDenied,
        'Emergency contact access was denied.',
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Emergency contact access was denied.').evaluate().isNotEmpty ||
          find.text('Could not load emergency contacts.').evaluate().isNotEmpty,
      isTrue,
    );
    expect(find.text('Retry contacts'), findsOneWidget);

    final scope = AppSessionScope.of(
      tester.element(find.byType(PatientProfileScreen)),
    );
    expect(scope.emergencyContactWorkflow, isNotNull);
    expect(harness.contacts, same(contacts));
  });

  testWidgets('add edit remove success failure validation and cancel', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final contacts = FakeEmergencyContactService();
    await pumpSignedInPatient(tester, contacts: contacts);
    await openAuthenticatedProfile(tester);

    await tester.tap(find.text('Add emergency contact'));
    await tester.pumpAndSettle();
    expect(contacts.allocateCount, 1);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(contacts.createCount, 0);
    expect(find.byType(EmergencyContactEditorScreen), findsNothing);

    await tester.tap(find.text('Add emergency contact'));
    await tester.pumpAndSettle();
    final allocatedId = contacts.lastAllocatedContactId;
    expect(allocatedId, isNotNull);

    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    expect(find.text('Contact full name is required.'), findsOneWidget);
    expect(contacts.createCount, 0);

    await tester.enterText(contactNameField(), 'Sam Contact');
    await tester.enterText(contactNumberField(), '123');
    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    expect(find.textContaining('7 to 15 digits'), findsOneWidget);

    contacts.failNextCreate = true;
    await tester.enterText(contactNumberField(), '555-0100');
    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    expect(find.textContaining('unavailable'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(contactNameField()).controller?.text,
      'Sam Contact',
    );
    expect(contacts.createCount, 1);
    expect(contacts.lastCreatedContactId, allocatedId);

    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    expect(find.text('Emergency contact saved.'), findsOneWidget);
    expect(contacts.createCount, 2);
    expect(contacts.lastCreatedContactId, allocatedId);
    expect(find.text('Sam Contact'), findsOneWidget);

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(contactNameField(), 'Sam Updated');
    await tester.enterText(contactNumberField(), '555-0199');
    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    expect(find.text('Emergency contact updated.'), findsOneWidget);
    expect(find.text('Sam Updated'), findsOneWidget);

    contacts.failNextRemove = true;
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Remove'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('unavailable'), findsOneWidget);
    expect(find.text('Sam Updated'), findsOneWidget);

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Cancel'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Contact left unchanged.'), findsOneWidget);
    expect(contacts.removeCount, 1);

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Remove'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Emergency contact removed.'), findsOneWidget);
    expect(find.text('No emergency contacts yet.'), findsOneWidget);
  });

  testWidgets('duplicate-submit prevention and stable-id create retry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final contacts = FakeEmergencyContactService()
      ..createDelay = const Duration(milliseconds: 80)
      ..pendingWriteOnCreate = true;
    await pumpSignedInPatient(tester, contacts: contacts);
    await openAuthenticatedProfile(tester);

    await tester.tap(find.text('Add emergency contact'));
    await tester.pumpAndSettle();
    final id = contacts.lastAllocatedContactId;
    await tester.enterText(contactNameField(), 'Sam Contact');
    await tester.enterText(contactNumberField(), '555-0100');
    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);
    await tester.tap(find.text('Saving…'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    expect(contacts.createCount, 1);
    expect(contacts.lastCreatedContactId, id);
    expect(find.text('Emergency contact saved.'), findsOneWidget);
  });

  testWidgets('no false success before server-confirmed acknowledgement', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final contacts = FakeEmergencyContactService()
      ..pendingWriteOnCreate = true
      ..autoConfirmPendingWrites = false;
    final harness = await pumpSignedInPatient(tester, contacts: contacts);
    await openAuthenticatedProfile(tester);

    final scope = AppSessionScope.of(
      tester.element(find.byType(PatientProfileScreen)),
    );
    final workflow = scope.emergencyContactWorkflow;
    final identity =
        (harness.accountSession.state as AccountSessionReady).identity;

    final future = workflow.createContact(
      identity: identity,
      fullName: 'Sam',
      contactNumber: '5550100',
    );
    await tester.pump();
    expect(
      workflow.mutationPhase,
      isNot(EmergencyContactMutationPhase.succeeded),
    );
    expect(workflow.isMutationInFlight, isTrue);

    contacts.emitObservation(
      identity.uid,
      EmergencyContactListObservation(
        contacts: List.unmodifiable(contacts.contactsByUid[identity.uid]!),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await future;
    await tester.pumpAndSettle();
    expect(workflow.mutationPhase, EmergencyContactMutationPhase.succeeded);
  });

  testWidgets('sign-out clears contacts and ignores delayed results', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final contacts = FakeEmergencyContactService()
      ..createDelay = const Duration(milliseconds: 100);
    final harness = await pumpSignedInPatient(tester, contacts: contacts);
    await openAuthenticatedProfile(tester);

    await tester.tap(find.text('Add emergency contact'));
    await tester.pumpAndSettle();
    await tester.enterText(contactNameField(), 'Late Contact');
    await tester.enterText(contactNumberField(), '555-0100');
    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pump();

    await harness.authSession.signOut();
    await tester.pumpAndSettle();
    expect(harness.accountSession.state, isA<AccountSessionSignedOut>());
    expect(find.byType(PatientProfileScreen), findsNothing);

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.text('Emergency contact saved.'), findsNothing);

    // Write may still have reached the double; UI must not show old success.
    expect(contacts.createCount, lessThanOrEqualTo(1));
  });

  testWidgets('unverified session cannot start contact mutations', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService();
    final contacts = FakeEmergencyContactService();
    final harness = await pumpSignedInPatient(
      tester,
      profiles: profiles,
      contacts: contacts,
    );
    await openAuthenticatedProfile(tester);

    profiles.emitObservation(
      'uid-signed-in',
      AccountProfileObservation.present(
        profile: profiles.profiles['uid-signed-in']!,
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      harness.accountSession.state,
      isA<AccountSessionProfileUnverified>(),
    );

    final scope = AppSessionScope.of(tester.element(find.byType(MaterialApp)));
    expect(scope.emergencyContactWorkflow.canMutate, isFalse);

    expect(find.byType(PatientProfileScreen), findsOneWidget);
    expect(find.textContaining('Contact changes are paused'), findsOneWidget);
    final addButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Add emergency contact'),
    );
    expect(addButton.onPressed, isNull);
  });

  testWidgets('demo isolation and display-name behavior unchanged', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final contacts = FakeEmergencyContactService();
    contacts.contactsByUid['uid-signed-in'] = [
      const EmergencyContact(
        contactId: 'cloud-1',
        patientId: 'uid-signed-in',
        fullName: 'Cloud Contact',
        contactNumber: '555-0100',
      ),
    ];
    await pumpSignedInPatient(tester, contacts: contacts);
    await openAuthenticatedProfile(tester);
    contacts.emitObservation(
      'uid-signed-in',
      EmergencyContactListObservation(
        contacts: List.unmodifiable(contacts.contactsByUid['uid-signed-in']!),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cloud Contact'), findsOneWidget);
    expect(
      DevelopmentPatientProfile.maybeOf(
        tester.element(find.byType(PatientProfileScreen)),
      ),
      isNull,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your full name'),
      'Alex Renamed',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pumpAndSettle();
    expect(find.text('Profile saved.'), findsOneWidget);
    expect(find.text('Cloud Contact'), findsOneWidget);
  });

  testWidgets('authenticated contacts fit narrow viewport with enlarged text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() async => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final contacts = FakeEmergencyContactService();
    contacts.contactsByUid['uid-signed-in'] = [
      const EmergencyContact(
        contactId: 'c1',
        patientId: 'uid-signed-in',
        fullName: 'Sam Contact',
        contactNumber: '555-0100',
      ),
    ];
    await pumpSignedInPatient(tester, contacts: contacts);
    await openAuthenticatedProfile(tester);
    contacts.emitObservation(
      'uid-signed-in',
      EmergencyContactListObservation(
        contacts: List.unmodifiable(contacts.contactsByUid['uid-signed-in']!),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Sam Contact'), findsOneWidget);
  });
}
