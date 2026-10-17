/// Debug-only physical Android demo: Auth ID token → HTTP registration bridge.
///
/// Proves FirebaseAuth Android SDK sign-in, FirebaseAuthPushSession /
/// SessionPushCredentialProvider, and HttpPushRegistrationBackend against the
/// dedicated loopback emulators (Auth :9260, Firestore :8260, bridge :18260)
/// via `adb reverse`. Does **not** construct FirebasePushMessagingAdapter,
/// request OS notification permission, enable native FCM auto-init, obtain
/// real FCM tokens, or send notifications.
///
/// ```
/// flutter build apk --debug -t lib/main_push_registration_android_demo.dart \
///   --dart-define=EFRPS_EMERGENCY_ALERT_PUSH=true \
///   --dart-define=EFRPS_PUSH_ENVIRONMENT=demo-efrps-accounts \
///   --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9260 \
///   --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8260 \
///   --dart-define=EFRPS_PUSH_BRIDGE_BASE=http://127.0.0.1:18260
/// ```
///
/// Leaves [main.dart] and [main_emulator.dart] unchanged. Never uses live
/// DefaultFirebaseOptions.
library;

import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/accounts/account_session_controller.dart';
import 'core/accounts/firestore_account_profile_service.dart';
import 'core/auth/auth_session_controller.dart';
import 'core/auth/firebase_auth_service.dart';
import 'core/emergency_contacts/firestore_emergency_contact_service.dart';
import 'core/links/firestore_caretaker_directory_service.dart';
import 'core/links/firestore_caretaker_link_service.dart';
import 'core/patient_records/firestore_patient_record_service.dart';
import 'core/patient_records/records_access_controller.dart';
import 'core/push/emergency_alert_push_controller.dart';
import 'core/push/emergency_alert_push_feature.dart';
import 'core/push/fixed_push_installation_store.dart';
import 'core/push/http_push_registration_backend.dart';
import 'core/push/io_push_bridge_transport.dart';
import 'core/push/push_registration_credentials.dart';
import 'core/push/synthetic_demo_push_messaging_adapter.dart';
import 'core/session/app_session_scope.dart';
import 'core/session/display_name_update_workflow_controller.dart';
import 'core/session/emergency_contact_workflow_controller.dart';
import 'core/session/link_workflow_controller.dart';
import 'core/session/registration_workflow_controller.dart';
import 'core/theme/app_theme.dart';
import 'emulator/local_emulator_bootstrap.dart';
import 'emulator/local_emulator_config.dart';
import 'features/push_registration_demo/push_registration_android_demo_constants.dart';
import 'features/push_registration_demo/push_registration_android_demo_screen.dart';

const String _kFirestoreDefine = String.fromEnvironment(
  'EFRPS_FIRESTORE_EMULATOR',
  defaultValue: '127.0.0.1:8260',
);
const String _kAuthDefine = String.fromEnvironment(
  'EFRPS_AUTH_EMULATOR',
  defaultValue: '127.0.0.1:9260',
);
const String _kBridgeDefine = String.fromEnvironment(
  'EFRPS_PUSH_BRIDGE_BASE',
  defaultValue: 'http://127.0.0.1:18260',
);

FirebaseOptions _androidDemoFirebaseOptions(LocalEmulatorConfig config) {
  return FirebaseOptions(
    apiKey: 'demo-efrps-push-registration-android-key',
    appId: '1:000000000000:android:pushregandroiddemo',
    messagingSenderId: '000000000000',
    projectId: config.projectId,
    authDomain: '${config.projectId}.firebaseapp.com',
    storageBucket: '${config.projectId}.appspot.com',
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kReleaseMode) {
    runApp(
      const _DemoBlockedApp(
        title: 'Debug-only entry',
        message:
            'The push registration Android demo is debug-only and will not '
            'run as a release build.',
      ),
    );
    return;
  }

  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    runApp(
      const _DemoBlockedApp(
        title: 'Android physical demo',
        message:
            'This entrypoint is for a physical Android device with adb '
            'reverse. Use main_emulator.dart for web emulator previews.',
      ),
    );
    return;
  }

  runApp(const _PushRegistrationAndroidDemoStartupShell());
}

class _PushRegistrationAndroidDemoStartupShell extends StatefulWidget {
  const _PushRegistrationAndroidDemoStartupShell();

  @override
  State<_PushRegistrationAndroidDemoStartupShell> createState() =>
      _PushRegistrationAndroidDemoStartupShellState();
}

