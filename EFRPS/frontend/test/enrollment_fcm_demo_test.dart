import 'dart:async';
import 'dart:io';

import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_controller.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/core/push/token_fingerprint.dart';
import 'package:efrps_mobile/features/enrollment_fcm_demo/enrollment_fcm_demo_controller.dart';
import 'package:efrps_mobile/features/enrollment_fcm_demo/enrollment_fcm_demo_identity.dart';
import 'package:efrps_mobile/features/enrollment_fcm_demo/enrollment_fcm_demo_scope.dart';
import 'package:efrps_mobile/features/enrollment_fcm_demo/enrollment_fcm_demo_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _token = 'device-token-SECRET';
const _proof = 'proof-secret-value';

void _enablePush() {
  debugEmergencyAlertPushEnabledOverride = true;
  debugEmergencyAlertPushEnvironmentOverride = 'efrps-development-35b58';
  debugEmergencyAlertPushForceAndroidOverride = true;
}

void _clearPush() {
  debugEmergencyAlertPushEnabledOverride = null;
  debugEmergencyAlertPushEnvironmentOverride = null;
  debugEmergencyAlertPushForceAndroidOverride = null;
}

class _ScriptedTokens implements FcmTokenSource {
  final events = <String>[];
  PushPermissionStatus permission = PushPermissionStatus.granted;
  String? token = _token;
  String? failAt;
  Completer<String?>? tokenGate;

  @override
  Future<PushPermissionStatus> currentPermission() async => permission;

  @override
  Future<PushPermissionStatus> requestPermission() async {
    events.add('permission');
    if (failAt == 'permission') {
      throw StateError('permission failure $_token $_proof');
    }
    return permission;
  }

  @override
  bool? readPersistedAutoInit() => false;

  @override
  Future<void> setAutoInitEnabled(bool enabled) async {
    events.add('auto-$enabled');
    if (failAt == 'auto-init') {
      throw StateError('auto-init failure $_token $_proof');
    }
    if (enabled) {
      throw StateError('This probe does not enable FCM auto-init.');
    }
  }

  @override
  Future<String?> getToken() async {
    events.add('token');
    if (failAt == 'token') {
      throw StateError('token failure $_token $_proof');
    }
    if (tokenGate != null) {
      return tokenGate!.future;
    }
    return token;
  }

  @override
  Stream<FcmObservedMessage> get onForegroundMessage => const Stream.empty();

  @override
  Stream<FcmObservedMessage> get onMessageOpenedApp => const Stream.empty();

  @override
  Future<FcmObservedMessage?> getInitialMessage() async => null;
}

class _ScriptedBackend implements ProofOfReceiptEnrollmentBackend {
  int beginCount = 0;
  int confirmCount = 0;
  final deactivateGenerations = <int>[];
  String? requestId;
  String? installationId;
  String? fingerprint;
  Completer<void>? beginGate;
  Future<EnrollmentConfirmation> Function()? confirmBehavior;

  EnrollmentChallengeView _view({
    required String requestId,
    required String installationId,
    required String fingerprint,
    required String status,
  }) {
    return EnrollmentChallengeView(
      enrollmentRequestId: requestId,
      status: status,
      projectId: 'efrps-development-35b58',
      androidAppId: kEmergencyAlertPushAndroidAppId,
      ownerUid: kEnrollmentFcmDemoOwnerUid,
      installationId: installationId,
      tokenFingerprint: fingerprint,
      challengeDigest: 'ab' * 32,
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 5)),
      attemptCount: 1,
      deliveryAccepted: status != 'pending',
      policyName: 'proposed_default',
    );
  }

  @override
  Future<EnrollmentChallengeView> begin({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
  }) async {
    beginCount += 1;
    requestId = enrollmentRequestId;
    this.installationId = installationId;
    fingerprint = tokenFingerprint(registrationToken);
    final gate = beginGate;
    if (gate != null) {
      await gate.future;
    }
    return _view(
      requestId: enrollmentRequestId,
      installationId: installationId,
      fingerprint: fingerprint!,
      status: 'pending',
    );
  }

  @override
  Future<EnrollmentChallengeView> status({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String enrollmentRequestId,
  }) async {
    return _view(
      requestId: enrollmentRequestId,
      installationId: installationId,
      fingerprint: fingerprint ?? 'cd' * 32,
      status: 'pending',
    );
  }

  @override
  Future<EnrollmentConfirmation> confirm({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
    required String proof,
  }) {
    confirmCount += 1;
    final custom = confirmBehavior;
    if (custom != null) {
      return custom();
    }
    return Future<EnrollmentConfirmation>.value(
      EnrollmentConfirmation(
        registrationDocId: 'reg-demo-1',
        ownerUid: kEnrollmentFcmDemoOwnerUid,
        projectId: projectId,
        androidAppId: androidAppId,
        installationId: installationId,
        bindingGeneration: 1,
        active: true,
        enrollmentRequestId: enrollmentRequestId,
        duplicate: false,
      ),
    );
  }

  @override
  Future<EnrollmentDeactivateResult> deactivate({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required int bindingGeneration,
  }) async {
    deactivateGenerations.add(bindingGeneration);
    return EnrollmentDeactivateResult(
      deactivated: true,
      outcome: 'deactivated',
      bindingGeneration: bindingGeneration,
    );
  }
}

