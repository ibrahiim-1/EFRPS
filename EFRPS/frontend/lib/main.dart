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
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Object? initializationError;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (error, stackTrace) {
    initializationError = error;
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'Firebase startup',
        context: ErrorDescription('while initializing Firebase'),
      ),
    );
  }

  if (initializationError != null) {
    runApp(_FirebaseStartupFailureApp(error: initializationError));
    return;
  }

  if (kDebugMode) {
    debugPrint(
      'Firebase initialized for project '
      '${Firebase.app().options.projectId}',
    );
  }

  final authService = FirebaseAuthService();
  final profileService = FirestoreAccountProfileService();
  final emergencyContactService = FirestoreEmergencyContactService();
  final caretakerDirectoryService = FirestoreCaretakerDirectoryService();
  final caretakerLinkService = FirestoreCaretakerLinkService();
  final patientRecordService = FirestorePatientRecordService();
  final authSession = AuthSessionController(authService: authService);
  final accountSession = AccountSessionController(
    authSession: authSession,
    profileService: profileService,
  );

  runApp(
    EfrpsApp(
      authSession: authSession,
      accountSession: accountSession,
      profileService: profileService,
      emergencyContactService: emergencyContactService,
      caretakerDirectoryService: caretakerDirectoryService,
      caretakerLinkService: caretakerLinkService,
      patientRecordService: patientRecordService,
      enableDevelopmentPreviews: kDebugMode,
    ),
  );
}

/// Visible failure surface when Firebase core cannot start.
///
/// Kept outside [EfrpsApp] so widget tests can pump the app with injected
/// doubles without initializing Firebase or requiring network access.
class _FirebaseStartupFailureApp extends StatelessWidget {
  const _FirebaseStartupFailureApp({required this.error});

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
                  'Firebase failed to initialize',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                const Text(
                  'The application did not start because Firebase core '
                  'could not be initialized. Existing screens were not '
                  'launched.',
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
