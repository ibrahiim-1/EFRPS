import 'dart:async';
import 'dart:convert';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/push/authenticated_emergency_alert_controller.dart';
import 'package:efrps_mobile/core/push/authenticated_emergency_incident_reader.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_notification_payload.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_app.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_config.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';

const _uid = 'uid-signed-in';
const _payload = EmergencyAlertPushPayload(
  pushDispatchId: 'dispatch-fixture',
  linkId: 'link-fixture',
  fallDocumentId: 'fall-fixture',
);
const _message = PushRemoteMessage(
  messageId: 'synthetic-message',
  data: {
    'pushDispatchId': 'dispatch-fixture',
    'linkId': 'link-fixture',
    'fallDocumentId': 'fall-fixture',
  },
  title: 'UNTRUSTED-MESSAGE-TITLE',
  body: 'UNTRUSTED-MESSAGE-BODY',
);

Map<String, dynamic> _body() => {
  'schemaVersion': 1,
  'projectId': 'efrps-development-35b58',
  'ownerUid': _uid,
  'pushDispatchId': 'dispatch-fixture',
  'alert': {
    'schemaVersion': 1,
    'alertId': 'fall-fixture',
    'fallDocumentId': 'fall-fixture',
    'patientId': 'patient-fixture',
    'caretakerId': _uid,
    'linkId': 'link-fixture',
    'resolutionStatus': 'EMERGENCY_USER_REQUESTED',
    'resolutionAction': 'CALL_FOR_HELP',
    'clinicalResolvedAt': '2026-03-02T10:00:05.995000',
    'createdAt': '2026-11-05T12:00:00.000000Z',
  },
  'fall': {
    'schemaVersion': 1,
    'patientId': 'patient-fixture',
    'sourceNamespace': 'synthetic:epoch',
    'sourceRecordKey': 'runtime-fall-fixture',
    'runtimeEventId': 'runtime-fall-fixture',
    'startedAt': '2026-03-02T10:00:00.995000',
    'resolvedAt': '2026-03-02T10:00:05.995000',
    'status': 'EMERGENCY_USER_REQUESTED',
    'confirmationResult': 'CALL_FOR_HELP',
  },
};

Map<String, dynamic> _withHospital() => {
  ..._body(),
  'schemaVersion': 2,
  'hospital': <String, dynamic>{
    'patientId': 'patient-fixture',
    'incidentId': 'fall-fixture',
    'assignedHospital': {'id': 'hreg-care-city', 'name': 'Care City'},
    'routingStatus': 'ambulance_dispatched',
    'latestResponse': {
      'hospitalId': 'hreg-care-city',
      'hospitalName': 'Care City',
      'status': 'ambulance_dispatched',
      'recordedAt': '2026-11-09T10:00:00.000000Z',
    },
    'dispatchedAt': '2026-11-09T10:00:00.000000Z',
  },
};

AuthorizedEmergencyIncident _incident() =>
    parseAuthorizedEmergencyIncident(_body(), uid: _uid, payload: _payload);

Map<String, dynamic> _recentBody() => {
  'schemaVersion': 1,
  'projectId': 'efrps-development-35b58',
  'ownerUid': _uid,
  'items': [
    {
      'pushDispatchId': _payload.pushDispatchId,
      'linkId': _payload.linkId,
      'fallDocumentId': _payload.fallDocumentId,
      'patientId': 'patient-fixture',
      'createdAt': '2026-11-09T10:00:00.000000Z',
    },
  ],
};

class _Reader implements EmergencyIncidentReader, RecentEmergencyReader {
  final calls = <String>[];
  bool fail = false;
  Map<String, dynamic>? response;
  Completer<AuthorizedEmergencyIncident>? pending;
  Completer<List<RecentEmergencyItem>>? pendingRecent;
  bool recentFail = false;
  int recentCalls = 0;
  @override
  Future<List<RecentEmergencyItem>> recent({required String uid}) async {
    recentCalls++;
    final wait = pendingRecent;
    pendingRecent = null;
    if (wait != null) return wait.future;
    if (recentFail) throw const EmergencyIncidentReadFailure();
    return parseRecentEmergencies(_recentBody(), uid: uid);
  }

