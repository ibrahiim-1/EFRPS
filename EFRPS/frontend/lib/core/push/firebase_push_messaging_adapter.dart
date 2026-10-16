import 'package:firebase_messaging/firebase_messaging.dart';

import 'push_messaging_adapter.dart';

/// Real Firebase Messaging adapter (Android). Only constructed when push is
/// runtime-eligible **and** a trusted registration backend is configured.
///
/// Does not enable auto-init in the constructor. Background isolate handlers
/// must not navigate or mutate clinical state (register separately if needed).
class FirebasePushMessagingAdapter implements PushMessagingAdapter {
  FirebasePushMessagingAdapter({FirebaseMessaging? messaging})
    : _messaging = messaging ?? FirebaseMessaging.instance;

  final FirebaseMessaging _messaging;

  @override
  Future<void> setAutoInitEnabled(bool enabled) {
    return _messaging.setAutoInitEnabled(enabled);
  }

  @override
  Future<PushPermissionStatus> getNotificationSettings() async {
    final settings = await _messaging.getNotificationSettings();
    return _mapAuth(settings.authorizationStatus);
  }

  @override
  Future<PushPermissionStatus> requestPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
      sound: true,
    );
    return _mapAuth(settings.authorizationStatus);
  }

  @override
  Future<String?> getToken() => _messaging.getToken();

  @override
  Stream<String> get onTokenRefresh => _messaging.onTokenRefresh;

  @override
  Stream<PushRemoteMessage> get onForegroundMessage =>
      FirebaseMessaging.onMessage.map(_mapMessage);

  @override
  Stream<PushRemoteMessage> get onMessageOpenedApp =>
      FirebaseMessaging.onMessageOpenedApp.map(_mapMessage);

  @override
  Future<PushRemoteMessage?> getInitialMessage() async {
    final message = await _messaging.getInitialMessage();
    return message == null ? null : _mapMessage(message);
  }

  PushRemoteMessage _mapMessage(RemoteMessage message) {
    final data = <String, String>{};
    for (final entry in message.data.entries) {
      data[entry.key] = '${entry.value}';
    }
    return PushRemoteMessage(
      messageId: message.messageId,
      data: data,
      title: message.notification?.title,
      body: message.notification?.body,
    );
  }

  PushPermissionStatus _mapAuth(AuthorizationStatus status) {
    switch (status) {
      case AuthorizationStatus.authorized:
        return PushPermissionStatus.granted;
      case AuthorizationStatus.provisional:
        return PushPermissionStatus.provisional;
      case AuthorizationStatus.denied:
      case AuthorizationStatus.deniedPermanently:
        return PushPermissionStatus.denied;
      case AuthorizationStatus.notDetermined:
        return PushPermissionStatus.notDetermined;
    }
  }
}
