import 'dart:async';

import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/features/fcm_token_probe/fcm_token_probe_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fingerprint is a short hash and hides the token', () {
    const token = 'abc';
    final fingerprint = fcmTokenFingerprint(token);
    // SHA-256("abc") begins ba7816bf8f01…
    expect(fingerprint, 'ba7816bf8f01');
    expect(fingerprint.contains(token), isFalse);
    expect(fcmTokenFingerprint(token), fingerprint);
  });

  test('startup reads permission and does not acquire a token', () async {
    final source = _FakeFcmTokenSource();
    final probe = FcmTokenProbeController(source: source);
    await probe.loadPermission();
    expect(probe.phase, FcmTokenProbePhase.idle);
    expect(probe.permission, PushPermissionStatus.notDetermined);
    expect(source.requestPermissionCalls, 0);
    expect(source.getTokenCalls, 0);
    expect(source.autoInitHistory, isEmpty);
    expect(source.persistedAutoInitReads, 1);
    probe.dispose();
  });

  test('denied permission does not enable messaging or read a token', () async {
    final source = _FakeFcmTokenSource()
      ..requestResult = PushPermissionStatus.denied;
    final probe = FcmTokenProbeController(source: source);
    await probe.acquireToken();
    expect(probe.phase, FcmTokenProbePhase.denied);
    expect(probe.tokenObtained, isFalse);
    expect(probe.fingerprint, isNull);
    expect(source.getTokenCalls, 0);
    expect(source.autoInitHistory, [false]);
    probe.dispose();
  });

  test('getToken runs while auto-init stays disabled', () async {
    final source = _FakeFcmTokenSource()
      ..persistedAutoInit = true
      ..token = 'real-looking-token-value';
    final probe = FcmTokenProbeController(source: source);
    final cleanupsAtObtained = <FcmAutoInitCleanup>[];
    probe.addListener(() {
      if (probe.phase == FcmTokenProbePhase.obtained) {
        cleanupsAtObtained.add(probe.autoInitCleanup);
      }
    });
    await probe.acquireToken();
    expect(probe.phase, FcmTokenProbePhase.obtained);
    expect(probe.persistedAutoInit, isTrue);
    expect(probe.fingerprint, fcmTokenFingerprint('real-looking-token-value'));
    expect(probe.fingerprint, isNot(contains('real-looking')));
    expect(source.autoInitHistory, [false]);
    expect(source.getTokenCalls, 1);
    expect(cleanupsAtObtained.first, FcmAutoInitCleanup.notAttempted);
    expect(probe.autoInitCleanup, FcmAutoInitCleanup.disabled);
    probe.dispose();
    expect(source.autoInitHistory, [false]);
  });

  test(
    'a hanging auto-init disable still leaves the token phase terminal',
    () async {
      final source = _FakeFcmTokenSource()..disableHang = Completer<void>();
      final probe = FcmTokenProbeController(
        source: source,
        timeout: const Duration(milliseconds: 30),
      );
      final cleanupsAtObtained = <FcmAutoInitCleanup>[];
      probe.addListener(() {
        if (probe.phase == FcmTokenProbePhase.obtained) {
          cleanupsAtObtained.add(probe.autoInitCleanup);
        }
      });
      await probe.acquireToken();
      expect(probe.phase, FcmTokenProbePhase.obtained);
      expect(probe.tokenObtained, isTrue);
      expect(cleanupsAtObtained.first, FcmAutoInitCleanup.notAttempted);
      expect(probe.autoInitCleanup, FcmAutoInitCleanup.timedOut);
      expect(source.autoInitHistory, [false]);
      probe.dispose();
    },
  );

  test('a late auto-init disable cannot change a newer attempt', () async {
    final source = _FakeFcmTokenSource();
    final firstDisable = Completer<void>();
    source.disableHang = firstDisable;
    final probe = FcmTokenProbeController(
      source: source,
      timeout: const Duration(seconds: 2),
    );
    final first = probe.acquireToken();
    await source.untilDisableStarted();
    expect(probe.phase, FcmTokenProbePhase.obtained);
    final firstFingerprint = probe.fingerprint;
    source.disableHang = null;
    source.token = 'second-token-value';
    await probe.acquireToken();
    final secondFingerprint = probe.fingerprint;
    firstDisable.complete();
    await first;
    expect(secondFingerprint, fcmTokenFingerprint('second-token-value'));
    expect(probe.fingerprint, secondFingerprint);
    expect(probe.fingerprint, isNot(firstFingerprint));
    expect(probe.phase, FcmTokenProbePhase.obtained);
    expect(source.autoInitHistory.every((enabled) => enabled == false), isTrue);
    probe.dispose();
  });

  test('a failing auto-init disable still leaves a terminal phase', () async {
    final source = _FakeFcmTokenSource()
      ..disableError = StateError('disable-secret');
    final probe = FcmTokenProbeController(source: source);
    await probe.acquireToken();
    expect(probe.phase, FcmTokenProbePhase.obtained);
    expect(probe.tokenObtained, isTrue);
    expect(probe.autoInitCleanup, FcmAutoInitCleanup.failed);
    expect(probe.failure, isNull);
    expect(source.autoInitHistory, [false]);
    probe.dispose();
  });

  test('token failure is bounded and does not claim success', () async {
    final source = _FakeFcmTokenSource()
      ..tokenError = StateError('secret-token');
    final probe = FcmTokenProbeController(source: source);
    await probe.acquireToken();
    expect(probe.phase, FcmTokenProbePhase.failed);
    expect(probe.tokenObtained, isFalse);
    expect(probe.failure, 'Token request failed.');
    expect(probe.failure, isNot(contains('secret-token')));
    expect(source.autoInitHistory, [false]);
    probe.dispose();
  });

  test('a token that arrives after dispose is not a success', () async {
    final source = _FakeFcmTokenSource();
    final firstToken = Completer<String?>();
    source.tokenGate = firstToken.future;
    final probe = FcmTokenProbeController(source: source);
    final first = probe.acquireToken();
    await source.untilGetTokenStarted();
    probe.dispose();
    firstToken.complete('stale-secret-token');
    await first;
    expect(probe.tokenObtained, isFalse);
    expect(probe.fingerprint, isNull);
    expect(source.autoInitHistory, isEmpty);
  });

  testWidgets('the screen waits for the button', (tester) async {
    final source = _FakeFcmTokenSource();
    final probe = FcmTokenProbeController(source: source);
    await tester.pumpWidget(
      MaterialApp(
        home: FcmTokenProbeScreen(
          projectId: kFcmTokenProbeProjectId,
          controller: probe,
        ),
      ),
    );
    await tester.pump();
    expect(find.text(kFcmTokenProbeBanner), findsOneWidget);
    expect(
      find.text('Firebase project: $kFcmTokenProbeProjectId'),
      findsOneWidget,
    );
    expect(find.text('Status: Waiting for the button'), findsOneWidget);
    expect(source.getTokenCalls, 0);
    expect(source.requestPermissionCalls, 0);

    await tester.tap(find.text('Obtain FCM token'));
    await tester.pumpAndSettle();
    expect(probe.tokenObtained, isTrue);
    expect(find.textContaining('Token available'), findsOneWidget);
    expect(find.textContaining('may be cached'), findsWidgets);
    expect(find.textContaining('real-token'), findsNothing);
    probe.dispose();
  });
}

