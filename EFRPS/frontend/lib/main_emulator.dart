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
///   --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8230 \
///   --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9230
/// ```
///
/// Does **not** use live [DefaultFirebaseOptions]. See
/// `backend/POPULATED_RECORDS_EMULATOR.md` and
/// `backend/FALL_RESPONSE_UI_DEMO.md`.
library;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'core/accounts/account_session_controller.dart';
import 'core/accounts/firestore_account_profile_service.dart';
import 'core/auth/auth_session_controller.dart';
import 'core/auth/firebase_auth_service.dart';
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

  Object? startupError;
  LocalEmulatorBootstrap? bootstrap;
  try {
    final config = LocalEmulatorConfig.parse(
      projectId: kLocalEmulatorDemoProjectId,
      firestoreHostPort: _kFirestoreDefine,
      authHostPort: _kAuthDefine,
    );
    bootstrap = await bootstrapLocalEmulators(config: config);
  } catch (error, stackTrace) {
    startupError = error;
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'Local emulator startup',
        context: ErrorDescription('while connecting Auth/Firestore emulators'),
      ),
    );
  }

  if (startupError != null || bootstrap == null) {
    runApp(_LocalEmulatorStartupFailureApp(error: startupError ?? 'unknown'));
    return;
  }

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
  final authSession = AuthSessionController(authService: authService);
  final accountSession = AccountSessionController(
    authSession: authSession,
    profileService: profileService,
  );

  if (kDebugMode) {
    debugPrint(
      'Local emulator app starting for project '
      '${Firebase.app().options.projectId}',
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
      // Real authenticated adapters only — no development-preview mocks.
      enableDevelopmentPreviews: false,
      showLocalTestEnvironmentBanner: true,
    ),
  );
}

class _LocalEmulatorStartupFailureApp extends StatelessWidget {
  const _LocalEmulatorStartupFailureApp({required this.error});

  final Object error;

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
                  'The populated-records entry point did not connect to the '
                  'local Auth/Firestore emulators. The live development '
                  'project was not used.',
                ),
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
