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
  _Harness({bool initialTap = false}) {
    profiles.profiles['presentation-caretaker'] = const AccountProfile(
      uid: 'presentation-caretaker',
      email: 'demo@example.invalid',
      displayName: 'Demo caretaker',
      role: AccountRole.caretaker,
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