Future<EnrollmentFcmDemoScope> _pumpScope(
  WidgetTester tester, {
  required _ScriptedBackend backend,
  required _ScriptedTokens tokens,
  required StreamController<Map<String, String>> messages,
  Duration operationTimeout = const Duration(seconds: 12),
}) async {
  _controllers.add(messages);
  final scope = EnrollmentFcmDemoScope.inject(
    backend: backend,
    tokens: tokens,
    messages: messages.stream,
    operationTimeout: operationTimeout,
  );
  await tester.pumpWidget(
    MaterialApp(home: EnrollmentFcmDemoScreen(scope: scope)),
  );
  await tester.pump();
  await tester.pump();
  return scope;
}

Map<String, String> _message(_ScriptedBackend backend, {String? requestId}) {
  return {
    'type': kEnrollmentChallengeMessageType,
    'projectId': 'efrps-development-35b58',
    'androidAppId': kEmergencyAlertPushAndroidAppId,
    'ownerUid': kEnrollmentFcmDemoOwnerUid,
    'installationId': backend.installationId!,
    'enrollmentRequestId': requestId ?? backend.requestId!,
    'tokenFingerprint': backend.fingerprint!,
    'proof': _proof,
  };
}

final List<StreamController<Map<String, String>>> _controllers =
    <StreamController<Map<String, String>>>[];

