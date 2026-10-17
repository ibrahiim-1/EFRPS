/// Debug-only Android test: one FCM token, then observe delivery.
///
/// Uses the existing development Firebase app (`efrps-development-35b58`,
/// `com.example.efrps_mobile`). Does not start Auth, Firestore, the
/// registration bridge, or emergency dispatch. Does not send notifications.
///
/// ```
/// flutter build apk --debug -t lib/main_fcm_token_probe.dart
/// ```
///
/// The phone needs internet. `adb reverse` is not the transport.
library;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/push/fcm_token_probe.dart';
import 'features/fcm_token_probe/fcm_token_probe_screen.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kReleaseMode) {
    runApp(
      const _Blocked(
        title: 'Debug-only entry',
        message: 'The FCM token probe does not run as a release build.',
      ),
    );
    return;
  }
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    runApp(
      const _Blocked(
        title: 'Android only',
        message:
            'This probe obtains a real Android FCM token. It is not a web '
            'or emulator-Auth demo.',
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
        title: 'FCM probe blocked',
        message:
            'The development Firebase Android app was not available. '
            'No token was requested.\n\n$error',
      ),
    );
    return;
  }

  if (kDebugMode) {
    debugPrint(
      'FCM token probe ready project=${app.options.projectId} '
      'app=${app.name} autoInit=not enabled by this probe',
    );
  }

  runApp(
    _FcmTokenProbeApp(
      projectId: app.options.projectId,
      controller: FcmTokenProbeController(source: FirebaseFcmTokenSource()),
    ),
  );
}

class _FcmTokenProbeApp extends StatefulWidget {
  const _FcmTokenProbeApp({required this.projectId, required this.controller});

  final String projectId;
  final FcmTokenProbeController controller;

  @override
  State<_FcmTokenProbeApp> createState() => _FcmTokenProbeAppState();
}

class _FcmTokenProbeAppState extends State<_FcmTokenProbeApp> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kFcmDeliveryTestTitle,
      home: FcmTokenProbeScreen(
        projectId: widget.projectId,
        controller: widget.controller,
      ),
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
