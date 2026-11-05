import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/push/authenticated_emergency_incident_reader.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_controller.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/core/push/token_fingerprint.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_app.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_config.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/existing_account_only_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/test_efrps_app.dart';

const _uid = 'uid-signed-in';
const _installation = 'auth-enroll-test-phone-v1';
const _token = 'synthetic-device-token-SECRET';
const _idToken = 'synthetic-real-account-token-SECRET';
const _proof = 'synthetic-proof-value-SECRET';

AuthenticatedEnrollmentDemoConfig _config({
  bool debug = true,
  bool android = true,
  bool enabled = true,
  String environment = 'efrps-development-35b58',
  String base = 'http://127.0.0.1:18272',
  String installation = _installation,
  String policy = 'proposed_default',
  String authEmulator = '',
  String firestoreEmulator = '',
  bool emergencyDemo = false,
}) => AuthenticatedEnrollmentDemoConfig.parse(
  debugBuild: debug,
  android: android,
  pushEnabled: enabled,
  environment: environment,
  base: base,
  installationId: installation,
  policy: policy,
  authEmulator: authEmulator,
  firestoreEmulator: firestoreEmulator,
  emergencyDemo: emergencyDemo,
);

AccountProfile _profile({AccountRole role = AccountRole.caretaker}) =>
    AccountProfile(
      uid: _uid,
      email: 'care@example.com',
      displayName: 'Existing caretaker',
      role: role,
      status: AccountStatus.active,
    );

class _User implements PushAuthUser {
  _User(this.uid);
  @override
  final String uid;
  @override
  Future<String?> idToken() async => _idToken;
}

class _Session implements PushAuthSession {
  _Session(this.auth);
  final FakeAuthService auth;
  @override
  PushAuthUser? get currentUser =>
      auth.currentIdentity == null ? null : _User(auth.currentIdentity!.uid);
}

class _Tokens implements FcmTokenSource {
  final calls = <String>[];
  @override
  Future<void> setAutoInitEnabled(bool enabled) async =>
      calls.add('auto-$enabled');
  @override
  Future<PushPermissionStatus> requestPermission() async {
    calls.add('permission');
    return PushPermissionStatus.granted;
  }

  @override
  Future<String?> getToken() async {
    calls.add('token');
    return _token;
  }

  @override
  Future<PushPermissionStatus> currentPermission() async =>
      PushPermissionStatus.granted;
  @override
  bool? readPersistedAutoInit() => false;
  @override
  Stream<FcmObservedMessage> get onForegroundMessage => const Stream.empty();
  @override
  Stream<FcmObservedMessage> get onMessageOpenedApp => const Stream.empty();
  @override
  Future<FcmObservedMessage?> getInitialMessage() async => null;
}

class _Transport implements PushBridgeTransport {
  final requests = <PushBridgeRequest>[];
  final bodies = <Map<String, dynamic>>[];
  Map<String, dynamic>? begin;
  bool failCleanup = false;

  PushBridgeResponse _json(int status, Map<String, dynamic> body) =>
      PushBridgeResponse(
        statusCode: status,
        bodyBytes: utf8.encode(jsonEncode(body)),
        redirected: false,
      );

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    requests.add(request);
    final body = jsonDecode(utf8.decode(request.body)) as Map<String, dynamic>;
    bodies.add(body);
    if (request.url.path.endsWith(':begin')) {
      begin = body;
      return _json(200, {
        for (final key in [
          'ownerUid',
          'projectId',
          'androidAppId',
          'installationId',
          'enrollmentRequestId',
        ])
          key: body[key],
        'status': 'pending',
        'tokenFingerprint': tokenFingerprint(_token),
        'challengeDigest': 'ab' * 32,
        'expiresAt': DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 5))
            .toIso8601String(),
        'attemptCount': 1,
        'deliveryAccepted': true,
        'policyName': 'proposed_default',
      });
    }
    if (request.url.path.endsWith(':confirm')) {
      return _json(200, {
        for (final key in [
          'ownerUid',
          'projectId',
          'androidAppId',
          'installationId',
          'enrollmentRequestId',
        ])
          key: body[key],
        'registrationDocId': 'cd' * 32,
        'bindingGeneration': 1,
        'active': true,
        'duplicate': false,
      });
    }
    if (request.url.path.endsWith(':deactivate')) {
      if (failCleanup) return _json(500, {'error': 'internal_failure'});
      return _json(200, {
        'deactivated': true,
        'outcome': 'deactivated',
        'bindingGeneration': body['bindingGeneration'],
      });
    }
    return _json(404, {'error': 'not_found'});
  }

  Map<String, String> challenge({String? requestId}) => {
    'type': kEnrollmentChallengeMessageType,
    'projectId': 'efrps-development-35b58',
    'androidAppId': kEmergencyAlertPushAndroidAppId,
    'ownerUid': _uid,
    'installationId': _installation,
    'enrollmentRequestId': requestId ?? begin!['enrollmentRequestId'] as String,
    'tokenFingerprint': tokenFingerprint(_token),
    'proof': _proof,
  };
}

