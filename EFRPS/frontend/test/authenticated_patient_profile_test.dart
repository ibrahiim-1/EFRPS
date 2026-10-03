import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/links/development_link_demo.dart';
import 'package:efrps_mobile/core/session/app_session_scope.dart';
import 'package:efrps_mobile/core/session/display_name_update_workflow_controller.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_profile_screen.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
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
  String email = 'patient@example.com',
  String displayName = 'Alex Patient',
}) async {
  final authService = auth ?? FakeAuthService();
  final profileService = profiles ?? FakeAccountProfileService();
  profileService.profiles['uid-signed-in'] = seedPatient(
    uid: 'uid-signed-in',
    email: email,
    displayName: displayName,
  );
  final harness = await pumpTestEfrpsApp(
    tester,
    auth: authService,
    profiles: profileService,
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

Finder nameField() =>
    find.widgetWithText(TextFormField, 'Enter your full name');

Future<void> openAuthenticatedProfile(WidgetTester tester) async {
  await tester.tap(find.text('Profile'));
  await tester.pumpAndSettle();
  expect(find.byType(PatientProfileScreen), findsOneWidget);
}

void main() {
  testWidgets('authenticated Patient profile opens with name and email', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    await pumpSignedInPatient(tester);
    await openAuthenticatedProfile(tester);

    expect(find.text('patient@example.com'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(nameField()).controller?.text,
      'Alex Patient',
    );
    expect(
      find.textContaining('Emergency contacts are stored separately'),
      findsOneWidget,
    );
    expect(find.text('Add emergency contact'), findsOneWidget);
    expect(find.text('No emergency contacts yet.'), findsOneWidget);
    expect(find.textContaining('in-memory profile'), findsNothing);
    expect(
      DevelopmentPatientProfile.maybeOf(
        tester.element(find.byType(PatientProfileScreen)),
      ),
      isNull,
    );
  });

  testWidgets('validation cancel and duplicate-submit protection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()
      ..updateDelay = const Duration(milliseconds: 80);
    final harness = await pumpSignedInPatient(tester, profiles: profiles);
    await openAuthenticatedProfile(tester);

    await tester.enterText(nameField(), '   ');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pumpAndSettle();
    expect(find.text('Full name is required.'), findsOneWidget);
    expect(profiles.updateDisplayNameCount, 0);

    await tester.enterText(nameField(), 'Should Discard');
    await tester.pump();
    await tester.tap(
      find.widgetWithText(OutlinedButton, 'Cancel profile edits'),
    );
    await tester.pump();
    expect(
      tester.widget<TextFormField>(nameField()).controller?.text,
      'Alex Patient',
    );
    expect(find.text('Profile edits discarded.'), findsOneWidget);

    await tester.enterText(nameField(), 'Alex Updated');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);
    await tester.tap(find.text('Saving…'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(profiles.updateDisplayNameCount, 1);
    expect(harness.accountSession.currentProfile?.displayName, 'Alex Updated');
  });

  testWidgets('successful save updates confirmed profile and dashboard', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final harness = await pumpSignedInPatient(tester);
    await openAuthenticatedProfile(tester);

    await tester.enterText(nameField(), '  Riley Confirmed  ');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pumpAndSettle();

    expect(harness.profiles.updateDisplayNameCount, 1);
    expect(harness.profiles.lastUpdatedDisplayName, 'Riley Confirmed');
    expect(
      harness.accountSession.currentProfile?.displayName,
      'Riley Confirmed',
    );
    expect(harness.accountSession.currentProfile?.email, 'patient@example.com');
    expect(harness.accountSession.currentProfile?.role, AccountRole.patient);
    expect(harness.accountSession.currentProfile?.status, AccountStatus.active);
    expect(
      tester.widget<TextFormField>(nameField()).controller?.text,
      'Riley Confirmed',
    );

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Riley Confirmed'), findsWidgets);
  });

  testWidgets('pending observation then server confirmation succeeds', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()
      ..pendingWriteOnUpdate = true
      ..updateDelay = const Duration(milliseconds: 40);
    final harness = await pumpSignedInPatient(tester, profiles: profiles);
    final workflow = AppSessionScope.of(
      tester.element(find.byType(MaterialApp)),
    ).displayNameUpdateWorkflow;
    await openAuthenticatedProfile(tester);

    await tester.enterText(nameField(), 'Pending Then Ready');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);
    expect(workflow.isInFlight, isTrue);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(harness.accountSession.state, isA<AccountSessionReady>());
    expect(
      harness.accountSession.currentProfile?.displayName,
      'Pending Then Ready',
    );
    expect(workflow.phase, DisplayNameUpdatePhase.idle);
  });

  testWidgets('write failure does not claim success', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()..failNextUpdate = true;
    final harness = await pumpSignedInPatient(tester, profiles: profiles);
    await openAuthenticatedProfile(tester);

    await tester.enterText(nameField(), 'Will Fail');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();
    expect(find.text('Missing or insufficient permissions.'), findsOneWidget);
    expect(find.text('Profile saved.'), findsNothing);
    expect(harness.accountSession.currentProfile?.displayName, 'Alex Patient');
  });

  testWidgets('sign-out during save clears stale completion', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()
      ..updateDelay = const Duration(milliseconds: 120);
    final harness = await pumpSignedInPatient(tester, profiles: profiles);
    final scope = AppSessionScope.of(tester.element(find.byType(MaterialApp)));
    final workflow = scope.displayNameUpdateWorkflow;

    await openAuthenticatedProfile(tester);
    await tester.enterText(nameField(), 'Stale Name');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();

    await harness.authSession.signOut();
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(workflow.phase, DisplayNameUpdatePhase.idle);
    expect(workflow.hasSuccessResult, isFalse);
    expect(find.text('Profile saved.'), findsNothing);

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.text('Profile saved.'), findsNothing);
    expect(harness.accountSession.state, isA<AccountSessionSignedOut>());
  });

  testWidgets('account switch during save ignores stale result', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()
      ..updateDelay = const Duration(milliseconds: 100);
    profiles.profiles['uid-b'] = seedPatient(
      uid: 'uid-b',
      email: 'other@example.com',
      displayName: 'Other Patient',
    );
    final auth = FakeAuthService();
    final harness = await pumpSignedInPatient(
      tester,
      auth: auth,
      profiles: profiles,
    );

    await openAuthenticatedProfile(tester);
    await tester.enterText(nameField(), 'Should Not Apply');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();

    auth.restoreIdentity(
      const AuthenticatedIdentity(
        uid: 'uid-b',
        email: 'other@example.com',
        emailVerified: true,
        providerIds: ['password'],
      ),
    );
    await tester.pumpAndSettle();

    expect(harness.accountSession.currentIdentity?.uid, 'uid-b');
    expect(harness.accountSession.currentProfile?.displayName, 'Other Patient');
    expect(find.text('Profile saved.'), findsNothing);

    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    expect(harness.accountSession.currentProfile?.displayName, 'Other Patient');
  });

  testWidgets(
    'confirmed missing blocked failure or role change clears Patient Profile',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      final profiles = FakeAccountProfileService();
      await pumpSignedInPatient(tester, profiles: profiles);
      await openAuthenticatedProfile(tester);

      profiles.profiles.remove('uid-signed-in');
      profiles.emitObservation(
        'uid-signed-in',
        const AccountProfileObservation.missing(
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PatientProfileScreen), findsNothing);
      expect(find.text('Finish account setup'), findsOneWidget);

      profiles.profiles['uid-signed-in'] = seedPatient(
        uid: 'uid-signed-in',
        email: 'patient@example.com',
      );
      profiles.emitObservation(
        'uid-signed-in',
        AccountProfileObservation.present(
          profile: profiles.profiles['uid-signed-in']!,
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      await openAuthenticatedProfile(tester);

      profiles.emitObservation(
        'uid-signed-in',
        const AccountProfileObservation.malformed(
          parseError: AccountProfileException(
            AccountProfileFailureCode.malformedProfile,
            'Account profile is malformed.',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PatientProfileScreen), findsNothing);
      expect(find.text('Account profile unavailable'), findsOneWidget);

      profiles.emitObservation(
        'uid-signed-in',
        AccountProfileObservation.present(
          profile: seedPatient(
            uid: 'uid-signed-in',
            email: 'patient@example.com',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      await openAuthenticatedProfile(tester);

      profiles.emitError(
        'uid-signed-in',
        const AccountProfileException(
          AccountProfileFailureCode.networkFailure,
          'Network request failed.',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PatientProfileScreen), findsNothing);
      expect(find.text('Account connection problem'), findsOneWidget);

      profiles.emitObservation(
        'uid-signed-in',
        AccountProfileObservation.present(
          profile: seedPatient(
            uid: 'uid-signed-in',
            email: 'patient@example.com',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      await openAuthenticatedProfile(tester);

      final caretaker = AccountProfile(
        uid: 'uid-signed-in',
        displayName: 'Alex Patient',
        email: 'patient@example.com',
        role: AccountRole.caretaker,
        status: AccountStatus.active,
        createdAt: DateTime.utc(2026, 9, 26),
        updatedAt: DateTime.utc(2026, 9, 26),
      );
      profiles.profiles['uid-signed-in'] = caretaker;
      profiles.emitObservation(
        'uid-signed-in',
        AccountProfileObservation.present(
          profile: caretaker,
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PatientProfileScreen), findsNothing);
      expect(
        find.textContaining('not connected to this signed-in account yet'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'unrelated ProfileUnverified does not keep Patient dashboard actions',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      final profiles = FakeAccountProfileService();
      final harness = await pumpSignedInPatient(tester, profiles: profiles);
      expect(find.text('Profile'), findsOneWidget);

      profiles.emitObservation(
        'uid-signed-in',
        AccountProfileObservation.present(
          profile: profiles.profiles['uid-signed-in']!,
          isFromCache: true,
          hasPendingWrites: true,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        harness.accountSession.state,
        isA<AccountSessionProfileUnverified>(),
      );
      expect(find.text('Connecting'), findsOneWidget);
      expect(find.text('Checking your account session…'), findsOneWidget);
      // Stale Ready snapshot must not keep authorizing Profile entry.
      expect(find.text('Your dashboard'), findsNothing);
      expect(find.byType(PatientProfileScreen), findsNothing);
    },
  );

  testWidgets('leaving Profile during save does not restore the route', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()
      ..updateDelay = const Duration(milliseconds: 80)
      ..pendingWriteOnUpdate = true;
    final harness = await pumpSignedInPatient(tester, profiles: profiles);
    await openAuthenticatedProfile(tester);

    await tester.enterText(nameField(), 'Left During Save');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    expect(find.byType(PatientProfileScreen), findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(find.byType(PatientProfileScreen), findsNothing);
    expect(
      harness.accountSession.currentProfile?.displayName,
      'Left During Save',
    );
    expect(find.text('Left During Save'), findsWidgets);
  });

  testWidgets('demo profile contacts stay isolated from authenticated path', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    await pumpTestEfrpsApp(tester);
    await tester.tap(find.text('Development preview: Patient dashboard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();

    expect(find.textContaining('in-memory profile'), findsOneWidget);
    expect(find.text('Add emergency contact'), findsOneWidget);
    expect(
      find.textContaining('Emergency-contact persistence is not connected'),
      findsNothing,
    );
    expect(
      find.textContaining('Emergency contacts are stored separately'),
      findsNothing,
    );
  });

  testWidgets('authenticated profile fits narrow enlarged text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 900));
    addTearDown(() async => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpSignedInPatient(tester);
    await openAuthenticatedProfile(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Save profile'), findsOneWidget);
    expect(find.text('Add emergency contact'), findsOneWidget);
    expect(find.text('No emergency contacts yet.'), findsOneWidget);
  });
}
