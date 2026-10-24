/// Debug-only Android enrollment demo.
///
/// Uses the development Firebase Messaging app. The caretaker session is an
/// injected test identity, not a production Auth login. Confirmation HTTP
/// goes to loopback `18271` after `adb reverse`. Firestore emulator storage
/// stays on the computer at `127.0.0.1:8270`.
///
/// ```
/// flutter build apk --debug -t lib/main_enrollment_fcm_demo.dart --dart-define=EFRPS_EMERGENCY_ALERT_PUSH=true --dart-define=EFRPS_PUSH_ENVIRONMENT=efrps-development-35b58 --dart-define=EFRPS_ENROLLMENT_HTTP_BASE=http://127.0.0.1:18271
/// ```
///
/// Does not install itself, send FCM, or read a service-account file.
library;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/push/fcm_token_probe.dart';
import 'features/enrollment_fcm_demo/enrollment_fcm_demo_scope.dart';
import 'features/enrollment_fcm_demo/enrollment_fcm_demo_screen.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kReleaseMode) {
    runApp(
      const _Blocked(
        title: 'Debug-only entry',
        message: 'The local enrollment demo does not run as a release build.',
      ),
    );
    return;
  }
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    runApp(
      const _Blocked(
        title: 'Android only',
        message:
            'This demo obtains a real Android FCM token. It does not run on '
            'web and it does not sign in to production Auth.',
      ),
    );
    return;
  }

  Object? error;
  FirebaseApp? app;
  try {
    if (Firebase.apps.isEmpty) {
      app = await Firebase.initializeApp(
        options: DefaultFirebaseOptions.android,
      );
    } else {
      app = Firebase.app();
    }
    final options = app.options;
    if (options.projectId != kFcmTokenProbeProjectId ||
        options.appId != kFcmTokenProbeAndroidAppId) {
      throw StateError(
        'Firebase app "${app.name}" is project "${options.projectId}" '
        'appId "${options.appId}". Expected $kFcmTokenProbeProjectId / '
        '$kFcmTokenProbeAndroidAppId. Refusing to request a token.',
      );
    }
  } catch (caught) {
    error = caught;
    app = null;
  }
  if (error != null || app == null) {
    runApp(
      _Blocked(
        title: 'Enrollment demo blocked',
        message:
            'The development Firebase Android app was not available. '
            'No token was requested.\n\n$error',
      ),
    );
    return;
  }

  final source = FirebaseFcmTokenSource();
  try {
    await source.setAutoInitEnabled(false);
  } catch (caught) {
    runApp(
      _Blocked(
        title: 'Enrollment demo blocked',
        message:
            'FCM auto-init could not be turned off. No token was requested.\n\n$caught',
      ),
    );
    return;
  }

  late final EnrollmentFcmDemoScope scope;
  try {
    scope = EnrollmentFcmDemoScope.loopback(
      base: kEnrollmentFcmDemoHttpBase,
      tokens: source,
      messages: FirebaseMessaging.onMessage.map(
        (message) => Map<String, String>.from(message.data),
      ),
    );
  } catch (caught) {
    runApp(
      _Blocked(
        title: 'Enrollment demo blocked',
        message:
            'The loopback enrollment address was refused. No token was requested.\n\n$caught',
      ),
    );
    return;
  }

  runApp(_EnrollmentFcmDemoApp(scope: scope));
}

class _EnrollmentFcmDemoApp extends StatefulWidget {
  const _EnrollmentFcmDemoApp({required this.scope});

  final EnrollmentFcmDemoScope scope;

  @override
  State<_EnrollmentFcmDemoApp> createState() => _EnrollmentFcmDemoAppState();
}

class _EnrollmentFcmDemoAppState extends State<_EnrollmentFcmDemoApp> {
  @override
  void dispose() {
    widget.scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Local enrollment test',
      home: EnrollmentFcmDemoScreen(scope: widget.scope),
    );
  }
}

class _Blocked extends StatelessWidget {
  const _Blocked({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Text(message),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