  @override
  Future<AuthorizedEmergencyIncident> read({
    required String uid,
    required EmergencyAlertPushPayload payload,
  }) async {
    calls.add(uid);
    final wait = pending;
    pending = null;
    if (wait != null) return wait.future;
    if (fail) throw StateError('synthetic-secret-never-render');
    return response == null
        ? _incident()
        : parseAuthorizedEmergencyIncident(
            response,
            uid: uid,
            payload: payload,
          );
  }
}

class _Credential implements PushAccountCredential {
  bool released = false;
  @override
  String get uid => _uid;
  @override
  Future<String?> bearerToken() async => 'synthetic-id-token-SECRET';
  @override
  void release() => released = true;
}

class _Credentials implements PushRegistrationCredentialProvider {
  @override
  String? currentUid = _uid;
  Completer<PushAccountCredential?>? pending;
  final credential = _Credential();
  @override
  Future<PushAccountCredential?> credentialFor(String uid) async =>
      pending == null ? credential : pending!.future;
}

class _Transport implements PushBridgeTransport {
  final calls = <PushBridgeRequest>[];
  bool redirected = false;
  int status = 200;
  Map<String, dynamic>? response;
  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    calls.add(request);
    return PushBridgeResponse(
      statusCode: status,
      redirected: redirected,
      bodyBytes: utf8.encode(
        jsonEncode(
          response ?? {..._body(), 'schemaVersion': 2, 'hospital': null},
        ),
      ),
    );
  }
}

class _Tokens extends Fake implements FcmTokenSource {}