class _PushRegistrationAndroidDemoStartupShellState
    extends State<_PushRegistrationAndroidDemoStartupShell> {
  String _stage = 'Starting push registration Android demo…';
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrapOnce());
    });
  }

  Future<void> _bootstrapOnce() async {
    if (_started) {
      return;
    }
    _started = true;

    Object? startupError;
    LocalEmulatorBootstrap? bootstrap;
    HttpPushRegistrationBackend? backend;
    try {
      _setStage('Parsing emulator / bridge endpoints');
      if (!isEmergencyAlertPushRuntimeEligible) {
        throw StateError(
          'Push runtime not eligible. Require '
          'EFRPS_EMERGENCY_ALERT_PUSH=true, Android, and '
          'EFRPS_PUSH_ENVIRONMENT=demo-efrps-accounts '
          '(got env="$emergencyAlertPushEnvironment", '
          'flag=$isEmergencyAlertPushEnabled).',
        );
      }

      final config = LocalEmulatorConfig.parse(
        projectId: kLocalEmulatorDemoProjectId,
        firestoreHostPort: _kFirestoreDefine,
        authHostPort: _kAuthDefine,
      );

      // Named app: Android Google Services may already own [DEFAULT] with the
      // live development project. Never fall back to DefaultFirebaseOptions.
      // automaticHostMapping=false: USB reverse keeps 127.0.0.1 → PC loopback.
      bootstrap = await bootstrapLocalEmulators(
        config: config,
        onStage: _setStage,
        automaticHostMapping: false,
        firebaseAppName: kPushRegistrationAndroidDemoFirebaseAppName,
        configureAuthPersistence: false,
        optionsBuilder: _androidDemoFirebaseOptions,
      );

      _setStage('Configuring HTTP registration backend');
      final bridgeConfig = EmulatorPushBridgeConfig.parse(
        projectId: kPushRegistrationBridgeProjectId,
        baseUri: Uri.parse(_kBridgeDefine),
      );
      backend = HttpPushRegistrationBackend(
        config: bridgeConfig,
        credentials: credentialsFromFirebaseAuth(bootstrap.auth),
        transport: const IoPushBridgeTransport(),
      );
    } catch (error, stackTrace) {
      startupError = error;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'Push registration Android demo',
          context: ErrorDescription('while bootstrapping local registration demo'),
        ),
      );
    }

    if (!mounted) {
      return;
    }

    if (startupError != null || bootstrap == null || backend == null) {
      runApp(
        _DemoBlockedApp(
          title: 'Demo startup failed',
          message:
              'Last stage: $_stage\n'
              'Auth $_kAuthDefine · Firestore $_kFirestoreDefine · '
              'Bridge $_kBridgeDefine\n\n'
              '$startupError',
        ),
      );
      return;
    }

    _setStage('Building session (not signed in yet)');
    final auth = bootstrap.auth;
    final firestore = bootstrap.firestore;

    final authService = FirebaseAuthService(firebaseAuth: auth);
    final profileService = FirestoreAccountProfileService(firestore: firestore);
    final emergencyContactService = FirestoreEmergencyContactService(
      firestore: firestore,
    );
    final caretakerDirectoryService = FirestoreCaretakerDirectoryService(
      firestore: firestore,
    );
    final caretakerLinkService = FirestoreCaretakerLinkService(
      firestore: firestore,
    );
    final patientRecordService = FirestorePatientRecordService(
      firestore: firestore,
    );
    final authSession = AuthSessionController(authService: authService);
    final accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profileService,
    );
    final registrationWorkflow = RegistrationWorkflowController(
      authSession: authSession,
      accountSession: accountSession,
      profileService: profileService,
    );
    final displayNameUpdateWorkflow = DisplayNameUpdateWorkflowController(
      accountSession: accountSession,
      profileService: profileService,
    );
    final emergencyContactWorkflow = EmergencyContactWorkflowController(
      accountSession: accountSession,
      contactService: emergencyContactService,
    );
    final linkWorkflow = LinkWorkflowController(
      accountSession: accountSession,
      linkService: caretakerLinkService,
      directoryService: caretakerDirectoryService,
    );
    final recordsAccess = RecordsAccessController(
      accountSession: accountSession,
      linkWorkflow: linkWorkflow,
      linkService: caretakerLinkService,
    );

    final messaging = SyntheticDemoPushMessagingAdapter(
      syntheticToken: kPushRegistrationAndroidDemoSyntheticToken,
    );
    final pushController = EmergencyAlertPushController(
      accountSession: accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: FixedPushInstallationStore(
        kPushRegistrationAndroidDemoInstallationId,
      ),
    );

    if (kDebugMode) {
      debugPrint(
        'Push registration Android demo: project=${Firebase.app(
          kPushRegistrationAndroidDemoFirebaseAppName,
        ).options.projectId} '
        'auth=$_kAuthDefine firestore=$_kFirestoreDefine bridge=$_kBridgeDefine '
        'automaticHostMapping=false syntheticMessaging=true '
        'firebaseMessagingAdapter=false',
      );
    }

    runApp(
      _PushRegistrationAndroidDemoApp(
        authSession: authSession,
        accountSession: accountSession,
        profileService: profileService,
        emergencyContactService: emergencyContactService,
        caretakerDirectoryService: caretakerDirectoryService,
        caretakerLinkService: caretakerLinkService,
        patientRecordService: patientRecordService,
        registrationWorkflow: registrationWorkflow,
        displayNameUpdateWorkflow: displayNameUpdateWorkflow,
        emergencyContactWorkflow: emergencyContactWorkflow,
        linkWorkflow: linkWorkflow,
        recordsAccess: recordsAccess,
        pushController: pushController,
      ),
    );
  }

  void _setStage(String stage) {
    if (kDebugMode) {
      debugPrint('Push registration Android demo: $stage');
    }
    if (!mounted) {
      return;
    }
    setState(() => _stage = stage);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 24),
                  const Text(
                    kPushRegistrationAndroidDemoBanner,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Text(_stage, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  Text(
                    'Auth $_kAuthDefine · Firestore $_kFirestoreDefine\n'
                    'Bridge $_kBridgeDefine',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.black54),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PushRegistrationAndroidDemoApp extends StatefulWidget {
  const _PushRegistrationAndroidDemoApp({
    required this.authSession,
    required this.accountSession,
    required this.profileService,
    required this.emergencyContactService,
    required this.caretakerDirectoryService,
    required this.caretakerLinkService,
    required this.patientRecordService,
    required this.registrationWorkflow,
    required this.displayNameUpdateWorkflow,
    required this.emergencyContactWorkflow,
    required this.linkWorkflow,
    required this.recordsAccess,
    required this.pushController,
  });

  final AuthSessionController authSession;
  final AccountSessionController accountSession;
  final FirestoreAccountProfileService profileService;
  final FirestoreEmergencyContactService emergencyContactService;
  final FirestoreCaretakerDirectoryService caretakerDirectoryService;
  final FirestoreCaretakerLinkService caretakerLinkService;
  final FirestorePatientRecordService patientRecordService;
  final RegistrationWorkflowController registrationWorkflow;
  final DisplayNameUpdateWorkflowController displayNameUpdateWorkflow;
  final EmergencyContactWorkflowController emergencyContactWorkflow;
  final LinkWorkflowController linkWorkflow;
  final RecordsAccessController recordsAccess;
  final EmergencyAlertPushController pushController;

  @override
  State<_PushRegistrationAndroidDemoApp> createState() =>
      _PushRegistrationAndroidDemoAppState();
}

class _PushRegistrationAndroidDemoAppState
    extends State<_PushRegistrationAndroidDemoApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    return AppSessionScope(
      authSession: widget.authSession,
      accountSession: widget.accountSession,
      profileService: widget.profileService,
      emergencyContactService: widget.emergencyContactService,
      caretakerDirectoryService: widget.caretakerDirectoryService,
      caretakerLinkService: widget.caretakerLinkService,
      patientRecordService: widget.patientRecordService,
      emergencyAlertPushController: widget.pushController,
      registrationWorkflow: widget.registrationWorkflow,
      displayNameUpdateWorkflow: widget.displayNameUpdateWorkflow,
      emergencyContactWorkflow: widget.emergencyContactWorkflow,
      linkWorkflow: widget.linkWorkflow,
      recordsAccess: widget.recordsAccess,
      rootNavigatorKey: _navigatorKey,
      child: MaterialApp(
        title: 'EFRPS push registration demo',
        theme: AppTheme.light(),
        navigatorKey: _navigatorKey,
        builder: (context, child) {
          return Banner(
            message: 'REG DEMO',
            location: BannerLocation.topEnd,
            child: Column(
              children: [
                Material(
                  color: const Color(0xFFFFF3CD),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        kPushRegistrationAndroidDemoBanner,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                  ),
                ),
                Expanded(child: child ?? const SizedBox.shrink()),
              ],
            ),
          );
        },
        home: const PushRegistrationAndroidDemoGate(),
      ),
    );
  }
}

class _DemoBlockedApp extends StatelessWidget {
  const _DemoBlockedApp({required this.title, required this.message});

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
