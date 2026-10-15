/// Local Auth + Firestore emulator entry point (Flutter web first).
///
/// Canonical preview origin is **`http://localhost:<port>`** (not `127.0.0.1`).
/// FlutterFire Auth web only auto-reconnects the Auth emulator from
/// sessionStorage when `hostname == 'localhost'` in **debug** mode. Serve with
/// `--web-hostname localhost`. Opening a loopback IP URL redirects to the
/// equivalent localhost origin before Firebase initializes (this entry only).
///
/// Switching browser origins (e.g. first visit via `127.0.0.1` then redirect,
/// or changing host) uses a different storage partition — expect **one initial
/// sign-in**; subsequent refreshes on `localhost` restore the Auth session.
///
/// Run with:
/// ```bash
/// flutter run -d web-server -t lib/main_emulator.dart \
///   --web-hostname localhost --web-port 5230 \
///   --dart-define=EFRPS_FALL_RESPONSE_UI=true \
///   --dart-define=EFRPS_EMERGENCY_ALERT_INBOX=true \
///   --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8230 \
///   --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9230
/// ```
///
/// Does **not** use live [DefaultFirebaseOptions]. See
/// `backend/POPULATED_RECORDS_EMULATOR.md`,
/// `backend/FALL_RESPONSE_UI_DEMO.md`, and
/// `backend/CARETAKER_EMERGENCY_ALERT_INBOX_DEMO.md`.
library;

import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'core/accounts/account_session_controller.dart';
import 'core/accounts/firestore_account_profile_service.dart';
import 'core/auth/auth_session_controller.dart';
import 'core/auth/firebase_auth_service.dart';
import 'core/emergency_alerts/emergency_alert_feature.dart';
import 'core/emergency_alerts/firestore_emergency_alert_service.dart';
import 'core/emergency_contacts/firestore_emergency_contact_service.dart';
import 'core/links/firestore_caretaker_directory_service.dart';
import 'core/links/firestore_caretaker_link_service.dart';
import 'core/fall_response/fall_response_feature.dart';
import 'core/fall_response/firestore_fall_response_service.dart';
import 'core/patient_records/firestore_patient_record_service.dart';
import 'emulator/local_emulator_bootstrap.dart';
import 'emulator/local_emulator_config.dart';
import 'emulator/local_emulator_loopback_redirect.dart';

const String _kFirestoreDefine = String.fromEnvironment(
  'EFRPS_FIRESTORE_EMULATOR',
  defaultValue: '127.0.0.1:8080',
);
const String _kAuthDefine = String.fromEnvironment(
  'EFRPS_AUTH_EMULATOR',
  defaultValue: '127.0.0.1:9099',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Emulator entry only — never in shared index.html / main.dart.
  // Stop Firebase init on the non-canonical page; localhost navigation reboots.
  if (redirectLoopbackEmulatorPreviewToLocalhost()) {
    return;
  }

  // Paint a visible bootstrapping shell before any Firebase await so a hung
  // emulator bind cannot leave a silent white screen with no Flutter frame.
  // Auth/session controllers are created only after bootstrap succeeds — never
  // claim authenticated readiness during this shell.
  runApp(const _LocalEmulatorStartupShell());
}

/// First-frame loading / failure UI; performs a single bootstrap then replaces
/// itself via [runApp] with either [EfrpsApp] or a failure screen.
class _LocalEmulatorStartupShell extends StatefulWidget {
  const _LocalEmulatorStartupShell();

  @override
  State<_LocalEmulatorStartupShell> createState() =>
      _LocalEmulatorStartupShellState();
}

