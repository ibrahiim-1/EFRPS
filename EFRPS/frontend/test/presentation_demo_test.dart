import 'dart:convert';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/push/authenticated_emergency_incident_reader.dart';
import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_notification_payload.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_config.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import 'package:efrps_mobile/features/presentation_demo/presentation_demo_app.dart';
import 'package:efrps_mobile/features/presentation_demo/presentation_registration_page.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_monitoring_session.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/demo_account_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';

const _tap = PushRemoteMessage(
  messageId: 'presentation-fixture',
  data: {
    'pushDispatchId': 'dispatch-fixture',
    'linkId': 'link-fixture',
    'fallDocumentId': 'fall-fixture',
  },
);

class _Tokens extends Fake implements FcmTokenSource {}

class _Credentials extends Fake implements PushRegistrationCredentialProvider {}

class _Reader implements EmergencyIncidentReader {
  int calls = 0;
  @override
  Future<AuthorizedEmergencyIncident> read({
    required String uid,
    required EmergencyAlertPushPayload payload,
  }) async {
    calls++;
    throw const EmergencyIncidentReadFailure();
  }
}

class _HospitalTransport implements PushBridgeTransport {
  final actors = <String>[];
  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    final body = jsonDecode(utf8.decode(request.body)) as Map<String, dynamic>;
    actors.add(body['actor'] as String);
    return PushBridgeResponse(
      statusCode: 200,
      redirected: false,
      bodyBytes: utf8.encode(
        jsonEncode({
          'runId': 'a' * 32,
          'incidentId': 'b' * 64,
          'emergencyReason': 'EMERGENCY_USER_REQUESTED',
          'assignedHospital': null,
          'acknowledgedAt': null,
          'preparingAt': null,
          'locationStatus': 'pending',
          'monitoringStatus': 'waiting',
          'hospitalOptions': [],
        }),
      ),
    );
  }
}

class _Harness {
  _Harness({
    bool initialTap = false,
    bool enableProfileTools = false,
    AccountRole role = AccountRole.caretaker,
  }) {
    profiles.profiles['presentation-caretaker'] = AccountProfile(
      uid: 'presentation-caretaker',
      email: 'demo@example.invalid',
      displayName: 'Demo caretaker',
      role: role,
      status: AccountStatus.active,
    );
    messaging.initialMessage = initialTap ? _tap : null;
    scope = AuthenticatedEnrollmentDemoScope.inject(
      config: AuthenticatedEnrollmentDemoConfig.parse(
        debugBuild: true,
        android: true,
        pushEnabled: true,
        environment: 'efrps-development-35b58',
        base: 'http://127.0.0.1:18273',
        installationId: 'auth-enroll-presentation-v1',
        policy: 'proposed_default',
        emergencyDemo: true,
      ),
      authService: auth,
      profileService: profiles,
      credentials: _Credentials(),
      tokens: _Tokens(),
      messages: const Stream.empty(),
      transport: hospital,
      emergencyReader: reader,
      messaging: messaging,
      enableProfileTools: enableProfileTools,
    );
  }
  final auth = FakeAuthService(
    initialIdentity: const AuthenticatedIdentity(uid: 'presentation-caretaker'),
  );
  final profiles = FakeAccountProfileService();
  final messaging = FakePushMessagingAdapter();
  final hospital = _HospitalTransport();
  final reader = _Reader();
  late final AuthenticatedEnrollmentDemoScope scope;
  Future<void> dispose() async {
    scope.dispose();
    await messaging.dispose();
    await profiles.dispose();
    await auth.dispose();
  }
}

