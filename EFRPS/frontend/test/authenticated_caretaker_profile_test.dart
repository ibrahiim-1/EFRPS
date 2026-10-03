import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/session/app_session_scope.dart';
import 'package:efrps_mobile/core/session/display_name_update_workflow_controller.dart';
import 'package:efrps_mobile/features/caretaker/presentation/caretaker_dashboard_screen.dart';
import 'package:efrps_mobile/features/caretaker/presentation/caretaker_profile_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_profile_screen.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/test_efrps_app.dart';

AccountProfile seedCaretaker({
  required String uid,
  required String email,
  String displayName = 'Casey Caretaker',
}) {
  return AccountProfile(
    uid: uid,
    displayName: displayName,
    email: email,
    role: AccountRole.caretaker,
    status: AccountStatus.active,
    createdAt: DateTime.utc(2026, 9, 26),
    updatedAt: DateTime.utc(2026, 9, 26),
  );
}

Future<TestEfrpsHarness> pumpSignedInCaretaker(
  WidgetTester tester, {
  FakeAuthService? auth,
  FakeAccountProfileService? profiles,
  String email = 'caretaker@example.com',
  String displayName = 'Casey Caretaker',
}) async {
  final authService = auth ?? FakeAuthService();
  final profileService = profiles ?? FakeAccountProfileService();
  profileService.profiles['uid-signed-in'] = seedCaretaker(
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
  expect(find.byType(CaretakerDashboardScreen), findsOneWidget);
  expect(find.text('Edit profile'), findsOneWidget);
  return harness;
}

Finder nameField() =>
    find.widgetWithText(TextFormField, 'Enter your full name');

Future<void> openCaretakerProfileFromDashboard(WidgetTester tester) async {
  await tester.tap(find.text('Edit profile'));
  await tester.pumpAndSettle();
  expect(find.byType(CaretakerProfileScreen), findsOneWidget);
}

void main() {
  testWidgets(
    'Caretaker dashboard Edit profile opens editor with name and email',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      await pumpSignedInCaretaker(tester);
      await openCaretakerProfileFromDashboard(tester);

      expect(find.text('caretaker@example.com'), findsWidgets);
      expect(
        tester.widget<TextFormField>(nameField()).controller?.text,
        'Casey Caretaker',
      );
      expect(find.text('Save profile'), findsOneWidget);
      expect(find.text('Add emergency contact'), findsNothing);
      expect(find.text('Emergency contacts'), findsNothing);
      expect(find.byType(PatientProfileScreen), findsNothing);
    },
  );

  testWidgets('validation cancel and duplicate-submit protection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()
      ..updateDelay = const Duration(milliseconds: 80);
    final harness = await pumpSignedInCaretaker(tester, profiles: profiles);
    await openCaretakerProfileFromDashboard(tester);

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
      'Casey Caretaker',
    );
    expect(find.text('Profile edits discarded.'), findsOneWidget);

    await tester.enterText(nameField(), 'Casey Updated');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);
    await tester.tap(find.text('Saving…'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(profiles.updateDisplayNameCount, 1);
    expect(harness.accountSession.currentProfile?.displayName, 'Casey Updated');
  });

  testWidgets(
    'successful save updates confirmed profile and caretaker dashboard',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      final harness = await pumpSignedInCaretaker(tester);
      await openCaretakerProfileFromDashboard(tester);

      await tester.enterText(nameField(), '  Riley Caretaker  ');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
      await tester.pumpAndSettle();

      expect(harness.profiles.updateDisplayNameCount, 1);
      expect(harness.profiles.lastUpdatedDisplayName, 'Riley Caretaker');
      expect(
        harness.accountSession.currentProfile?.displayName,
        'Riley Caretaker',
      );
      expect(
        harness.accountSession.currentProfile?.email,
        'caretaker@example.com',
      );
      expect(
        harness.accountSession.currentProfile?.role,
        AccountRole.caretaker,
      );
      expect(
        harness.accountSession.currentProfile?.status,
        AccountStatus.active,
      );
      expect(find.text('Profile saved.'), findsOneWidget);

      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      expect(find.byType(CaretakerDashboardScreen), findsOneWidget);
      expect(find.text('Riley Caretaker'), findsWidgets);
      expect(find.text('Casey Caretaker'), findsNothing);
    },
  );

  testWidgets('write failure does not claim success', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()..failNextUpdate = true;
    final harness = await pumpSignedInCaretaker(tester, profiles: profiles);
    await openCaretakerProfileFromDashboard(tester);

    await tester.enterText(nameField(), 'Will Fail');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();
    expect(find.text('Missing or insufficient permissions.'), findsOneWidget);
    expect(find.text('Profile saved.'), findsNothing);
    expect(
      harness.accountSession.currentProfile?.displayName,
      'Casey Caretaker',
    );
  });

  testWidgets('sign-out during save clears stale completion', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()
      ..updateDelay = const Duration(milliseconds: 120);
    final harness = await pumpSignedInCaretaker(tester, profiles: profiles);
    final scope = AppSessionScope.of(tester.element(find.byType(MaterialApp)));
    final workflow = scope.displayNameUpdateWorkflow;

    await openCaretakerProfileFromDashboard(tester);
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
    profiles.profiles['uid-b'] = seedCaretaker(
      uid: 'uid-b',
      email: 'other-caretaker@example.com',
      displayName: 'Other Caretaker',
    );
    final auth = FakeAuthService();
    final harness = await pumpSignedInCaretaker(
      tester,
      auth: auth,
      profiles: profiles,
    );

    await openCaretakerProfileFromDashboard(tester);
    await tester.enterText(nameField(), 'Should Not Apply');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();

    auth.restoreIdentity(
      const AuthenticatedIdentity(
        uid: 'uid-b',
        email: 'other-caretaker@example.com',
        emailVerified: true,
        providerIds: ['password'],
      ),
    );
    await tester.pumpAndSettle();

    expect(harness.accountSession.currentIdentity?.uid, 'uid-b');
    expect(
      harness.accountSession.currentProfile?.displayName,
      'Other Caretaker',
    );
    expect(find.text('Profile saved.'), findsNothing);

    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    expect(
      harness.accountSession.currentProfile?.displayName,
      'Other Caretaker',
    );
  });

  testWidgets('leaving Edit profile during save updates dashboard name', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService()
      ..updateDelay = const Duration(milliseconds: 80)
      ..pendingWriteOnUpdate = true;
    final harness = await pumpSignedInCaretaker(tester, profiles: profiles);
    await openCaretakerProfileFromDashboard(tester);

    await tester.enterText(nameField(), 'Left During Save');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    expect(find.byType(CaretakerProfileScreen), findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(find.byType(CaretakerProfileScreen), findsNothing);
    expect(
      harness.accountSession.currentProfile?.displayName,
      'Left During Save',
    );
    expect(find.text('Left During Save'), findsWidgets);
  });

  testWidgets('development preview caretaker has no Edit profile action', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    await pumpTestEfrpsApp(tester);
    await tester.tap(find.text('Development preview: Caretaker dashboard'));
    await tester.pumpAndSettle();

    expect(find.byType(CaretakerDashboardScreen), findsOneWidget);
    expect(find.text('Edit profile'), findsNothing);
  });

  testWidgets('authenticated Patient profile behavior is unchanged', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final profiles = FakeAccountProfileService();
    profiles.profiles['uid-signed-in'] = AccountProfile(
      uid: 'uid-signed-in',
      displayName: 'Alex Patient',
      email: 'patient@example.com',
      role: AccountRole.patient,
      status: AccountStatus.active,
      createdAt: DateTime.utc(2026, 9, 26),
      updatedAt: DateTime.utc(2026, 9, 26),
    );
    await pumpTestEfrpsApp(tester, profiles: profiles);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'patient@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your password'),
      'secret',
    );
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Edit profile'), findsNothing);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.byType(PatientProfileScreen), findsOneWidget);
    expect(find.text('Add emergency contact'), findsOneWidget);
  });

  testWidgets('caretaker Edit profile fits narrow enlarged text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 900));
    addTearDown(() async => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpSignedInCaretaker(tester);
    await openCaretakerProfileFromDashboard(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Save profile'), findsOneWidget);
    expect(find.text('Edit profile'), findsOneWidget);
    expect(find.text('Add emergency contact'), findsNothing);
  });
}
