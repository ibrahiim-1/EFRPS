import 'dart:async';

import 'package:flutter/foundation.dart';

import 'push_messaging_adapter.dart';

/// Demo-only messaging adapter: stable synthetic token, no FCM / Firebase
/// Messaging side effects.
///
/// Confined to the physical-Android registration verification entrypoint.
/// Does not request notification permission from the OS, does not enable
/// native FCM auto-init, and never obtains a real registration token.
class SyntheticDemoPushMessagingAdapter implements PushMessagingAdapter {
  SyntheticDemoPushMessagingAdapter({
    required this.syntheticToken,
    this.permissionResult = PushPermissionStatus.granted,
  }) : assert(syntheticToken.isNotEmpty, 'syntheticToken required');

  /// Stable across restarts for this demo APK (do not rotate to bypass
  /// ownership rejection).
  final String syntheticToken;

  /// Synthetic grant — no system permission UI.
  final PushPermissionStatus permissionResult;

  bool autoInitEnabled = false;
  int setAutoInitCalls = 0;
  int requestPermissionCalls = 0;
  int getTokenCalls = 0;
  final List<bool> autoInitHistory = <bool>[];

  final StreamController<String> _tokenRefresh =
      StreamController<String>.broadcast();
  final StreamController<PushRemoteMessage> _foreground =
      StreamController<PushRemoteMessage>.broadcast();
  final StreamController<PushRemoteMessage> _opened =
      StreamController<PushRemoteMessage>.broadcast();

  @override
  Future<void> setAutoInitEnabled(bool enabled) async {
    // Local bookkeeping only — never touches FirebaseMessaging.
    setAutoInitCalls += 1;
    autoInitEnabled = enabled;
    autoInitHistory.add(enabled);
    if (kDebugMode) {
      debugPrint(
        'SyntheticDemoPushMessagingAdapter: setAutoInitEnabled($enabled) '
        '(no native FCM)',
      );
    }
  }

  @override
  Future<PushPermissionStatus> getNotificationSettings() async =>
      permissionResult;

  @override
  Future<PushPermissionStatus> requestPermission() async {
    requestPermissionCalls += 1;
    return permissionResult;
  }

  @override
  Future<String?> getToken() async {
    getTokenCalls += 1;
    return syntheticToken;
  }

  @override
  Stream<String> get onTokenRefresh => _tokenRefresh.stream;

  @override
  Stream<PushRemoteMessage> get onForegroundMessage => _foreground.stream;

  @override
  Stream<PushRemoteMessage> get onMessageOpenedApp => _opened.stream;

  @override
  Future<PushRemoteMessage?> getInitialMessage() async => null;

  Future<void> dispose() async {
    await _tokenRefresh.close();
    await _foreground.close();
    await _opened.close();
  }
}
