import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/links/development_link_demo.dart';
import 'package:efrps_mobile/features/auth/presentation/registration_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_dashboard_screen.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/test_efrps_app.dart';

AccountProfile seedProfile({
  required String uid,
  required String email,
  AccountRole role = AccountRole.patient,
  String displayName = 'Alex Patient',
}) {
  return AccountProfile(
    uid: uid,
    displayName: displayName,
    email: email,
    role: role,
    status: AccountStatus.active,
    createdAt: DateTime.utc(2026, 9, 26),
    updatedAt: DateTime.utc(2026, 9, 26),
  );
}

void main() {
  testWidgets('Patient registration reaches Ready dashboard', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final harness = await pumpTestEfrpsApp(tester);
    await tester.tap(find.text('New to EFRPS? Create an account'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your full name'),
      'Alex Patient',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'alex@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Create a password'),
      'secret-pass',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter the password again'),
      'secret-pass',
    );
    await tester.tap(find.text('Create account'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(harness.auth.lastCreatePassword, 'secret-pass');
    expect(harness.auth.createAccountCount, 1);
    expect(harness.profiles.createInitialProfileCount, 1);
    expect(harness.accountSession.state, isA<AccountSessionReady>());
    expect(find.text('Alex Patient'), findsWidgets);
    expect(find.text('Sign out'), findsOneWidget);
    expect(
      DevelopmentLinkDemo.maybeOf(
        tester.element(find.byType(PatientDashboardScreen)),
      ),
      isNull,
    );
  });

  testWidgets('Caretaker registration selects caretaker role', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final harness = await pumpTestEfrpsApp(tester);
    await tester.tap(find.text('New to EFRPS? Create an account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Caretaker'));
    await tester.pump();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your full name'),
      'Casey Care',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'casey@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Create a password'),
      'caretaker-pass',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter the password again'),
      'caretaker-pass',
    );
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    expect(harness.accountSession.currentProfile?.role, AccountRole.caretaker);
    expect(find.text('Casey Care'), findsWidgets);
    expect(
      find.textContaining('not connected to this signed-in account yet'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Auth create failure keeps registration route and surfaces error',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1400));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      final auth = FakeAuthService();
      auth.createAccountDelay = const Duration(milliseconds: 40);
      auth.failNextCreateWith = const AuthException(
        AuthFailureCode.providerDisabled,
        'Email/password accounts are not enabled for this project.',
      );
      final harness = await pumpTestEfrpsApp(tester, auth: auth);

      await tester.tap(find.text('New to EFRPS? Create an account'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter your full name'),
        'Pat Failed',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter your email address'),
        'pat.failed@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Create a password'),
        'secret-pass',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter the password again'),
        'secret-pass',
      );
      await tester.tap(find.text('Create account'));
      // creatingAuth notifies immediately — the registration route must remain
      // mounted so Auth failures can still be shown on this form.
      await tester.pump();
      expect(find.byType(RegistrationScreen), findsOneWidget);
      expect(find.text('Create an account'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(harness.auth.createAccountCount, 1);
      expect(harness.profiles.createInitialProfileCount, 0);
      expect(harness.authSession.currentIdentity, isNull);
      expect(find.byType(RegistrationScreen), findsOneWidget);
      expect(find.text('Create an account'), findsOneWidget);
      expect(
        find.text('Email/password accounts are not enabled for this project.'),
        findsOneWidget,
      );
      expect(harness.accountSession.state, isA<AccountSessionSignedOut>());
    },
  );

  testWidgets('partial registration retries profile only', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final harness = await pumpTestEfrpsApp(tester);
    harness.profiles.failNextCreate = true;

    await tester.tap(find.text('New to EFRPS? Create an account'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your full name'),
      'Riley Incomplete',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'riley@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Create a password'),
      'pass-one',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter the password again'),
      'pass-one',
    );
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    expect(harness.auth.createAccountCount, 1);
    expect(find.text('Account setup incomplete'), findsOneWidget);
    expect(find.text('Retry profile setup'), findsOneWidget);

    await tester.tap(find.text('Retry profile setup'));
    await tester.pumpAndSettle();

    expect(harness.auth.createAccountCount, 1);
    expect(harness.profiles.createInitialProfileCount, 2);
    expect(harness.accountSession.state, isA<AccountSessionReady>());
  });

  testWidgets('login with seeded patient profile reaches dashboard', (
    tester,
  ) async {
    final auth = FakeAuthService();
    final profiles = FakeAccountProfileService();
    profiles.profiles['uid-signed-in'] = seedProfile(
      uid: 'uid-signed-in',
      email: 'patient@example.com',
    );

    final harness = await pumpTestEfrpsApp(
      tester,
      auth: auth,
      profiles: profiles,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      '  patient@example.com  ',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your password'),
      'exact pass',
    );
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(harness.auth.lastSignInEmail, 'patient@example.com');
    expect(harness.auth.lastSignInPassword, 'exact pass');
    expect(harness.accountSession.state, isA<AccountSessionReady>());
    expect(find.text('Alex Patient'), findsWidgets);
  });

  testWidgets('sign-in without Ready stays off dashboard', (tester) async {
    final harness = await pumpTestEfrpsApp(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'missing@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your password'),
      'whatever',
    );
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(harness.accountSession.state, isA<AccountSessionMissingProfile>());
    expect(find.text('Finish account setup'), findsOneWidget);
    expect(find.byType(PatientDashboardScreen), findsNothing);
  });

  testWidgets('sign-out clears protected navigation', (tester) async {
    final auth = FakeAuthService();
    final profiles = FakeAccountProfileService();
    profiles.profiles['uid-signed-in'] = seedProfile(
      uid: 'uid-signed-in',
      email: 'patient@example.com',
    );
    await pumpTestEfrpsApp(tester, auth: auth, profiles: profiles);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'patient@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your password'),
      'x',
    );
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out'), findsOneWidget);

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.byType(PatientDashboardScreen), findsNothing);
  });

  testWidgets('duplicate sign-in submits are ignored while in flight', (
    tester,
  ) async {
    final harness = await pumpTestEfrpsApp(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'a@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your password'),
      'pw',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    // Second tap before the in-flight request finishes.
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pump();
    expect(harness.auth.signInCount, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('password reset uses neutral success copy', (tester) async {
    final harness = await pumpTestEfrpsApp(tester);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'anyone@example.com',
    );
    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();
    expect(harness.auth.lastResetEmail, 'anyone@example.com');
    expect(
      find.textContaining('If an account exists for that email'),
      findsOneWidget,
    );
  });

  testWidgets('password reset surfaces network failures', (tester) async {
    final auth = FakeAuthService();
    auth.failNextResetWith = const AuthException(
      AuthFailureCode.networkFailure,
      'Network request failed.',
    );
    await pumpTestEfrpsApp(tester, auth: auth);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'anyone@example.com',
    );
    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();
    expect(find.text('Network request failed.'), findsOneWidget);
  });

  testWidgets('development preview is isolated from authenticated tree', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    await pumpTestEfrpsApp(tester);
    expect(find.text('Development preview: Patient dashboard'), findsOneWidget);
    await tester.tap(find.text('Development preview: Patient dashboard'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Development preview'), findsWidgets);
    // Preview route has demo scope.
    expect(
      DevelopmentLinkDemo.maybeOf(
        tester.element(find.byType(PatientDashboardScreen)),
      ),
      isNotNull,
    );
  });

  testWidgets('narrow layout with enlarged text keeps auth usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final harness = TestEfrpsHarness();
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        child: harness.createApp(),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'a@example.com',
    );
    await tester.ensureVisible(find.text('Sign in'));
  });
}