class _Harness {
  _Harness({
    bool signedIn = true,
    bool initialTap = false,
    AccountRole role = AccountRole.caretaker,
  }) {
    auth = FakeAuthService(
      initialIdentity: signedIn ? const AuthenticatedIdentity(uid: _uid) : null,
    );
    profiles.profiles[_uid] = AccountProfile(
      uid: _uid,
      email: 'synthetic@example.invalid',
      displayName: 'Synthetic caretaker',
      role: role,
      status: AccountStatus.active,
    );
    messaging.initialMessage = initialTap ? _message : null;
    scope = AuthenticatedEnrollmentDemoScope.inject(
      config: AuthenticatedEnrollmentDemoConfig.parse(
        debugBuild: true,
        android: true,
        pushEnabled: true,
        environment: 'efrps-development-35b58',
        base: 'http://127.0.0.1:18273',
        installationId: 'auth-enroll-synthetic-v1',
        policy: 'proposed_default',
        emergencyDemo: true,
      ),
      authService: auth,
      profileService: profiles,
      credentials: _Credentials(),
      tokens: _Tokens(),
      messages: const Stream.empty(),
      transport: transport,
      emergencyReader: reader,
      messaging: messaging,
    );
  }
  late final FakeAuthService auth;
  late final AuthenticatedEnrollmentDemoScope scope;
  final profiles = FakeAccountProfileService();
  final messaging = FakePushMessagingAdapter();
  final reader = _Reader();
  final transport = _Transport();
  AuthenticatedEmergencyAlertController get controller => scope.emergency!;
  Future<void> dispose() async {
    scope.dispose();
    await messaging.dispose();
    await profiles.dispose();
    await auth.dispose();
  }
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets(
    'caretaker dashboard puts hospital response first and hides references on narrow screens',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = _Harness(initialTap: true);
      h.reader.response = _withHospital();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        AuthenticatedEnrollmentDemoApp(scope: h.scope, dashboard: true),
      );
      await tester.pumpAndSettle();
      expect(find.text('Caretaker dashboard'), findsOneWidget);
      expect(find.text('Assigned hospital: Care City'), findsOneWidget);
      expect(
        find.text('Hospital reported: Ambulance Dispatched'),
        findsOneWidget,
      );
      expect(find.textContaining('Dispatch reported:'), findsOneWidget);
      expect(find.text('Patient: patient-fixture'), findsNothing);
      expect(find.text('Incident: fall-fixture'), findsNothing);
      expect(find.text('Signed-in UID: $_uid'), findsNothing);
      expect(h.transport.calls, isEmpty);
      expect(h.messaging.requestPermissionCalls, 0);
      expect(h.messaging.getTokenCalls, 0);
      await tester.ensureVisible(find.text('Incident details'));
      await tester.tap(find.text('Incident details'));
      await tester.pumpAndSettle();
      expect(find.text('Incident: fall-fixture'), findsOneWidget);
      expect(
        find.text('Dispatch reported (UTC): 2026-11-09T10:00:00.000000Z'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Notification settings'));
      await tester.tap(find.text('Notification settings'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('device-cleanup-check')), findsOneWidget);
      await tester.ensureVisible(find.text('Account and notification details'));
      await tester.tap(find.text('Account and notification details'));
      await tester.pumpAndSettle();
      expect(find.text('Signed-in UID: $_uid'), findsOneWidget);
      expect(h.transport.calls, isEmpty);
      expect(tester.takeException(), isNull);
      final pending = Completer<AuthorizedEmergencyIncident>();
      h.reader.pending = pending;
      await tester.pump(const Duration(seconds: 5));
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      pending.complete(
        parseAuthorizedEmergencyIncident(
          _withHospital(),
          uid: _uid,
          payload: _payload,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Incident: fall-fixture'), findsNothing);
      expect(find.text('Assigned hospital: Care City'), findsNothing);
      expect(find.text('Signed-in UID: $_uid'), findsNothing);
    },
  );

  testWidgets(
    'caretaker dashboard recent review rechecks access and quiet refresh retains then clears response',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness();
      addTearDown(h.dispose);
      h.reader.response = _withHospital();
      await tester.pumpWidget(
        AuthenticatedEnrollmentDemoApp(scope: h.scope, dashboard: true),
      );
      await tester.pumpAndSettle();
      expect(h.reader.calls, isEmpty);
      await tester.ensureVisible(find.text('Load recent emergencies'));
      await tester.tap(find.text('Load recent emergencies'));
      await tester.pumpAndSettle();
      expect(find.text('Incident: fall-fixture'), findsNothing);
      expect(h.reader.calls, isEmpty);
      await tester.ensureVisible(find.text('Review emergency'));
      await tester.tap(find.text('Review emergency'));
      await tester.pumpAndSettle();
      expect(h.reader.calls, [_uid]);
      expect(
        find.text('Hospital reported: Ambulance Dispatched'),
        findsOneWidget,
      );
      final pending = Completer<AuthorizedEmergencyIncident>();
      h.reader.pending = pending;
      await tester.pump(const Duration(seconds: 5));
      expect(
        find.text('Hospital reported: Ambulance Dispatched'),
        findsOneWidget,
      );
      expect(find.text('Checking current incident access…'), findsNothing);
      pending.complete(
        parseAuthorizedEmergencyIncident(
          _withHospital(),
          uid: _uid,
          payload: _payload,
        ),
      );
      await tester.pumpAndSettle();
      h.reader.fail = true;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Assigned hospital: Care City'), findsNothing);
      expect(find.text('Incident details'), findsNothing);
      expect(
        find.textContaining('Incident details are unavailable.'),
        findsOneWidget,
      );
    },
  );

  test(
    'recent parser rejects wrong owner, extra/private fields, duplicates and oversized lists',
    () {
      for (final change in <void Function(Map<String, dynamic>)>[
        (body) => body['ownerUid'] = 'other-owner',
        (body) => body['schemaVersion'] = 1.0,
        (body) => (body['items'] as List).first['patientId'] = '../private',
        (body) => (body['items'] as List).first['url'] = 'http://other',
        (body) => (body['items'] as List).add((body['items'] as List).first),
        (body) =>
            body['items'] = List.filled(21, (body['items'] as List).first),
      ]) {
        final body = _recentBody();
        change(body);
        expect(
          () => parseRecentEmergencies(body, uid: _uid),
          throwsA(isA<EmergencyIncidentReadFailure>()),
        );
      }
    },
  );

  testWidgets(
    'fresh app opens recent incident and current hospital without any FCM message',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.reader.response = _withHospital();
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: h.scope));
      await _pump(tester);
      expect(h.reader.calls, isEmpty);
      await tester.ensureVisible(find.text('Load recent emergencies'));
      await tester.tap(find.text('Load recent emergencies'));
      await _pump(tester);
      expect(h.reader.recentCalls, 1);
      expect(
        h.reader.calls,
        isEmpty,
      ); // Listing never opens/caches authorized details.
      await tester.ensureVisible(find.text('Open incident fall-fixture'));
      await tester.tap(find.text('Open incident fall-fixture'));
      await _pump(tester);
      expect(h.reader.calls, [_uid]);
      expect(
        h.controller.incident!.hospital!.assignedHospital!.name,
        'Care City',
      );
      expect(
        h.controller.incident!.hospital!.dispatchedAt,
        '2026-11-09T10:00:00.000000Z',
      );
      h.controller.closeIncident();
      h.reader.fail = true; // A relationship ended after discovery.
      h.controller.openRecent(h.controller.recentItems.single);
      await _pump(tester);
      expect(h.controller.incident, isNull);
      expect(h.controller.recentItems, isEmpty);
    },
  );

  testWidgets(
    'late recent response after sign-out cannot restore another account list',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      final pending = Completer<List<RecentEmergencyItem>>();
      h.reader.pendingRecent = pending;
      final loading = h.controller.loadRecent();
      await h.scope.authSession.signOut();
      await _pump(tester);
      h.profiles.profiles['other-owner'] = const AccountProfile(
        uid: 'other-owner',
        email: 'other@example.invalid',
        displayName: 'Other caretaker',
        role: AccountRole.caretaker,
        status: AccountStatus.active,
      );
      h.auth.restoreIdentity(const AuthenticatedIdentity(uid: 'other-owner'));
      await _pump(tester);
      pending.complete(parseRecentEmergencies(_recentBody(), uid: _uid));
      await loading;
      expect(h.controller.recentItems, isEmpty);
      expect(h.controller.incident, isNull);
    },
  );

  testWidgets(
    'recent failure and backgrounding clear prior list instead of displaying stale rows',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      await h.controller.loadRecent();
      expect(h.controller.recentItems.length, 1);
      h.controller.setForeground(false);
      expect(h.controller.recentItems, isEmpty);
      h.controller.setForeground(true);
      h.reader.recentFail = true;
      await h.controller.loadRecent();
      expect(h.controller.recentItems, isEmpty);
      expect(h.controller.recentPhase, RecentEmergencyPhase.unavailable);
    },
  );

  testWidgets(
    'recreated app scope can reload and reopen the same server incident without notification replay',
    (tester) async {
      for (var startup = 0; startup < 2; startup++) {
        final h = _Harness();
        try {
          h.reader.response = _withHospital();
          await tester.pumpWidget(
            AuthenticatedEnrollmentDemoApp(scope: h.scope),
          );
          await _pump(tester);
          expect(h.controller.incident, isNull);
          expect(h.controller.recentItems, isEmpty);
          await h.controller.loadRecent();
          h.controller.openRecent(h.controller.recentItems.single);
          await _pump(tester);
          expect(h.controller.incident!.alert.fallDocumentId, 'fall-fixture');
          expect(
            h.controller.incident!.hospital!.dispatchedAt,
            '2026-11-09T10:00:00.000000Z',
          );
          expect(h.reader.calls, [_uid]);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await h.dispose();
        }
      }
    },
  );

  test(
    'recent HTTP uses the same credential fence and releases its credential',
    () async {
      final credentials = _Credentials();
      final transport = _Transport()..response = _recentBody();
      final reader = HttpEmergencyIncidentReader(
        base: Uri.parse('http://127.0.0.1:18273'),
        credentials: credentials,
        transport: transport,
      );
      expect(
        (await reader.recent(uid: _uid)).single.payload.fallDocumentId,
        'fall-fixture',
      );
      expect(transport.calls.single.url.path, '/v1/emergency-incidents:recent');
      expect(jsonDecode(utf8.decode(transport.calls.single.body)), isEmpty);
      expect(credentials.credential.released, true);
      transport.redirected = true;
      await expectLater(
        reader.recent(uid: _uid),
        throwsA(isA<EmergencyIncidentReadFailure>()),
      );
    },
  );

  test(
    'versioned hospital projection binds patient/incident and recorded dispatch',
    () {
      final result = parseAuthorizedEmergencyIncident(
        _withHospital(),
        uid: _uid,
        payload: _payload,
        expectedVersion: 2,
      );
      expect(result.hospital!.assignedHospital!.name, 'Care City');
      expect(
        result.hospital!.latestResponse!.status.label,
        'Ambulance Dispatched',
      );
      expect(result.hospital!.dispatchedAt, '2026-11-09T10:00:00.000000Z');
      expect(
        parseAuthorizedEmergencyIncident(
          _body(),
          uid: _uid,
          payload: _payload,
        ).hospital,
        isNull,
      );
      final absent = {..._body(), 'schemaVersion': 2, 'hospital': null};
      expect(
        parseAuthorizedEmergencyIncident(
          absent,
          uid: _uid,
          payload: _payload,
        ).hospital,
        isNull,
      );
    },
  );

  test(
    'hospital projection rejects cross-incident, unknown, private and inconsistent fields',
    () {
      for (final change in <void Function(Map<String, dynamic>)>[
        (data) => data['patientId'] = 'other-patient',
        (data) => data['incidentId'] = 'other-fall',
        (data) => data['coordinates'] = {'latitude': 33.7},
        (data) => (data['assignedHospital'] as Map)['id'] = '../other',
        (data) => (data['latestResponse'] as Map)['hospitalId'] = 'hreg-other',
        (data) => (data['latestResponse'] as Map)['status'] = 'vehicle_arrived',
        (data) => (data['latestResponse'] as Map)['recordedAt'] =
            '2026-11-09T10:00:00',
        (data) => data['dispatchedAt'] = null,
        (data) => data['latestResponse'] = null,
      ]) {
        final body = _withHospital();
        change(body['hospital'] as Map<String, dynamic>);
        expect(
          () => parseAuthorizedEmergencyIncident(
            body,
            uid: _uid,
            payload: _payload,
          ),
          throwsA(isA<EmergencyIncidentReadFailure>()),
        );
      }
    },
  );
  test(
    'equivalent clinical timestamp precision retains the original source text',
    () {
      final body = _body();
      (body['fall'] as Map)['resolvedAt'] = '2026-03-02T10:00:05.995';
      final result = parseAuthorizedEmergencyIncident(
        body,
        uid: _uid,
        payload: _payload,
      );
      expect(result.fall.record.resolvedAt, '2026-03-02T10:00:05.995');
      expect(result.alert.clinicalResolvedAtText, '2026-03-02T10:00:05.995000');
    },
  );
  setUp(() {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'efrps-development-35b58';
    debugEmergencyAlertPushForceAndroidOverride = true;
  });
  tearDown(() {
    debugEmergencyAlertPushEnabledOverride = null;
    debugEmergencyAlertPushEnvironmentOverride = null;
    debugEmergencyAlertPushForceAndroidOverride = null;
  });

  test(
    'emergency configuration accepts only new port and preserves old-mode isolation',
    () {
      for (final emergency in [false, true]) {
        final wrongPort = emergency ? 18272 : 18273;
        expect(
          () => AuthenticatedEnrollmentDemoConfig.parse(
            debugBuild: true,
            android: true,
            pushEnabled: true,
            environment: 'efrps-development-35b58',
            base: 'http://127.0.0.1:$wrongPort',
            installationId: 'auth-enroll-synthetic-v1',
            policy: 'proposed_default',
            emergencyDemo: emergency,
          ),
          throwsA(isA<AuthenticatedEnrollmentDemoRefused>()),
        );
      }
    },
  );

  testWidgets(
    'foreground intake does not register, request permission or fetch details',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      h.messaging.foregroundController.add(_message);
      await _pump(tester);
      expect(h.controller.banner, isNotNull);
      expect(h.controller.incident, isNull);
      expect(h.reader.calls, isEmpty);
      expect(h.messaging.getTokenCalls, 0);
      expect(h.messaging.requestPermissionCalls, 0);
      expect(h.messaging.setAutoInitCalls, 0);
      expect(h.scope.enrollment.isRegistered, false);
    },
  );

  testWidgets(
    'foreground Open displays only verified incident and discards remote text',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: h.scope));
      await _pump(tester);
      h.messaging.foregroundController.add(_message);
      await _pump(tester);
      await tester.ensureVisible(find.byKey(const Key('emergency-open')));
      await tester.tap(find.byKey(const Key('emergency-open')));
      await _pump(tester);
      expect(find.text('Emergency incident'), findsOneWidget);
      expect(find.text('Patient: patient-fixture'), findsOneWidget);
      expect(find.text('UNTRUSTED-MESSAGE-TITLE'), findsNothing);
      expect(find.text('UNTRUSTED-MESSAGE-BODY'), findsNothing);
      expect(h.reader.calls, [_uid]);
      h.controller.closeIncident();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('emergency incident fits a narrow enlarged-text screen', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await tester.binding.setSurfaceSize(const Size(360, 440));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: h.scope));
    await _pump(tester);
    h.messaging.openedController.add(_message);
    await _pump(tester);
    await tester.ensureVisible(find.text('Emergency incident'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    h.controller.closeIncident();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('notification tap survives resume before profile verification', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      if (binding.lifecycleState == AppLifecycleState.paused) {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      }
      if (binding.lifecycleState == AppLifecycleState.hidden) {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      }
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: h.scope));
    await _pump(tester);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

    void emitProfile({required bool fromCache}) {
      h.profiles.emitObservation(
        _uid,
        AccountProfileObservation.present(
          profile: h.profiles.profiles[_uid]!,
          isFromCache: fromCache,
          hasPendingWrites: false,
        ),
      );
    }

    emitProfile(fromCache: true);
    await _pump(tester);
    expect(find.text('Emergency alerts'), findsNothing);
    h.messaging.openedController.add(_message);
    await _pump(tester);
    expect(h.reader.calls, isEmpty);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _pump(tester);
    expect(h.reader.calls, isEmpty);

    emitProfile(fromCache: false);
    await _pump(tester);
    expect(h.reader.calls, [_uid]);
    expect(h.controller.phase, AuthenticatedEmergencyPhase.visible);
    h.controller.closeIncident();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('background tap is deduplicated', (tester) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    h.messaging.openedController.add(_message);
    await _pump(tester);
    expect(h.controller.phase, AuthenticatedEmergencyPhase.visible);
    h.messaging.openedController.add(_message);
    await _pump(tester);
    expect(h.reader.calls.length, 1);
    h.controller.closeIncident();
  });

  testWidgets(
    'cold-start tap waits for real account readiness without reenrollment',
    (tester) async {
      final h = _Harness(signedIn: false, initialTap: true);
      addTearDown(h.dispose);
      await _pump(tester);
      expect(h.reader.calls, isEmpty);
      expect(h.controller.phase, AuthenticatedEmergencyPhase.waitingForAccount);
      await h.scope.authSession.signIn(
        email: 'synthetic@example.invalid',
        password: 'synthetic-password',
      );
      await _pump(tester);
      expect(h.controller.phase, AuthenticatedEmergencyPhase.visible);
      expect(h.scope.enrollment.isRegistered, false);
      expect(h.messaging.getTokenCalls, 0);
      h.controller.closeIncident();
    },
  );

  testWidgets(
    'malformed and enrollment challenge messages never become emergency opens',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      for (final data in [
        <String, String>{
          'type': 'efrps_enrollment_challenge',
          'proof': 'SECRET',
        },
        {..._message.data, 'url': 'https://example.invalid'},
        {..._message.data, 'linkId': '../bad'},
      ]) {
        h.messaging.openedController.add(
          PushRemoteMessage(messageId: null, data: data),
        );
      }
      await _pump(tester);
      expect(h.reader.calls, isEmpty);
      expect(h.controller.banner, isNull);
    },
  );

  testWidgets('non-caretaker cannot open an alert', (tester) async {
    final h = _Harness(role: AccountRole.patient);
    addTearDown(h.dispose);
    await _pump(tester);
    h.messaging.openedController.add(_message);
    await _pump(tester);
    expect(h.reader.calls, isEmpty);
    expect(h.controller.incident, isNull);
  });

  testWidgets('signout immediately clears details and fences a late fetch', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    final pending = Completer<AuthorizedEmergencyIncident>();
    h.reader.pending = pending;
    h.messaging.openedController.add(_message);
    await _pump(tester);
    await h.scope.authSession.signOut();
    await _pump(tester);
    pending.complete(_incident());
    await _pump(tester);
    expect(h.controller.incident, isNull);
    expect(h.controller.banner, isNull);
    await h.scope.authSession.signIn(
      email: 'synthetic@example.invalid',
      password: 'synthetic-password',
    );
    await _pump(tester);
    expect(h.reader.calls.length, 1);
  });

  testWidgets(
    'periodic refresh retains details until success or access failure',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: h.scope));
      await _pump(tester);
      h.messaging.openedController.add(_message);
      await _pump(tester);
      for (final succeeds in [true, false]) {
        final pending = Completer<AuthorizedEmergencyIncident>();
        h.reader.pending = pending;
        await tester.pump(const Duration(seconds: 5));
        await _pump(tester);
        expect(find.text('Incident: fall-fixture'), findsOneWidget);
        expect(find.text('Checking current incident access…'), findsNothing);
        if (succeeds) {
          pending.complete(_incident());
        } else {
          pending.completeError(const EmergencyIncidentReadFailure());
        }
        await _pump(tester);
      }
      expect(find.text('Incident: fall-fixture'), findsNothing);
      expect(h.controller.phase, AuthenticatedEmergencyPhase.unavailable);
    },
  );

  testWidgets('signout clears retained details and fences a late refresh', (
    tester,
  ) async {
    final h = _Harness();
    h.reader.response = _withHospital();
    addTearDown(h.dispose);
    await _pump(tester);
    h.messaging.openedController.add(_message);
    await _pump(tester);
    final pending = Completer<AuthorizedEmergencyIncident>();
    h.reader.pending = pending;
    await tester.pump(const Duration(seconds: 5));
    expect(h.controller.incident, isNotNull);
    expect(h.controller.incident!.hospital, isNotNull);
    await h.scope.authSession.signOut();
    await _pump(tester);
    expect(h.controller.incident, isNull);
    pending.complete(
      parseAuthorizedEmergencyIncident(
        _withHospital(),
        uid: _uid,
        payload: _payload,
      ),
    );
    await _pump(tester);
    expect(h.controller.incident, isNull);
  });

  testWidgets(
    'caretaker refresh displays hospital handoff and dispatch then clears revoked details',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final preparing = _withHospital();
      final initial = preparing['hospital'] as Map;
      initial['routingStatus'] = 'acknowledged';
      initial['dispatchedAt'] = null;
      (initial['latestResponse'] as Map)['status'] = 'preparing_response';
      h.reader.response = preparing;
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: h.scope));
      await _pump(tester);
      h.messaging.openedController.add(_message);
      await _pump(tester);
      expect(find.text('Assigned hospital: Care City'), findsOneWidget);
      expect(
        find.text('Latest hospital-reported response: Preparing Response'),
        findsOneWidget,
      );
      final pending = Completer<AuthorizedEmergencyIncident>();
      h.reader.pending = pending;
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Assigned hospital: Care City'), findsOneWidget);
      expect(find.text('Checking current incident access…'), findsNothing);
      final handoff = _withHospital();
      final offered = handoff['hospital'] as Map;
      offered['assignedHospital'] = {
        'id': 'hreg-care-next',
        'name': 'Care Next',
      };
      offered['routingStatus'] = 'awaiting_response';
      offered['dispatchedAt'] = null;
      (offered['latestResponse'] as Map)['status'] = 'unable_to_respond';
      pending.complete(
        parseAuthorizedEmergencyIncident(handoff, uid: _uid, payload: _payload),
      );
      await _pump(tester);
      expect(find.text('Assigned hospital: Care Next'), findsOneWidget);
      expect(find.text('Reported by: Care City'), findsOneWidget);
      final dispatched = _withHospital();
      final response = dispatched['hospital'] as Map;
      response['assignedHospital'] = {
        'id': 'hreg-care-next',
        'name': 'Care Next',
      };
      (response['latestResponse'] as Map).addAll(<String, String>{
        'hospitalId': 'hreg-care-next',
        'hospitalName': 'Care Next',
      });
      h.reader.response = dispatched;
      await tester.pump(const Duration(seconds: 5));
      await _pump(tester);
      expect(
        find.text('Latest hospital-reported response: Ambulance Dispatched'),
        findsOneWidget,
      );
      expect(
        find.text('Dispatch reported (UTC): 2026-11-09T10:00:00.000000Z'),
        findsOneWidget,
      );
      h.reader.fail = true;
      await tester.pump(const Duration(seconds: 5));
      await _pump(tester);
      expect(find.text('Assigned hospital: Care Next'), findsNothing);
      expect(find.textContaining('Dispatch reported (UTC)'), findsNothing);
      expect(h.controller.incident, isNull);
    },
  );

  testWidgets('access revocation on periodic read hides details', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    h.messaging.openedController.add(_message);
    await _pump(tester);
    expect(h.controller.incident, isNotNull);
    h.reader.fail = true;
    await tester.pump(const Duration(seconds: 5));
    await _pump(tester);
    expect(h.controller.incident, isNull);
    expect(h.controller.phase, AuthenticatedEmergencyPhase.unavailable);
  });

  testWidgets(
    'backgrounding hides details and resume rechecks before restoring',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      h.messaging.openedController.add(_message);
      await _pump(tester);
      h.controller.setForeground(false);
      expect(h.controller.incident, isNull);
      h.reader.fail = true;
      h.controller.setForeground(true);
      await _pump(tester);
      expect(h.controller.incident, isNull);
      expect(h.reader.calls.length, 2);
    },
  );

  testWidgets('profile stream failure immediately hides an open incident', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    h.messaging.openedController.add(_message);
    await _pump(tester);
    h.profiles.emitError(_uid, StateError('synthetic-private-error'));
    await _pump(tester);
    expect(h.controller.incident, isNull);
  });

  test(
    'HTTP reader binds identity and releases credential without mutation fields',
    () async {
      final credentials = _Credentials(), transport = _Transport();
      final reader = HttpEmergencyIncidentReader(
        base: Uri.parse('http://127.0.0.1:18273'),
        credentials: credentials,
        transport: transport,
      );
      final result = await reader.read(uid: _uid, payload: _payload);
      expect(result.alert.patientId, 'patient-fixture');
      expect(credentials.credential.released, true);
      expect(transport.calls.single.url.path, '/v1/emergency-incidents:read');
      final body = jsonDecode(utf8.decode(transport.calls.single.body)) as Map;
      expect(body.keys.toSet(), {
        'pushDispatchId',
        'linkId',
        'fallDocumentId',
        'viewVersion',
      });
      expect(body['viewVersion'], 2);
    },
  );

  test('HTTP reader refuses redirects and backend denials', () async {
    for (final status in [200, 401, 403, 500]) {
      final transport = _Transport()
        ..status = status
        ..redirected = status == 200;
      await expectLater(
        HttpEmergencyIncidentReader(
          base: Uri.parse('http://127.0.0.1:18273'),
          credentials: _Credentials(),
          transport: transport,
        ).read(uid: _uid, payload: _payload),
        throwsA(isA<EmergencyIncidentReadFailure>()),
      );
    }
  });

  test(
    'new HTTP reader refuses an old response instead of silently omitting hospital state',
    () async {
      final transport = _Transport()..response = _body();
      await expectLater(
        HttpEmergencyIncidentReader(
          base: Uri.parse('http://127.0.0.1:18273'),
          credentials: _Credentials(),
          transport: transport,
        ).read(uid: _uid, payload: _payload),
        throwsA(isA<EmergencyIncidentReadFailure>()),
      );
    },
  );

  test('HTTP reader rejects owner and incident mismatches', () async {
    for (final change in [
      (Map<String, dynamic> data) => data['schemaVersion'] = 1.0,
      (Map<String, dynamic> data) => data['ownerUid'] = 'other-owner',
      (Map<String, dynamic> data) => data['projectId'] = 'wrong-project',
      (Map<String, dynamic> data) =>
          (data['fall'] as Map)['patientId'] = 'other-patient',
      (Map<String, dynamic> data) =>
          (data['alert'] as Map)['linkId'] = 'other-link',
      (Map<String, dynamic> data) =>
          (data['fall'] as Map)['status'] = 'DISMISSED',
    ]) {
      final body = _body();
      change(body);
      expect(
        () => parseAuthorizedEmergencyIncident(
          body,
          uid: _uid,
          payload: _payload,
        ),
        throwsA(isA<EmergencyIncidentReadFailure>()),
      );
    }
  });

  test(
    'late credential after read timeout is released and no HTTP starts',
    () async {
      final credentials = _Credentials()
        ..pending = Completer<PushAccountCredential?>();
      final transport = _Transport();
      final reader = HttpEmergencyIncidentReader(
        base: Uri.parse('http://127.0.0.1:18273'),
        credentials: credentials,
        transport: transport,
        timeout: const Duration(milliseconds: 10),
      );
      await expectLater(
        reader.read(uid: _uid, payload: _payload),
        throwsA(isA<EmergencyIncidentReadFailure>()),
      );
      credentials.pending!.complete(credentials.credential);
      await Future<void>.delayed(Duration.zero);
      expect(credentials.credential.released, true);
      expect(transport.calls, isEmpty);
    },
  );

  test(
    'changed account during credential acquisition does not start HTTP',
    () async {
      final credentials = _Credentials()
        ..pending = Completer<PushAccountCredential?>();
      final transport = _Transport();
      final future = HttpEmergencyIncidentReader(
        base: Uri.parse('http://127.0.0.1:18273'),
        credentials: credentials,
        transport: transport,
      ).read(uid: _uid, payload: _payload);
      credentials.currentUid = 'other-owner';
      credentials.pending!.complete(credentials.credential);
      await expectLater(future, throwsA(isA<EmergencyIncidentReadFailure>()));
      expect(credentials.credential.released, true);
      expect(transport.calls, isEmpty);
    },
  );
}