class _LocalEmulatorStartupShellState
    extends State<_LocalEmulatorStartupShell> {
  String _stage = 'Starting local emulator preview…';
  bool _bootstrapStarted = false;

  @override
  void initState() {
    super.initState();
    // Run after the first frame so the loading UI is visible before awaits.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrapOnce());
    });
  }

  Future<void> _bootstrapOnce() async {
    if (_bootstrapStarted) {
      return;
    }
    _bootstrapStarted = true;

    Object? startupError;
    LocalEmulatorBootstrap? bootstrap;
    try {
      _setStage('Parsing emulator endpoints');
      final config = LocalEmulatorConfig.parse(
        projectId: kLocalEmulatorDemoProjectId,
        firestoreHostPort: _kFirestoreDefine,
        authHostPort: _kAuthDefine,
      );
      bootstrap = await bootstrapLocalEmulators(
        config: config,
        onStage: _setStage,
      );
    } catch (error, stackTrace) {
      startupError = error;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'Local emulator startup',
          context: ErrorDescription(
            'while connecting Auth/Firestore emulators',
          ),
        ),
      );
    }

    if (!mounted) {
      return;
    }

    if (startupError != null || bootstrap == null) {
      runApp(
        _LocalEmulatorStartupFailureApp(
          error: startupError ?? 'unknown',
          lastStage: _stage,
          firestoreDefine: _kFirestoreDefine,
          authDefine: _kAuthDefine,
        ),
      );
      return;
    }

    _setStage('Building application session (not signed in yet)');
    final auth = bootstrap.auth;
    final firestore = bootstrap.firestore;

    // Explicitly inject the emulator-bound instances — never rely on a later
    // accidental live DefaultFirebaseOptions initialization.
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
    final fallResponseService = kFallResponseUiEnabled
        ? FirestoreFallResponseService(firestore: firestore, auth: auth)
        : null;
    // Flag-off: do not construct or query alert services.
    final emergencyAlertService = kEmergencyAlertInboxEnabled
        ? FirestoreEmergencyAlertService(firestore: firestore)
        : null;
    final authSession = AuthSessionController(authService: authService);
    final accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profileService,
    );

    if (kDebugMode) {
      debugPrint(
        'Local emulator app starting for project '
        '${Firebase.app().options.projectId} '
        'auth=$_kAuthDefine firestore=$_kFirestoreDefine '
        'fallResponseUi=$kFallResponseUiEnabled '
        'emergencyAlertInbox=$kEmergencyAlertInboxEnabled',
      );
    }

    runApp(
      EfrpsApp(
        authSession: authSession,
        accountSession: accountSession,
        profileService: profileService,
        emergencyContactService: emergencyContactService,
        caretakerDirectoryService: caretakerDirectoryService,
        caretakerLinkService: caretakerLinkService,
        patientRecordService: patientRecordService,
        fallResponseService: fallResponseService,
        emergencyAlertService: emergencyAlertService,
        // Real authenticated adapters only — no development-preview mocks.
        enableDevelopmentPreviews: false,
        showLocalTestEnvironmentBanner: true,
      ),
    );
  }

  void _setStage(String stage) {
    if (kDebugMode) {
      debugPrint('Local emulator startup: $stage');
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
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 24),
                    const Text(
                      'Connecting to local emulators',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _stage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15,
                        color: Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Auth $_kAuthDefine · Firestore $_kFirestoreDefine\n'
                      'Not signed in yet — login appears after this step.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.black45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LocalEmulatorStartupFailureApp extends StatelessWidget {
  const _LocalEmulatorStartupFailureApp({
    required this.error,
    required this.lastStage,
    required this.firestoreDefine,
    required this.authDefine,
  });

  final Object error;
  final String lastStage;
  final String firestoreDefine;
  final String authDefine;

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
                const Text(
                  'Local emulator startup failed',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                const Text(
                  'The emulator entry point did not finish connecting to the '
                  'local Auth/Firestore emulators. The live development '
                  'project was not used. You are not signed in.',
                ),
                const SizedBox(height: 16),
                Text('Last stage: $lastStage'),
                const SizedBox(height: 8),
                Text('Auth define: $authDefine'),
                Text('Firestore define: $firestoreDefine'),
                const SizedBox(height: 16),
                Text('$error'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