void main() {
  tearDown(() async {
    _clearPush();
    for (final controller in _controllers) {
      await controller.close();
    }
    _controllers.clear();
  });

  testWidgets('banner explains the injected identity and emulator storage', (
    tester,
  ) async {
    final scope = await _pumpScope(
      tester,
      backend: _ScriptedBackend(),
      tokens: _ScriptedTokens(),
      messages: StreamController<Map<String, String>>.broadcast(),
    );
    addTearDown(scope.dispose);
    expect(find.text(kEnrollmentFcmDemoBanner), findsOneWidget);
    expect(find.textContaining('Firestore emulator'), findsOneWidget);
    expect(
      find.textContaining('does not sign in to production Auth'),
      findsOneWidget,
    );
    expect(find.text('Not registered'), findsOneWidget);
  });

  testWidgets('enrollment stays off until the button and ignores stray data', (
    tester,
  ) async {
    _enablePush();
    final backend = _ScriptedBackend();
    final tokens = _ScriptedTokens();
    final messages = StreamController<Map<String, String>>.broadcast();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: tokens,
      messages: messages,
    );
    addTearDown(scope.dispose);
    addTearDown(messages.close);

    messages.add({
      'type': kEnrollmentChallengeMessageType,
      'projectId': 'efrps-development-35b58',
      'androidAppId': kEmergencyAlertPushAndroidAppId,
      'ownerUid': kEnrollmentFcmDemoOwnerUid,
      'installationId': 'inst-unsolicited',
      'enrollmentRequestId': 'req-unsolicited',
      'tokenFingerprint': 'ab' * 32,
      'proof': _proof,
    });
    await tester.pump();

    expect(tokens.events, isEmpty);
    expect(backend.beginCount, 0);
    expect(backend.confirmCount, 0);
    expect(find.text('Not registered'), findsOneWidget);
    expect(find.textContaining(_token), findsNothing);
    expect(find.textContaining(_proof), findsNothing);
    expect(find.textContaining('mock:'), findsNothing);
  });

  testWidgets('the button turns auto-init off before it reads a token', (
    tester,
  ) async {
    _enablePush();
    final backend = _ScriptedBackend();
    final tokens = _ScriptedTokens();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: tokens,
      messages: StreamController<Map<String, String>>.broadcast(),
    );
    addTearDown(scope.dispose);

    await tester.tap(find.byKey(const Key('start-enrollment')));
    await tester.pump();
    await tester.pump();

    expect(tokens.events, ['auto-false', 'permission', 'token']);
    expect(backend.beginCount, 1);
    expect(scope.enrollment.state.phase, ProofOfReceiptEnrollmentPhase.pending);
  });

  testWidgets('pending is visible before begin returns', (tester) async {
    _enablePush();
    final backend = _ScriptedBackend()..beginGate = Completer<void>();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: _ScriptedTokens(),
      messages: StreamController<Map<String, String>>.broadcast(),
    );
    addTearDown(scope.dispose);
    addTearDown(() {
      if (!backend.beginGate!.isCompleted) {
        backend.beginGate!.complete();
      }
    });

    await tester.tap(find.byKey(const Key('start-enrollment')));
    await tester.pump();
    await tester.pump();

    expect(backend.beginCount, 1);
    expect(find.text('Phase: pending'), findsOneWidget);
    expect(find.text('Not registered'), findsOneWidget);

    backend.beginGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(scope.enrollment.state.phase, ProofOfReceiptEnrollmentPhase.pending);
  });

  for (final stage in ['auto-init', 'permission', 'token']) {
    testWidgets('$stage failure is sanitized and the button can be retried', (
      tester,
    ) async {
      _enablePush();
      final backend = _ScriptedBackend();
      final tokens = _ScriptedTokens()..failAt = stage;
      final scope = await _pumpScope(
        tester,
        backend: backend,
        tokens: tokens,
        messages: StreamController<Map<String, String>>.broadcast(),
      );
      addTearDown(scope.dispose);

      await tester.tap(find.byKey(const Key('start-enrollment')));
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(backend.beginCount, 0);
      expect(scope.demo.busy, isFalse);
      expect(find.text(kEnrollmentFcmDemoStartFailedMessage), findsOneWidget);
      expect(find.text('Not registered'), findsOneWidget);
      expect(find.textContaining(_token), findsNothing);
      expect(find.textContaining(_proof), findsNothing);

      tokens.failAt = null;
      await tester.tap(find.byKey(const Key('start-enrollment')));
      await tester.pump();
      await tester.pump();
      expect(backend.beginCount, 1);
    });
  }

  testWidgets('stalled token times out and a late token cannot begin', (
    tester,
  ) async {
    _enablePush();
    final backend = _ScriptedBackend();
    final tokens = _ScriptedTokens()..tokenGate = Completer<String?>();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: tokens,
      messages: StreamController<Map<String, String>>.broadcast(),
    );
    addTearDown(scope.dispose);

    await tester.tap(find.byKey(const Key('start-enrollment')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));

    expect(scope.demo.busy, isFalse);
    expect(backend.beginCount, 0);
    expect(find.text(kEnrollmentFcmDemoStartFailedMessage), findsOneWidget);
    tokens.tokenGate!.complete(_token);
    await tester.pump();
    await tester.pump();
    expect(backend.beginCount, 0);
    expect(find.text('Not registered'), findsOneWidget);
  });

  testWidgets('a mismatched or extra-key challenge cannot register', (
    tester,
  ) async {
    _enablePush();
    final backend = _ScriptedBackend();
    final messages = StreamController<Map<String, String>>.broadcast();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: _ScriptedTokens(),
      messages: messages,
    );
    addTearDown(scope.dispose);
    addTearDown(messages.close);

    await tester.tap(find.byKey(const Key('start-enrollment')));
    await tester.pump();
    await tester.pump();

    messages.add(_message(backend, requestId: 'different-request'));
    await tester.pump();
    final mismatched = Map<String, String>.from(_message(backend));
    mismatched['url'] = 'https://example.invalid/open';
    messages.add(mismatched);
    await tester.pump();

    expect(backend.confirmCount, 0);
    expect(find.text('Not registered'), findsOneWidget);
    expect(find.text('Registered'), findsNothing);
  });

  testWidgets('a matching foreground challenge confirms once', (tester) async {
    _enablePush();
    final backend = _ScriptedBackend();
    final messages = StreamController<Map<String, String>>.broadcast();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: _ScriptedTokens(),
      messages: messages,
    );
    addTearDown(scope.dispose);
    addTearDown(messages.close);

    await tester.tap(find.byKey(const Key('start-enrollment')));
    await tester.pump();
    await tester.pump();
    messages.add(_message(backend));
    await tester.pump();
    await tester.pump();

    expect(backend.confirmCount, 1);
    expect(find.text('Registered'), findsOneWidget);
    expect(find.text('Generation: 1'), findsOneWidget);
    expect(find.text('Active: true'), findsOneWidget);
    expect(find.textContaining(_token), findsNothing);
    expect(find.textContaining(_proof), findsNothing);
    expect(find.textContaining('mock:'), findsNothing);
  });

  testWidgets('sign-out deactivates the exact generation', (tester) async {
    _enablePush();
    final backend = _ScriptedBackend();
    final messages = StreamController<Map<String, String>>.broadcast();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: _ScriptedTokens(),
      messages: messages,
    );
    addTearDown(scope.dispose);
    addTearDown(messages.close);

    await tester.tap(find.byKey(const Key('start-enrollment')));
    await tester.pump();
    await tester.pump();
    messages.add(_message(backend));
    await tester.pump();
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('sign-out-test-identity')));
    await tester.tap(find.byKey(const Key('sign-out-test-identity')));
    await tester.pump();
    await tester.pump();

    expect(backend.deactivateGenerations, [1]);
    expect(find.text('Not registered'), findsOneWidget);
    expect(find.text('Registered'), findsNothing);
  });

  testWidgets('an unresolved confirmation is not shown as registered', (
    tester,
  ) async {
    _enablePush();
    final backend = _ScriptedBackend()
      ..confirmBehavior = () => Completer<EnrollmentConfirmation>().future;
    final messages = StreamController<Map<String, String>>.broadcast();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: _ScriptedTokens(),
      messages: messages,
    );
    addTearDown(scope.dispose);
    addTearDown(messages.close);

    await tester.tap(find.byKey(const Key('start-enrollment')));
    await tester.pump();
    await tester.pump();
    messages.add(_message(backend));
    await tester.pump();
    await tester.pump(const Duration(seconds: 12));

    expect(
      scope.enrollment.state.unresolvedOperations.map((item) => item.reason),
      contains('confirmation_unresolved'),
    );
    expect(find.text(kEnrollmentCleanupUncertainMessage), findsOneWidget);
    expect(find.text('Not registered'), findsOneWidget);
    expect(find.text('Registered'), findsNothing);
  });

  testWidgets('the default-off flag does not request a token or begin', (
    tester,
  ) async {
    final backend = _ScriptedBackend();
    final tokens = _ScriptedTokens();
    final scope = await _pumpScope(
      tester,
      backend: backend,
      tokens: tokens,
      messages: StreamController<Map<String, String>>.broadcast(),
    );
    addTearDown(scope.dispose);

    await tester.tap(find.byKey(const Key('start-enrollment')));
    await tester.pump();
    await tester.pump();

    expect(tokens.events, isEmpty);
    expect(backend.beginCount, 0);
    expect(backend.confirmCount, 0);
    expect(find.text(kEnrollmentFcmDemoOffMessage), findsOneWidget);
    expect(find.text('Not registered'), findsOneWidget);
  });

  test('demo entrypoint stays off the normal app targets', () {
    final entry = File('lib/main_enrollment_fcm_demo.dart').readAsStringSync();
    expect(entry.contains('FirebaseMessaging.onMessage'), isTrue);
    expect(entry.contains('onMessageOpenedApp'), isFalse);
    expect(entry.contains('getInitialMessage'), isFalse);
    expect(entry.contains('FirebaseAuth'), isFalse);
    expect(entry.contains('/harness/'), isFalse);

    for (final path in [
      'lib/main.dart',
      'lib/main_emulator.dart',
      'lib/main_fcm_token_probe.dart',
      'lib/main_push_registration_android_demo.dart',
    ]) {
      expect(
        File(path).readAsStringSync().contains('enrollment_fcm_demo'),
        isFalse,
        reason: path,
      );
    }
  });
}