class _FakeFcmTokenSource implements FcmTokenSource {
  PushPermissionStatus current = PushPermissionStatus.notDetermined;
  PushPermissionStatus requestResult = PushPermissionStatus.granted;
  String? token = 'real-token-value';
  Object? tokenError;
  Future<String?>? tokenGate;
  bool? persistedAutoInit = false;
  Completer<void>? disableHang;
  Object? disableError;

  int requestPermissionCalls = 0;
  int getTokenCalls = 0;
  int persistedAutoInitReads = 0;
  final List<bool> autoInitHistory = <bool>[];
  Completer<void>? _getTokenStarted;
  Completer<void>? _disableStarted;

  Future<void> untilGetTokenStarted() {
    _getTokenStarted ??= Completer<void>();
    return _getTokenStarted!.future;
  }

  Future<void> untilDisableStarted() {
    _disableStarted ??= Completer<void>();
    return _disableStarted!.future;
  }

  @override
  Future<PushPermissionStatus> currentPermission() async => current;

  @override
  Future<PushPermissionStatus> requestPermission() async {
    requestPermissionCalls += 1;
    current = requestResult;
    return requestResult;
  }

  @override
  bool? readPersistedAutoInit() {
    persistedAutoInitReads += 1;
    return persistedAutoInit;
  }

  @override
  Future<void> setAutoInitEnabled(bool enabled) {
    autoInitHistory.add(enabled);
    _disableStarted?.complete();
    _disableStarted = null;
    final error = disableError;
    if (error != null) {
      return Future<void>.error(error);
    }
    final hang = disableHang;
    if (!enabled && hang != null) {
      disableHang = null;
      return hang.future;
    }
    return Future<void>.value();
  }

  @override
  Future<String?> getToken() {
    getTokenCalls += 1;
    _getTokenStarted?.complete();
    final gate = tokenGate;
    if (gate != null) {
      return gate;
    }
    final error = tokenError;
    if (error != null) {
      return Future<String?>.error(error);
    }
    return Future<String?>.value(token);
  }
}
