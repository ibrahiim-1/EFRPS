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
    expect(probe.canCopyToken, isFalse);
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

  test('copy sends the token only while this attempt holds one', () async {
    final source = _FakeFcmTokenSource()..token = 'console-token-value';
    final clipboard = _FakeClipboard();
    final probe = FcmTokenProbeController(source: source, clipboard: clipboard);
    expect(probe.canCopyToken, isFalse);
    expect(await probe.copyToken(), isFalse);
    expect(clipboard.values, isEmpty);

    await probe.acquireToken();
    expect(probe.canCopyToken, isTrue);
    expect(await probe.copyToken(), isTrue);
    expect(clipboard.values, ['console-token-value']);
    expect(probe.fingerprint, isNot(contains('console-token')));
    expect(probe.failure, isNot(contains('console-token')));

    probe.dispose();
    expect(await probe.copyToken(), isFalse);
    expect(clipboard.values, ['console-token-value']);
  });

  test('a late copy cannot mark a newer attempt as copied', () async {
    final source = _FakeFcmTokenSource()..token = 'first-token-value';
    final clipboard = _FakeClipboard()..hang = Completer<void>();
    final probe = FcmTokenProbeController(source: source, clipboard: clipboard);
    await probe.acquireToken();
    final started = clipboard.untilStarted();
    final firstCopy = probe.copyToken();
    await started;
    source.token = 'second-token-value';
    source.disableHang = null;
    await probe.acquireToken();
    clipboard.completeHang();
    expect(await firstCopy, isFalse);
    expect(probe.tokenCopied, isFalse);
    expect(probe.fingerprint, fcmTokenFingerprint('second-token-value'));
    probe.dispose();
  });

  test('a null cold start is not an open', () async {
    final source = _FakeFcmTokenSource();
    final probe = FcmTokenProbeController(source: source);
    await probe.startDeliveryObservation();
    expect(probe.openedFromTestNotification, isFalse);
    expect(probe.openedReceipt, isNull);
    expect(source.initialMessageCalls, 1);
    probe.dispose();
  });

  test('a supplied cold-start message is an open', () async {
    final when = DateTime.utc(2026, 10, 18, 1, 2, 3);
    final source = _FakeFcmTokenSource()
      ..initialMessage = const FcmObservedMessage(
        messageId: 'cold-1',
        title: 'EFRPS test',
        body: 'Notification delivery test only.',
      );
    final probe = FcmTokenProbeController(source: source, clock: () => when);
    await probe.startDeliveryObservation();
    expect(probe.openedFromTestNotification, isTrue);
    expect(probe.openedReceipt!.kind, FcmDeliveryKind.openedFromColdStart);
    expect(probe.openedReceipt!.messageId, 'cold-1');
    expect(probe.openedReceipt!.title, 'EFRPS test');
    expect(probe.openedReceipt!.body, 'Notification delivery test only.');
    expect(probe.openedReceipt!.receivedAt, when);
    expect(probe.foregroundReceipts, isEmpty);
    probe.dispose();
  });

  test('a foreground message is receipt evidence and not an open', () async {
    final when = DateTime.utc(2026, 10, 18, 1, 2, 4);
    final source = _FakeFcmTokenSource();
    final probe = FcmTokenProbeController(source: source, clock: () => when);
    await probe.startDeliveryObservation();
    source.foreground.add(
      const FcmObservedMessage(
        messageId: 'fg-1',
        title: 'EFRPS test',
        body: 'Notification delivery test only.',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(probe.foregroundReceipts, hasLength(1));
    expect(probe.foregroundReceipts.single.messageId, 'fg-1');
    expect(probe.foregroundReceipts.single.receivedAt, when);
    expect(probe.foregroundReceipts.single.kind, FcmDeliveryKind.foreground);
    expect(probe.openedFromTestNotification, isFalse);
    probe.dispose();
  });

  test('a background tap is an open only after a message arrives', () async {
    final source = _FakeFcmTokenSource();
    final probe = FcmTokenProbeController(source: source);
    await probe.startDeliveryObservation();
    expect(probe.openedFromTestNotification, isFalse);
    source.opened.add(
      const FcmObservedMessage(
        messageId: 'open-1',
        title: 'EFRPS test',
        body: 'Notification delivery test only.',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(probe.openedFromTestNotification, isTrue);
    expect(probe.openedReceipt!.kind, FcmDeliveryKind.openedFromBackground);
    expect(probe.openedReceipt!.messageId, 'open-1');
    probe.dispose();
  });

  test('stale delivery callbacks do not record a message', () async {
    final source = _FakeFcmTokenSource();
    final gate = Completer<FcmObservedMessage?>();
    source.initialGate = gate.future;
    final probe = FcmTokenProbeController(source: source);
    final pending = probe.startDeliveryObservation();
    await Future<void>.delayed(Duration.zero);
    probe.dispose();
    source.foreground.add(
      const FcmObservedMessage(messageId: 'stale-fg', title: 'secret-title'),
    );
    source.opened.add(
      const FcmObservedMessage(messageId: 'stale-open', title: 'secret-title'),
    );
    gate.complete(
      const FcmObservedMessage(messageId: 'stale-cold', title: 'secret-title'),
    );
    await pending;
    expect(probe.openedFromTestNotification, isFalse);
    expect(probe.foregroundReceipts, isEmpty);
    expect(source.foreground.hasListener, isFalse);
    expect(source.opened.hasListener, isFalse);
  });

  test('a second observation cancels the previous subscriptions', () async {
    final source = _FakeFcmTokenSource();
    final probe = FcmTokenProbeController(source: source);
    await probe.startDeliveryObservation();
    await probe.startDeliveryObservation();
    expect(source.foregroundCancelCount, 1);
    expect(source.openedCancelCount, 1);
    expect(source.foreground.hasListener, isTrue);
    expect(source.opened.hasListener, isTrue);
    probe.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(source.foreground.hasListener, isFalse);
    expect(source.opened.hasListener, isFalse);
  });

  testWidgets('the screen waits for the button', (tester) async {
    final source = _FakeFcmTokenSource();
    final clipboard = _FakeClipboard();
    final probe = FcmTokenProbeController(source: source, clipboard: clipboard);
    await tester.pumpWidget(
      MaterialApp(
        home: FcmTokenProbeScreen(
          projectId: kFcmTokenProbeProjectId,
          controller: probe,
        ),
      ),
    );
    await tester.pump();
    expect(find.text(kFcmDeliveryTestTitle), findsOneWidget);
    expect(find.text(kFcmTokenProbeBanner), findsOneWidget);
    expect(find.text(kFcmOpenedFromTestNotification), findsNothing);
    expect(find.textContaining('different checks'), findsOneWidget);
    final copyButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, kFcmCopyTokenLabel),
    );
    expect(copyButton.onPressed, isNull);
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

    await tester.scrollUntilVisible(find.text(kFcmCopyTokenLabel), 200);
    final enabledCopy = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, kFcmCopyTokenLabel),
    );
    expect(enabledCopy.onPressed, isNotNull);
    await tester.tap(find.text(kFcmCopyTokenLabel));
    await tester.pump();
    expect(clipboard.values, ['real-token-value']);
    expect(find.textContaining('real-token'), findsNothing);
    expect(find.text('Token copied to the clipboard.'), findsOneWidget);

    source.foreground.add(
      const FcmObservedMessage(
        messageId: 'fg-screen',
        title: 'EFRPS test',
        body: 'Notification delivery test only.',
      ),
    );
    await tester.pump();
    await tester.scrollUntilVisible(
      find.textContaining('Message id: fg-screen'),
      200,
    );
    expect(find.textContaining('Message id: fg-screen'), findsOneWidget);
    expect(find.textContaining('Title: EFRPS test'), findsOneWidget);
    expect(
      find.textContaining('Body: Notification delivery test only.'),
      findsOneWidget,
    );
    expect(find.text(kFcmOpenedFromTestNotification), findsNothing);
    await tester.pumpAndSettle();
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
  FcmObservedMessage? initialMessage;
  Future<FcmObservedMessage?>? initialGate;
  int initialMessageCalls = 0;
  int foregroundCancelCount = 0;
  int openedCancelCount = 0;
  late final StreamController<FcmObservedMessage> foreground =
      StreamController<FcmObservedMessage>.broadcast(
        onCancel: () => foregroundCancelCount += 1,
      );
  late final StreamController<FcmObservedMessage> opened =
      StreamController<FcmObservedMessage>.broadcast(
        onCancel: () => openedCancelCount += 1,
      );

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

  @override
  Stream<FcmObservedMessage> get onForegroundMessage => foreground.stream;

  @override
  Stream<FcmObservedMessage> get onMessageOpenedApp => opened.stream;

  @override
  Future<FcmObservedMessage?> getInitialMessage() {
    initialMessageCalls += 1;
    return initialGate ?? Future<FcmObservedMessage?>.value(initialMessage);
  }
}

class _FakeClipboard implements FcmTokenClipboard {
  final List<String> values = <String>[];
  Completer<void>? hang;
  Completer<void>? _started;
  Completer<void>? _activeHang;

  Future<void> untilStarted() {
    _started ??= Completer<void>();
    return _started!.future;
  }

  void completeHang() {
    final pending = _activeHang ?? hang;
    _activeHang = null;
    hang = null;
    pending?.complete();
  }

  @override
  Future<void> copy(String value) {
    values.add(value);
    _started?.complete();
    _started = null;
    final pending = hang;
    if (pending != null) {
      _activeHang = pending;
      hang = null;
      return pending.future;
    }
    return Future<void>.value();
  }
}