class _UnusedIncidentReader extends Fake implements EmergencyIncidentReader {}

class _Fixture {
  _Fixture({
    bool signedIn = false,
    bool profileExists = true,
    AccountRole role = AccountRole.caretaker,
    bool emergencyDemo = false,
  }) {
    auth = FakeAuthService(
      initialIdentity: signedIn
          ? const AuthenticatedIdentity(uid: _uid, email: 'care@example.com')
          : null,
    );
    if (profileExists) profiles.profiles[_uid] = _profile(role: role);
    scope = AuthenticatedEnrollmentDemoScope.inject(
      config: emergencyDemo
          ? _config(base: 'http://127.0.0.1:18273', emergencyDemo: true)
          : _config(),
      authService: auth,
      profileService: profiles,
      credentials: SessionPushCredentialProvider(_Session(auth)),
      tokens: tokens,
      messages: messages.stream,
      transport: transport,
      emergencyReader: emergencyDemo ? _UnusedIncidentReader() : null,
      messaging: emergencyDemo ? messaging : null,
    );
  }
  late final FakeAuthService auth;
  late final AuthenticatedEnrollmentDemoScope scope;
  final profiles = FakeAccountProfileService();
  final tokens = _Tokens();
  final transport = _Transport();
  final messaging = FakePushMessagingAdapter();
  final messages = StreamController<Map<String, String>>.broadcast();
  Future<void> dispose() async {
    scope.dispose();
    await messaging.dispose();
    await messages.close();
    await profiles.dispose();
    await auth.dispose();
  }
}

class _App extends Fake implements FirebaseApp {
  _App({this.name = '[DEFAULT]', String project = 'efrps-development-35b58'})
    : options = FirebaseOptions(
        apiKey: 'synthetic-client-config',
        appId: kFcmTokenProbeAndroidAppId,
        messagingSenderId: 'synthetic-sender',
        projectId: project,
      );
  @override
  final String name;
  @override
  final FirebaseOptions options;
}

class _AuthSdk extends Fake implements FirebaseAuth {
  _AuthSdk(this.app);
  @override
  final FirebaseApp app;
  int observations = 0;
  @override
  Stream<User?> authStateChanges() {
    observations++;
    return const Stream.empty();
  }

  @override
  User? get currentUser => null;
}

