/// Local Auth + Firestore emulator entry point (Flutter web first).
///
/// Run with:
/// ```bash
/// flutter run -d chrome -t lib/main_emulator.dart \
///   --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8080 \
///   --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9099
/// ```
///
/// Does **not** use live [DefaultFirebaseOptions]. See
/// `backend/POPULATED_RECORDS_EMULATOR.md`.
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
import 'core/patient_records/firestore_patient_record_service.dart';
import 'emulator/local_emulator_bootstrap.dart';
import 'emulator/local_emulator_config.dart';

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
