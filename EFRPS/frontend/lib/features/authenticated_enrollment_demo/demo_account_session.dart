import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../../core/accounts/account_session_controller.dart';
import '../../core/accounts/firestore_account_profile_service.dart';
import '../../core/accounts/presentation_accounts.dart';
import '../../core/auth/auth_session_controller.dart';
import '../../core/auth/firebase_auth_service.dart';
import '../../core/push/push_registration_credentials.dart';
import '../../core/push/push_bridge_transport.dart';
import '../../firebase_options.dart';
import 'authenticated_enrollment_demo_config.dart';
import 'authenticated_enrollment_demo_scope.dart';
import 'existing_account_only_services.dart';

enum DemoAccountArea {
  patient,
  hospital;

  String get appName => switch (this) {
    patient => 'efrps-patient-monitoring',
    hospital => 'efrps-hospital-access',
  };
  String get label => this == patient ? 'Patient' : 'Hospital/Admin';
}

/// Named role session with no messaging or role provisioning.
class DemoAccountSession {
  DemoAccountSession.borrow(AuthenticatedEnrollmentDemoScope scope)
    : authSession = scope.authSession,
      accountSession = scope.accountSession,
      credentials = scope.credentials,
      profiles = scope.profiles,
      _owned = false;

  DemoAccountSession.firebase(
    FirebaseApp app,
    AuthenticatedEnrollmentDemoConfig config, {
    required DemoAccountArea area,
    PushBridgeTransport? presentationAccountsTransport,
  }) : _owned = true {
    if (app.name != area.appName ||
        app.options.projectId != 'efrps-development-35b58' ||
        app.options.appId != DefaultFirebaseOptions.android.appId) {
      throw StateError('Unexpected role Firebase app');
    }
    final auth = FirebaseAuth.instanceFor(app: app);
    final firestore = FirebaseFirestore.instanceFor(app: app);
    config.requireLiveProfileEndpoint(
      host: firestore.settings.host,
      sslEnabled: firestore.settings.sslEnabled,
    );
    final enableProfileTools =
        area == DemoAccountArea.patient &&
        presentationAccountsTransport != null;
    authSession = AuthSessionController(
      authService: ExistingAccountOnlyAuthService(
        FirebaseAuthService(firebaseAuth: auth),
        allowPasswordReset: enableProfileTools,
      ),
    );
    credentials = credentialsFromFirebaseAuth(auth);
    profiles = ReadOnlyEnrollmentProfileService(
      presentationAccountsTransport == null
          ? FirestoreAccountProfileService(firestore: firestore)
          : PresentationAccounts(credentials, presentationAccountsTransport),
      allowDisplayNameUpdates: enableProfileTools,
    );
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
  }

  late final AuthSessionController authSession;
  late final AccountSessionController accountSession;
  late final PushRegistrationCredentialProvider credentials;
  late final ReadOnlyEnrollmentProfileService profiles;
  final bool _owned;

  void dispose() {
    if (_owned) {
      accountSession.dispose();
      authSession.dispose();
    }
  }
}

/// Initializes only the explicitly selected named app, never the default Auth.
class DemoAccountEntry extends StatefulWidget {
  const DemoAccountEntry({
    super.key,
    required this.config,
    required this.area,
    required this.builder,
    this.presentationAccountsTransport,
  });
  final AuthenticatedEnrollmentDemoConfig config;
  final DemoAccountArea area;
  final Widget Function(DemoAccountSession) builder;
  final PushBridgeTransport? presentationAccountsTransport;
  @override
  State<DemoAccountEntry> createState() => _DemoAccountEntryState();
}

class _DemoAccountEntryState extends State<DemoAccountEntry> {
  DemoAccountSession? _session;
  bool _failed = false;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final generation = ++_generation;
    final area = widget.area;
    try {
      final app = Firebase.apps.any((app) => app.name == area.appName)
          ? Firebase.app(area.appName)
          : await Firebase.initializeApp(
              name: area.appName,
              options: DefaultFirebaseOptions.android,
            );
      if (!mounted || generation != _generation) return;
      final session = DemoAccountSession.firebase(
        app,
        widget.config,
        area: area,
        presentationAccountsTransport: widget.presentationAccountsTransport,
      );
      setState(() => _session = session);
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _failed = true);
    }
  }

  @override
  void didUpdateWidget(DemoAccountEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.area != widget.area) {
      _session?.dispose();
      _session = null;
      _failed = false;
      _start();
    }
  }

  @override
  void dispose() {
    _generation++;
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _session == null
      ? Center(
          child: Text(
            _failed
                ? '${widget.area.label} login unavailable. Reopen the app and try again.'
                : 'Opening ${widget.area.label} login…',
          ),
        )
      : widget.builder(_session!);
}
