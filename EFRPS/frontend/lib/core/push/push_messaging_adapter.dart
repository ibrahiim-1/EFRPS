import 'dart:async';

import 'package:flutter/foundation.dart';

/// Permission outcome for caretaker-initiated enable (no silent startup prompts).
enum PushPermissionStatus {
  granted,
  denied,
  provisional,
  notDetermined,
}

/// Minimal remote message surface used by the push controller.
@immutable
class PushRemoteMessage {
  const PushRemoteMessage({
    required this.messageId,
    required this.data,
    this.title,
    this.body,
  });

  final String? messageId;
  final Map<String, String> data;
  final String? title;
  final String? body;
}

/// Injectable messaging port. Real FCM is wrapped separately; tests use fakes.
///
/// Implementations must not enable auto-init or fetch tokens until explicitly
/// asked by the controller after backend + permission gates pass.
abstract class PushMessagingAdapter {
  Future<void> setAutoInitEnabled(bool enabled);

  Future<PushPermissionStatus> getNotificationSettings();

  /// Shows the system permission prompt only when the controller requests it.
  Future<PushPermissionStatus> requestPermission();

  Future<String?> getToken();

  Stream<String> get onTokenRefresh;

  Stream<PushRemoteMessage> get onForegroundMessage;

  Stream<PushRemoteMessage> get onMessageOpenedApp;

  Future<PushRemoteMessage?> getInitialMessage();
}

/// In-memory fake for focused tests. Tracks side effects for assertions.
class FakePushMessagingAdapter implements PushMessagingAdapter {
  bool autoInitEnabled = false;
  PushPermissionStatus settings = PushPermissionStatus.notDetermined;
  PushPermissionStatus requestResult = PushPermissionStatus.granted;
  String? token;
  PushRemoteMessage? initialMessage;

  int setAutoInitCalls = 0;
  int requestPermissionCalls = 0;
  int getTokenCalls = 0;
  final List<bool> autoInitHistory = <bool>[];

  final StreamController<String> tokenRefreshController =
      StreamController<String>.broadcast();
  final StreamController<PushRemoteMessage> foregroundController =
      StreamController<PushRemoteMessage>.broadcast();
  final StreamController<PushRemoteMessage> openedController =
      StreamController<PushRemoteMessage>.broadcast();

  @override
  Future<void> setAutoInitEnabled(bool enabled) async {
    setAutoInitCalls += 1;
    autoInitEnabled = enabled;
    autoInitHistory.add(enabled);
  }

  @override
  Future<PushPermissionStatus> getNotificationSettings() async => settings;

  @override
  Future<PushPermissionStatus> requestPermission() async {
    requestPermissionCalls += 1;
    settings = requestResult;
    return requestResult;
  }

  @override
  Future<String?> getToken() async {
    getTokenCalls += 1;
    return token;
  }

  @override
  Stream<String> get onTokenRefresh => tokenRefreshController.stream;

  @override
  Stream<PushRemoteMessage> get onForegroundMessage =>
      foregroundController.stream;

  @override
  Stream<PushRemoteMessage> get onMessageOpenedApp => openedController.stream;

  @override
  Future<PushRemoteMessage?> getInitialMessage() async => initialMessage;

  Future<void> dispose() async {
    await tokenRefreshController.close();
    await foregroundController.close();
    await openedController.close();
  }
}
