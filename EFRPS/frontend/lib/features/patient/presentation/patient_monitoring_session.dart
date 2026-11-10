import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../../../core/accounts/account_session_controller.dart';
import '../../../core/accounts/firestore_account_profile_service.dart';
import '../../../core/auth/auth_session_controller.dart';
import '../../../core/auth/firebase_auth_service.dart';
import '../../../core/push/push_bridge_transport.dart';
import '../../../core/push/push_registration_credentials.dart';
import '../../../firebase_options.dart';
import '../../authenticated_enrollment_demo/authenticated_enrollment_demo_config.dart';
import '../../authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import '../../authenticated_enrollment_demo/existing_account_only_services.dart';
import 'authenticated_patient_monitoring_page.dart';

const patientMonitoringAppName = 'efrps-patient-monitoring';

/// Patient has its own Auth session; no messaging/enrollment controller is created.
class PatientMonitoringSession {
  PatientMonitoringSession.borrow(AuthenticatedEnrollmentDemoScope scope)
    : authSession = scope.authSession,
      accountSession = scope.accountSession,
      credentials = scope.credentials,
      _owned = false;

  PatientMonitoringSession.firebase(
    FirebaseApp app,
    AuthenticatedEnrollmentDemoConfig config,
  ) : _owned = true {
    if (app.name != patientMonitoringAppName ||
        app.options.projectId != 'efrps-development-35b58' ||
        app.options.appId != DefaultFirebaseOptions.android.appId) {
      throw StateError('Unexpected Patient Firebase app');
    }
    final auth = FirebaseAuth.instanceFor(app: app);
    final firestore = FirebaseFirestore.instanceFor(app: app);
    config.requireLiveProfileEndpoint(
      host: firestore.settings.host,
      sslEnabled: firestore.settings.sslEnabled,
    );
    authSession = AuthSessionController(
      authService: ExistingAccountOnlyAuthService(
        FirebaseAuthService(firebaseAuth: auth),
      ),
    );
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: ReadOnlyEnrollmentProfileService(
        FirestoreAccountProfileService(firestore: firestore),
      ),
    );
    credentials = credentialsFromFirebaseAuth(auth);
  }

  late final AuthSessionController authSession;
  late final AccountSessionController accountSession;
  late final PushRegistrationCredentialProvider credentials;
  final bool _owned;
  void dispose() {
    if (_owned) {
      accountSession.dispose();
      authSession.dispose();
    }
  }
}

class PatientMonitoringEntry extends StatefulWidget {
  const PatientMonitoringEntry({
    super.key,
    required this.config,
    required this.transport,
    required this.active,
  });
  final AuthenticatedEnrollmentDemoConfig config;
  final PushBridgeTransport transport;
  final bool active;
  @override
  State<PatientMonitoringEntry> createState() => _EntryState();
}

class _EntryState extends State<PatientMonitoringEntry> {
  PatientMonitoringSession? _session;
  bool _failed = false;
  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final app =
          Firebase.apps.any((app) => app.name == patientMonitoringAppName)
          ? Firebase.app(patientMonitoringAppName)
          : await Firebase.initializeApp(
              name: patientMonitoringAppName,
              options: DefaultFirebaseOptions.android,
            );
      if (!mounted) return;
      final session = PatientMonitoringSession.firebase(app, widget.config);
      setState(() => _session = session);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _session == null
      ? Center(
          child: Text(
            _failed
                ? 'Patient login unavailable. Reopen the app and try again.'
                : 'Opening Patient login…',
          ),
        )
      : AuthenticatedPatientMonitoringPage(
          scope: _session!,
          active: widget.active,
          transport: widget.transport,
        );
}