void main() {
  testWidgets(
    'signup requires exact confirmation while setup sign-in does not',
    (tester) async {
      final auth = FakeAuthService();
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PresentationRegistrationCredentials(
              busy: false,
              authenticate: (email, password, {required create}) async {
                if (create) {
                  await auth.createAccount(email: email, password: password);
                } else {
                  await auth.signIn(email: email, password: password);
                }
              },
            ),
          ),
        ),
      );
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'new@example.invalid');
      await tester.enterText(fields.at(1), 'password with space ');
      await tester.tap(find.text('Create account'));
      await tester.pump();
      expect(find.text('Confirm your password.'), findsOneWidget);
      await tester.enterText(fields.at(2), 'password with space');
      await tester.tap(find.text('Create account'));
      await tester.pump();
      expect(find.text('Passwords do not match.'), findsOneWidget);
      expect(auth.createAccountCount, 0);
      await tester.enterText(fields.at(2), 'password with space ');
      await tester.tap(find.text('Create account'));
      await tester.pump();
      expect(auth.createAccountCount, 1);
      expect(auth.lastCreatePassword, 'password with space ');
      await tester.enterText(fields.at(1), 'account password');
      await tester.tap(find.text('Sign in to account setup'));
      await tester.pump();
      expect(auth.signInCount, 1);
      expect(auth.lastSignInPassword, 'account password');
    },
  );

  for (final role in [AccountRole.patient, AccountRole.caretaker]) {
    testWidgets(
      '${role.name} can edit own profile and request a reset in presentation',
      (tester) async {
        final h = _Harness(enableProfileTools: true, role: role);
        addTearDown(h.dispose);
        final patient = role == AccountRole.patient;
        await tester.pumpWidget(
          PresentationDemoApp(
            scope: h.scope,
            hospitalTransport: h.hospital,
            patientSession: PatientMonitoringSession.borrow(h.scope),
            hospitalSession: DemoAccountSession.borrow(h.scope),
          ),
        );
        await tester.pumpAndSettle();
        final entry = find.text(
          patient ? 'Patient monitoring' : 'Caretaker alerts',
        );
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        final edit = find.text('Edit profile');
        await tester.ensureVisible(edit);
        await tester.tap(edit);
        await tester.pumpAndSettle();
        expect(find.text('Demo caretaker'), findsOneWidget);
        await tester.enterText(find.byType(TextFormField), ' ');
        await tester.tap(find.text('Save profile'));
        await tester.pump();
        expect(h.profiles.updateDisplayNameCount, 0);
        final update = 'Updated ${role.name}';
        final before = h.hospital.actors.length;
        await tester.enterText(find.byType(TextFormField), update);
        await tester.tap(find.text('Save profile'));
        await tester.pumpAndSettle();
        expect(find.text(update), findsOneWidget);
        expect(h.profiles.lastUpdatedUid, 'presentation-caretaker');
        expect(h.hospital.actors.length, before);

        await h.auth.signOut();
        await tester.pumpAndSettle();
        final forgot = find.text('Forgot password?');
        await tester.ensureVisible(forgot);
        await tester.tap(forgot);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextFormField),
          'demo@example.invalid',
        );
        await tester.tap(find.text('Send reset link'));
        await tester.pumpAndSettle();
        expect(h.auth.lastResetEmail, 'demo@example.invalid');
        expect(find.textContaining('If an account exists'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'menu preserves caretaker session and blocks patient monitoring for that role',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness();
      addTearDown(h.dispose);
      const channel = MethodChannel('efrps/demo_patient_location');
      final nativeCalls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        nativeCalls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        PresentationDemoApp(
          scope: h.scope,
          hospitalTransport: h.hospital,
          patientSession: PatientMonitoringSession.borrow(h.scope),
          hospitalSession: DemoAccountSession.borrow(h.scope),
        ),
      );
      await tester.pumpAndSettle();
      final registration = find.text('Create account or register a hospital');
      await tester.ensureVisible(registration);
      await tester.pumpAndSettle();
      await tester.tap(registration);
      await tester.pump();
      await tester.pump(const Duration(seconds: 21));
      await tester.pumpAndSettle();
      expect(find.text('Account registration'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        h.scope.authSession.currentIdentity?.uid,
        'presentation-caretaker',
      );
      await tester.ensureVisible(find.text('Patient monitoring'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Patient monitoring'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('An existing active Patient account'),
        findsOneWidget,
      );
      expect(find.text('Start monitoring'), findsNothing);
      await tester.tap(find.byTooltip('Back to demo menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Caretaker alerts'));
      await tester.pumpAndSettle();
      expect(find.text('Signed-in UID: presentation-caretaker'), findsNothing);
      expect(find.text('Caretaker dashboard'), findsOneWidget);
      await tester.ensureVisible(find.text('Manage Patient links'));
      await tester.tap(find.text('Manage Patient links'));
      await tester.pumpAndSettle();
      expect(
        find.text('Caretaker UID: presentation-caretaker'),
        findsOneWidget,
      );
      expect(
        h.scope.authSession.currentIdentity?.uid,
        'presentation-caretaker',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Caretaker dashboard'), findsOneWidget);
      await tester.tap(find.byTooltip('Back to demo menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hospital / Admin'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(nativeCalls, isEmpty);
      expect(h.hospital.actors, isEmpty);
      expect(
        find.textContaining('An existing active Hospital or Admin account'),
        findsOneWidget,
      );
      expect(
        h.scope.authSession.currentIdentity?.uid,
        'presentation-caretaker',
      );
      h.messaging.foregroundController.add(_tap);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open caretaker alert'));
      await tester.pumpAndSettle();
      expect(find.text('Caretaker alerts'), findsOneWidget);
      expect(h.reader.calls, 1);
    },
  );

  testWidgets(
    'notification tap opens caretaker from another tab and on cold start',
    (tester) async {
      for (final initialTap in [false, true]) {
        final h = _Harness(initialTap: initialTap);
        await tester.pumpWidget(
          PresentationDemoApp(
            key: ValueKey(initialTap),
            scope: h.scope,
            patientSession: PatientMonitoringSession.borrow(h.scope),
            hospitalSession: DemoAccountSession.borrow(h.scope),
            hospitalTransport: h.hospital,
          ),
        );
        await tester.pumpAndSettle();
        if (!initialTap) {
          await tester.tap(find.text('Patient monitoring'));
          await tester.pumpAndSettle();
          h.messaging.openedController.add(_tap);
          await tester.pumpAndSettle();
        }
        expect(find.text('Caretaker alerts'), findsOneWidget);
        expect(
          find.textContaining('Incident details are unavailable.'),
          findsOneWidget,
        );
        expect(h.reader.calls, 1);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(h.reader.calls, 1);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Caretaker dashboard'), findsOneWidget);
        expect(
          find.textContaining('Incident details are unavailable.'),
          findsNothing,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await h.dispose();
      }
    },
  );
}
