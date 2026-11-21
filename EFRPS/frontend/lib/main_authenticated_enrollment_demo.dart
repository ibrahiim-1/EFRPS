/// Controlled debug Android target: existing real login, real FCM, emulator registration.
/// No installation, credential-file read, background handler, or automatic enrollment.
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/push/emergency_alert_push_feature.dart';
import 'core/push/fcm_token_probe.dart';
import 'core/push/firebase_push_messaging_adapter.dart';
import 'features/authenticated_enrollment_demo/authenticated_enrollment_demo_app.dart';
import 'features/authenticated_enrollment_demo/authenticated_enrollment_demo_config.dart';
import 'features/authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import 'firebase_options.dart';

void main() => startAuthenticatedEnrollmentDemo();

void startAuthenticatedEnrollmentDemo({
  bool emergencyDemo = false,
  bool usePresentationAccounts = false,
  Widget Function(AuthenticatedEnrollmentDemoScope)? appBuilder,
  Widget? startupSplash,
}) {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final config = AuthenticatedEnrollmentDemoConfig.parse(
      debugBuild: kDebugMode,
      android: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
      pushEnabled: isEmergencyAlertPushEnabled,
      environment: emergencyAlertPushEnvironment,
      base: kAuthenticatedEnrollmentDemoBase,
      installationId: kAuthenticatedEnrollmentDemoInstallation,
      policy: kAuthenticatedEnrollmentDemoPolicy,
      authEmulator: const String.fromEnvironment('EFRPS_AUTH_EMULATOR'),
      firestoreEmulator: const String.fromEnvironment(
        'EFRPS_FIRESTORE_EMULATOR',
      ),
      emergencyDemo: emergencyDemo,
    );
    runApp(
      _Startup(
        config: config,
        appBuilder: appBuilder,
        startupSplash: startupSplash,
        usePresentationAccounts: usePresentationAccounts,
      ),
    );
  } on AuthenticatedEnrollmentDemoRefused catch (error) {
    runApp(_Status(code: error.code));
  }
}

class _Startup extends StatefulWidget {
  const _Startup({
    required this.config,
    required this.usePresentationAccounts,
    this.appBuilder,
    this.startupSplash,
  });
  final AuthenticatedEnrollmentDemoConfig config;
  final bool usePresentationAccounts;
  final Widget Function(AuthenticatedEnrollmentDemoScope)? appBuilder;
  final Widget? startupSplash;
  @override
  State<_Startup> createState() => _StartupState();
}

class _StartupState extends State<_Startup> {
  AuthenticatedEnrollmentDemoScope? _scope;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  Future<void> _start() async {
    final splashMinimum = widget.startupSplash == null
        ? null
        : Future<void>.delayed(const Duration(milliseconds: 700));
    try {
      final app = Firebase.apps.isEmpty
          ? await Firebase.initializeApp(
              options: DefaultFirebaseOptions.android,
            ).timeout(const Duration(seconds: 20))
          : Firebase.app();
      if (!mounted) return;
      final config = widget.config;
      config.requireFirebaseApp(
        name: app.name,
        project: app.options.projectId,
        appId: app.options.appId,
      );
      final auth = FirebaseAuth.instanceFor(app: app);
      final firestore = FirebaseFirestore.instanceFor(app: app);
      config.requireLiveProfileEndpoint(
        host: firestore.settings.host,
        sslEnabled: firestore.settings.sslEnabled,
      );
      final tokens = FirebaseFcmTokenSource();
      await tokens
          .setAutoInitEnabled(false)
          .timeout(const Duration(seconds: 10));
      if (splashMinimum != null) await splashMinimum;
      if (!mounted) return;
      final scope = AuthenticatedEnrollmentDemoScope.firebase(
        config: config,
        app: app,
        auth: auth,
        firestore: firestore,
        tokens: tokens,
        messages: FirebaseMessaging.onMessage.map(
          (message) => Map<String, String>.from(message.data),
        ),
        messaging: config.emergencyDemo ? FirebasePushMessagingAdapter() : null,
        usePresentationAccounts: widget.usePresentationAccounts,
      );
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      scope.emergency?.setForeground(
        lifecycle == null || lifecycle == AppLifecycleState.resumed,
      );
      setState(() => _scope = scope);
    } on AuthenticatedEnrollmentDemoRefused catch (error) {
      if (mounted) setState(() => _error = error.code);
    } catch (_) {
      if (mounted) setState(() => _error = 'startup_unavailable');
    }
  }

  @override
  void dispose() {
    _scope?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _scope != null
      ? widget.appBuilder?.call(_scope!) ??
            AuthenticatedEnrollmentDemoApp(scope: _scope!)
      : (_error == null ? widget.startupSplash : null) ?? _Status(code: _error);
}

class _Status extends StatelessWidget {
  const _Status({this.code});
  final String? code;
  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            code == null
                ? 'Starting authenticated enrollment test…'
                : 'Authenticated enrollment test blocked: $code. No enrollment was started.',
          ),
        ),
      ),
    ),
  );
}
