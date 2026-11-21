import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../../core/accounts/account_profile_service.dart';
import '../../core/accounts/account_session_controller.dart';
import '../../core/accounts/firestore_account_profile_service.dart';
import '../../core/accounts/presentation_accounts.dart';
import '../../core/auth/auth_service.dart';
import '../../core/auth/auth_session_controller.dart';
import '../../core/auth/firebase_auth_service.dart';
import '../../core/push/authenticated_enrollment_controller.dart';
import '../../core/push/authenticated_device_cleanup_controller.dart';
import '../../core/push/authenticated_emergency_alert_controller.dart';
import '../../core/push/authenticated_emergency_incident_reader.dart';
import '../../core/push/push_messaging_adapter.dart';
import '../../core/push/fcm_token_probe.dart';
import '../../core/push/fixed_push_installation_store.dart';
import '../../core/push/http_proof_of_receipt_enrollment_backend.dart';
import '../../core/push/io_push_bridge_transport.dart';
import '../../core/push/proof_of_receipt_enrollment_controller.dart';
import '../../core/push/push_bridge_transport.dart';
import '../../core/push/push_registration_credentials.dart';
import 'authenticated_enrollment_demo_config.dart';
import 'existing_account_only_services.dart';

/// Owns the controlled session; SDK clients/delegates remain borrowed.
class AuthenticatedEnrollmentDemoScope {
  AuthenticatedEnrollmentDemoScope.inject({
    required this.config,
    required AuthService authService,
    required AccountProfileService profileService,
    required this.credentials,
    required FcmTokenSource tokens,
    required Stream<Map<String, String>> messages,
    required PushBridgeTransport transport,
    EmergencyIncidentReader? emergencyReader,
    PushMessagingAdapter? messaging,
    OwnedDeviceBindingLookup? cleanupLookup,
    bool enableProfileTools = false,
  }) : auth = ExistingAccountOnlyAuthService(
         authService,
         allowPasswordReset: enableProfileTools,
       ),
       profiles = ReadOnlyEnrollmentProfileService(
         profileService,
         allowDisplayNameUpdates: enableProfileTools,
       ) {
    if (config.emergencyDemo &&
        (emergencyReader == null || messaging == null)) {
      throw AuthenticatedEnrollmentDemoRefused('startup_unavailable');
    }
    authSession = AuthSessionController(authService: auth);
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
    final enrollmentBackend = HttpProofOfReceiptEnrollmentBackend(
      destination: config.destination,
      transport: transport,
    );
    enrollment = AuthenticatedEnrollmentController(
      accountSession: accountSession,
      backend: enrollmentBackend,
      credentials: credentials,
      tokens: tokens,
      messages: messages,
      pendingLifetime: kProposedEnrollmentPendingLifetime,
      installationStore: FixedPushInstallationStore(config.installationId),
      unverifiedProfileGrace: config.emergencyDemo
          ? const Duration(minutes: 1)
          : Duration.zero,
    );
    emergency = config.emergencyDemo
        ? AuthenticatedEmergencyAlertController(
            accountSession: accountSession,
            reader: emergencyReader!,
            messaging: messaging!,
          )
        : null;
    cleanup = config.emergencyDemo
        ? AuthenticatedDeviceCleanupController(
            accountSession: accountSession,
            credentials: credentials,
            lookup:
                cleanupLookup ??
                HttpOwnedDeviceBindingLookup(
                  base: config.base,
                  credentials: credentials,
                  transport: transport,
                ),
            backend: enrollmentBackend,
            enrollment: enrollment,
            installationId: config.installationId,
          )
        : null;
  }

  factory AuthenticatedEnrollmentDemoScope.firebase({
    required AuthenticatedEnrollmentDemoConfig config,
    required FirebaseApp app,
    required FirebaseAuth auth,
    required FirebaseFirestore firestore,
    required FcmTokenSource tokens,
    required Stream<Map<String, String>> messages,
    PushBridgeTransport transport = const IoPushBridgeTransport(),
    PushMessagingAdapter? messaging,
    bool usePresentationAccounts = false,
  }) {
    for (final boundApp in [app, auth.app, firestore.app]) {
      config.requireFirebaseApp(
        name: boundApp.name,
        project: boundApp.options.projectId,
        appId: boundApp.options.appId,
      );
    }
    config.requireLiveProfileEndpoint(
      host: firestore.settings.host,
      sslEnabled: firestore.settings.sslEnabled,
    );
    final credentials = credentialsFromFirebaseAuth(auth);
    return AuthenticatedEnrollmentDemoScope.inject(
      config: config,
      authService: FirebaseAuthService(firebaseAuth: auth),
      enableProfileTools: usePresentationAccounts,
      profileService: usePresentationAccounts
          ? PresentationAccounts(credentials, transport)
          : FirestoreAccountProfileService(firestore: firestore),
      credentials: credentials,
      tokens: tokens,
      messages: messages,
      transport: transport,
      messaging: messaging,
      emergencyReader: config.emergencyDemo
          ? HttpEmergencyIncidentReader(
              base: config.base,
              credentials: credentials,
              transport: transport,
            )
          : null,
    );
  }

  final AuthenticatedEnrollmentDemoConfig config;
  final ExistingAccountOnlyAuthService auth;
  final PushRegistrationCredentialProvider credentials;
  final ReadOnlyEnrollmentProfileService profiles;
  late final AuthSessionController authSession;
  late final AccountSessionController accountSession;
  late final AuthenticatedEnrollmentController enrollment;
  late final AuthenticatedEmergencyAlertController? emergency;
  late final AuthenticatedDeviceCleanupController? cleanup;

  void dispose() {
    cleanup?.dispose();
    emergency?.dispose();
    enrollment.dispose();
    accountSession.dispose();
    authSession.dispose();
  }
}