class _FirestoreSdk extends Fake implements FirebaseFirestore {
  _FirestoreSdk(this.app, {this.settings = const Settings()});
  @override
  final FirebaseApp app;
  @override
  final Settings settings;
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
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
    'configuration requires Android debug, enabled real project and explicit policy',
    () {
      for (final parse in [
        () => _config(debug: false),
        () => _config(android: false),
        () => _config(enabled: false),
        () => _config(environment: 'demo-efrps-accounts'),
        () => _config(policy: ''),
        () => _config(policy: 'test'),
        () => _config(authEmulator: '127.0.0.1:9260'),
        () => _config(firestoreEmulator: '127.0.0.1:8280'),
      ]) {
        expect(parse, throwsA(isA<AuthenticatedEnrollmentDemoRefused>()));
      }
    },
  );

  for (final base in [
    '',
    'http://127.0.0.1',
    'http://localhost:18272',
    'https://127.0.0.1:18272',
    'http://127.0.0.1:18270',
    'http://127.0.0.1:18271',
    'http://127.0.0.1:8280',
    'http://127.0.0.1:8270',
    'http://127.0.0.1:4473',
    'http://127.0.0.1:4573',
    'http://192.168.1.2:18272',
    'http://user:secret@127.0.0.1:18272',
    'http://127.0.0.1:18272/harness',
    'http://127.0.0.1:18272?token=secret',
    'http://127.0.0.1:18272#fragment',
  ]) {
    test('destination refuses $base before a composition exists', () {
      expect(
        () => _config(base: base),
        throwsA(isA<AuthenticatedEnrollmentDemoRefused>()),
      );
    });
  }

  test('single-phone installation identity must be explicit and stable', () {
    for (final id in [
      '',
      'generic-id',
      'auth-enroll-bad/id',
      ' auth-enroll-phone',
    ]) {
      expect(
        () => _config(installation: id),
        throwsA(isA<AuthenticatedEnrollmentDemoRefused>()),
      );
    }
    expect(_config().installationId, _config().installationId);
    expect(
      _config(base: 'http://127.0.0.1:18272/').destination.baseUri.toString(),
      'http://127.0.0.1:18272',
    );
  });

  test(
    'Firebase metadata and profile endpoint cannot select a named or emulator app',
    () {
      final config = _config();
      for (final source in [
        ('[DEFAULT]', 'other-project', kFcmTokenProbeAndroidAppId),
        ('named-emulator', kFcmTokenProbeProjectId, kFcmTokenProbeAndroidAppId),
        ('[DEFAULT]', kFcmTokenProbeProjectId, 'wrong-app-id'),
      ]) {
        expect(
          () => config.requireFirebaseApp(
            name: source.$1,
            project: source.$2,
            appId: source.$3,
          ),
          throwsA(isA<AuthenticatedEnrollmentDemoRefused>()),
        );
      }
      for (final host in [
        '127.0.0.1:8280',
        'localhost:8280',
        'other.example',
      ]) {
        expect(
          () => config.requireLiveProfileEndpoint(host: host, sslEnabled: true),
          throwsA(isA<AuthenticatedEnrollmentDemoRefused>()),
        );
      }
      expect(
        () => config.requireLiveProfileEndpoint(host: null, sslEnabled: false),
        throwsA(isA<AuthenticatedEnrollmentDemoRefused>()),
      );
      config.requireLiveProfileEndpoint(host: null, sslEnabled: null);
      config.requireLiveProfileEndpoint(
        host: 'firestore.googleapis.com',
        sslEnabled: true,
      );
    },
  );

  test('SDK factory validates all explicit clients before observing auth', () {
    final app = _App();
    final auth = _AuthSdk(app);
    final tokens = _Tokens();
    expect(
      () => AuthenticatedEnrollmentDemoScope.firebase(
        config: _config(),
        app: app,
        auth: auth,
        firestore: _FirestoreSdk(
          app,
          settings: const Settings(host: '127.0.0.1:8280', sslEnabled: false),
        ),
        tokens: tokens,
        messages: const Stream.empty(),
      ),
      throwsA(isA<AuthenticatedEnrollmentDemoRefused>()),
    );
    expect(auth.observations, 0);
    expect(tokens.calls, isEmpty);
    final otherAuth = _AuthSdk(_App(name: 'another-app'));
    expect(
      () => AuthenticatedEnrollmentDemoScope.firebase(
        config: _config(),
        app: app,
        auth: otherAuth,
        firestore: _FirestoreSdk(app),
        tokens: tokens,
        messages: const Stream.empty(),
      ),
      throwsA(isA<AuthenticatedEnrollmentDemoRefused>()),
    );
    expect(otherAuth.observations, 0);
    final scope = AuthenticatedEnrollmentDemoScope.firebase(
      config: _config(),
      app: app,
      auth: auth,
      firestore: _FirestoreSdk(app),
      tokens: tokens,
      messages: const Stream.empty(),
      transport: _Transport(),
    );
    expect(auth.observations, 1);
    expect(tokens.calls, isEmpty);
    scope.dispose();
  });

  test(
    'existing-account auth refuses creation and reset without delegate calls',
    () async {
      final auth = FakeAuthService();
      addTearDown(auth.dispose);
      final readOnly = ExistingAccountOnlyAuthService(auth);
      await expectLater(
        readOnly.createAccount(email: 'new@example.com', password: 'synthetic'),
        throwsA(isA<AuthException>()),
      );
      await expectLater(
        readOnly.requestPasswordReset(email: 'care@example.com'),
        throwsA(isA<AuthException>()),
      );
      expect(auth.createAccountCount, 0);
      expect(auth.lastResetEmail, isNull);
      await readOnly.signIn(email: 'care@example.com', password: 'synthetic');
      expect(auth.signInCount, 1);
      expect(readOnly.currentIdentity?.uid, _uid);
      await readOnly.signOut();
      expect(auth.signOutCount, 1);
    },
  );

  test('profile wrapper preserves reads and refuses every write', () async {
    final profiles = FakeAccountProfileService()..profiles[_uid] = _profile();
    addTearDown(profiles.dispose);
    final readOnly = ReadOnlyEnrollmentProfileService(profiles);
    const identity = AuthenticatedIdentity(
      uid: _uid,
      email: 'care@example.com',
    );
    expect(
      await readOnly.fetchOwnProfile(identity: identity),
      same(profiles.profiles[_uid]),
    );
    final observation = await readOnly
        .watchOwnProfileObservations(identity: identity)
        .first;
    expect(observation.isServerConfirmed, isTrue);
    await expectLater(
      readOnly.createInitialProfile(
        identity: identity,
        displayName: 'New',
        role: AccountRole.caretaker,
      ),
      throwsA(isA<AccountProfileException>()),
    );
    await expectLater(
      readOnly.updateDisplayName(identity: identity, displayName: 'Changed'),
      throwsA(isA<AccountProfileException>()),
    );
    expect(profiles.createInitialProfileCount, 0);
    expect(profiles.updateDisplayNameCount, 0);
    expect(profiles.profiles[_uid]?.displayName, 'Existing caretaker');
  });

  testWidgets('controlled login hides account/reset/preview write surfaces', (
    tester,
  ) async {
    final f = _Fixture();
    addTearDown(f.dispose);
    await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: f.scope));
    await _pump(tester);
    expect(find.text(kAuthenticatedEnrollmentDemoBanner), findsOneWidget);
    expect(find.text(kAuthenticatedEnrollmentDemoSources), findsOneWidget);
    for (final label in [
      'Forgot password?',
      'New to EFRPS? Create an account',
      'Register a hospital',
      'Development preview: Patient dashboard',
    ]) {
      expect(find.text(label), findsNothing);
    }
    expect(f.tokens.calls, isEmpty);
    expect(f.transport.requests, isEmpty);
  });

  testWidgets(
    'existing login through pinned HTTP confirms and cleans the exact binding',
    (tester) async {
      final f = _Fixture();
      addTearDown(f.dispose);
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: f.scope));
      await _pump(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter your email address'),
        'care@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter your password'),
        'synthetic-password',
      );
      await tester.ensureVisible(find.text('Sign in'));
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Signed-in UID: $_uid'), findsOneWidget);
      expect(f.tokens.calls, isEmpty);
      expect(f.transport.requests, isEmpty);
      await tester.ensureVisible(
        find.byKey(const Key('start-caretaker-enrollment')),
      );
      await tester.tap(find.byKey(const Key('start-caretaker-enrollment')));
      await _pump(tester);
      expect(f.tokens.calls, ['auto-false', 'permission', 'token']);
      expect(f.transport.begin?['ownerUid'], _uid);
      expect(f.transport.begin?['installationId'], _installation);
      expect(f.scope.enrollment.isRegistered, isFalse);
      f.messages.add(f.transport.challenge(requestId: 'unmatched-request'));
      await _pump(tester);
      expect(f.transport.requests.length, 1);
      f.messages.add(f.transport.challenge());
      await _pump(tester);
      expect(find.text('Device enrolled for notifications'), findsOneWidget);
      expect(find.text('Generation: 1'), findsOneWidget);
      expect(find.text('Active: true'), findsOneWidget);
      for (final secret in [_token, _idToken, _proof]) {
        expect(find.textContaining(secret), findsNothing);
      }
      await tester.ensureVisible(
        find.byKey(const Key('auth-enrollment-sign-out')),
      );
      await tester.tap(find.byKey(const Key('auth-enrollment-sign-out')));
      await tester.pumpAndSettle();
      expect(f.transport.bodies.last['bindingGeneration'], 1);
      expect(f.transport.bodies.last['ownerUid'], _uid);
      for (final request in f.transport.requests) {
        expect(request.url.host, '127.0.0.1');
        expect(request.url.port, 18272);
        expect(request.headers['Authorization'], 'Bearer $_idToken');
      }
      expect(find.text('Sign in'), findsOneWidget);
      expect(f.profiles.createInitialProfileCount, 0);
      expect(f.profiles.updateDisplayNameCount, 0);
      expect(f.auth.createAccountCount, 0);
    },
  );

  for (final exit in ['verified', 'timeout', 'sign-out', 'missing-profile']) {
    testWidgets(
      'emergency demo holds an enrolled binding during cache-only profile: $exit',
      (tester) async {
        final f = _Fixture(signedIn: true, emergencyDemo: true);
        addTearDown(f.dispose);
        await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: f.scope));
        await _pump(tester);
        await f.scope.enrollment.startEnrollment();
        f.messages.add(f.transport.challenge());
        await _pump(tester);
        expect(f.scope.enrollment.isRegistered, isTrue);

        void emitProfile({required bool fromCache}) {
          f.profiles.emitObservation(
            _uid,
            AccountProfileObservation.present(
              profile: _profile(),
              isFromCache: fromCache,
              hasPendingWrites: false,
            ),
          );
        }

        emitProfile(fromCache: true);
        await _pump(tester);
        expect(f.scope.enrollment.canStart, isFalse);
        expect(f.scope.accountSession.currentProfile, isNull);
        expect(f.transport.requests, hasLength(2));

        switch (exit) {
          case 'verified':
            await tester.pump(const Duration(seconds: 59));
            emitProfile(fromCache: false);
            await _pump(tester);
            await tester.pump(const Duration(seconds: 2));
            expect(f.scope.enrollment.isRegistered, isTrue);
            expect(f.transport.requests, hasLength(2));
          case 'timeout':
            await tester.pump(const Duration(seconds: 59));
            emitProfile(fromCache: true);
            await _pump(tester);
            expect(f.transport.requests, hasLength(2));
            await tester.pump(const Duration(seconds: 2));
          case 'sign-out':
            await f.scope.authSession.signOut();
          case 'missing-profile':
            f.profiles.emitObservation(
              _uid,
              AccountProfileObservation.missing(
                isFromCache: false,
                hasPendingWrites: false,
              ),
            );
        }
        await _pump(tester);
        if (exit != 'verified') {
          expect(f.scope.enrollment.isRegistered, isFalse);
          expect(f.transport.requests, hasLength(3));
          expect(f.transport.requests.last.url.path, endsWith(':deactivate'));
          expect(f.transport.bodies.last['bindingGeneration'], 1);
          await tester.pump(const Duration(minutes: 1));
          expect(f.transport.requests, hasLength(3));
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final reason in ['missing-profile', 'patient', 'cache-only']) {
    testWidgets('$reason cannot enroll or create a live profile', (
      tester,
    ) async {
      final f = _Fixture(
        signedIn: true,
        profileExists: reason != 'missing-profile',
        role: reason == 'patient' ? AccountRole.patient : AccountRole.caretaker,
      );
      addTearDown(f.dispose);
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: f.scope));
      await _pump(tester);
      if (reason == 'cache-only') {
        f.profiles.emitObservation(
          _uid,
          AccountProfileObservation.present(
            profile: _profile(),
            isFromCache: true,
            hasPendingWrites: false,
          ),
        );
        await _pump(tester);
      }
      expect(find.byKey(const Key('start-caretaker-enrollment')), findsNothing);
      expect(f.tokens.calls, isEmpty);
      expect(f.transport.requests, isEmpty);
      expect(f.profiles.createInitialProfileCount, 0);
      expect(f.profiles.updateDisplayNameCount, 0);
      expect(find.text('Signed-in UID: $_uid'), findsOneWidget);
    });
  }

  testWidgets(
    'cleanup uncertainty remains visible after sign-out returns to login',
    (tester) async {
      final f = _Fixture(signedIn: true);
      addTearDown(f.dispose);
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: f.scope));
      await _pump(tester);
      await f.scope.enrollment.startEnrollment();
      f.messages.add(f.transport.challenge());
      await _pump(tester);
      f.transport.failCleanup = true;
      await f.scope.authSession.signOut();
      await tester.pumpAndSettle();
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text(kEnrollmentCleanupUncertainMessage), findsOneWidget);
      expect(find.text('Device enrolled for notifications'), findsNothing);
    },
  );

  testWidgets(
    'auth stream failure keeps a usable sign-out recovery without leaking errors',
    (tester) async {
      final f = _Fixture(signedIn: true);
      addTearDown(f.dispose);
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: f.scope));
      await _pump(tester);
      f.auth.emitStreamError(StateError('synthetic-private-error-SECRET'));
      await _pump(tester);
      expect(find.byKey(const Key('auth-enrollment-sign-out')), findsOneWidget);
      expect(
        find.textContaining('synthetic-private-error-SECRET'),
        findsNothing,
      );
      await tester.ensureVisible(
        find.byKey(const Key('auth-enrollment-sign-out')),
      );
      await tester.tap(find.byKey(const Key('auth-enrollment-sign-out')));
      await tester.pumpAndSettle();
      expect(find.text('Sign in'), findsOneWidget);
      expect(f.auth.signOutCount, 1);
      expect(f.tokens.calls, isEmpty);
      expect(f.transport.requests, isEmpty);
    },
  );

  testWidgets('fresh scope keeps the selected phone installation identity', (
    tester,
  ) async {
    final installations = <dynamic>[];
    for (var run = 0; run < 2; run++) {
      final f = _Fixture(signedIn: true);
      await _pump(tester);
      await f.scope.enrollment.startEnrollment();
      installations.add(f.transport.begin?['installationId']);
      await f.dispose();
    }
    expect(installations, [_installation, _installation]);
  });

  testWidgets(
    'normal login retains account/reset actions with the default constructor',
    (tester) async {
      final app = await pumpTestEfrpsApp(tester);
      expect(find.text('Forgot password?'), findsOneWidget);
      expect(find.text('New to EFRPS? Create an account'), findsOneWidget);
      expect(find.text('Register a hospital'), findsOneWidget);
      expect(find.text(kAuthenticatedEnrollmentDemoBanner), findsNothing);
      expect(app.auth.createAccountCount, 0);
    },
  );

  testWidgets(
    'controlled login fits narrow enlarged text and keyboard-sized space',
    (tester) async {
      final f = _Fixture();
      addTearDown(f.dispose);
      await tester.binding.setSurfaceSize(const Size(360, 440));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(AuthenticatedEnrollmentDemoApp(scope: f.scope));
      await _pump(tester);
      expect(
        MediaQuery.textScalerOf(tester.element(find.text('Sign in'))).scale(10),
        15,
      );
      await tester.ensureVisible(find.text('Sign in'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'dedicated entrypoint stays foreground-only and normal entries remain unchanged',
    () {
      final entry = File(
        'lib/main_authenticated_enrollment_demo.dart',
      ).readAsStringSync();
      expect(entry, contains('FirebaseMessaging.onMessage'));
      expect(entry, contains('FirebaseAuth.instanceFor(app: app)'));
      for (final forbidden in [
        'useAuthEmulator',
        'useFirestoreEmulator',
        'onBackgroundMessage',
        'onMessageOpenedApp',
        'getInitialMessage',
        'getToken(',
        'EnrollmentFcmDemoAuth',
        '/harness/',
      ]) {
        expect(entry, isNot(contains(forbidden)));
      }
      for (final normal in [
        'main.dart',
        'main_emulator.dart',
        'main_enrollment_fcm_demo.dart',
      ]) {
        expect(
          File('lib/$normal').readAsStringSync(),
          isNot(contains('authenticated_enrollment_demo/')),
        );
      }
    },
  );
}
