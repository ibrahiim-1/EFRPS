import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../../core/accounts/account_profile_service.dart';
import '../../core/accounts/account_session_controller.dart';
import '../../core/accounts/firestore_account_profile_service.dart';
import '../../core/auth/auth_service.dart';
import '../../core/auth/auth_session_controller.dart';
import '../../core/auth/firebase_auth_service.dart';
import '../../core/push/authenticated_enrollment_controller.dart';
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
    required PushRegistrationCredentialProvider credentials,
    required FcmTokenSource tokens,
    required Stream<Map<String, String>> messages,
    required PushBridgeTransport transport,
  }) : auth = ExistingAccountOnlyAuthService(authService),
       profiles = ReadOnlyEnrollmentProfileService(profileService) {
    authSession = AuthSessionController(authService: auth);
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
    enrollment = AuthenticatedEnrollmentController(
      accountSession: accountSession,
      backend: HttpProofOfReceiptEnrollmentBackend(
        destination: config.destination,
        transport: transport,
      ),
      credentials: credentials,
      tokens: tokens,
      messages: messages,
      pendingLifetime: kProposedEnrollmentPendingLifetime,
      installationStore: FixedPushInstallationStore(config.installationId),
    );
  }

  factory AuthenticatedEnrollmentDemoScope.firebase({
    required AuthenticatedEnrollmentDemoConfig config,
    required FirebaseApp app,
    required FirebaseAuth auth,
    required FirebaseFirestore firestore,
    required FcmTokenSource tokens,
    required Stream<Map<String, String>> messages,
    PushBridgeTransport transport = const IoPushBridgeTransport(),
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
    return AuthenticatedEnrollmentDemoScope.inject(
      config: config,
      authService: FirebaseAuthService(firebaseAuth: auth),
      profileService: FirestoreAccountProfileService(firestore: firestore),
      credentials: credentialsFromFirebaseAuth(auth),
      tokens: tokens,
      messages: messages,
      transport: transport,
    );
  }

  final AuthenticatedEnrollmentDemoConfig config;
  final ExistingAccountOnlyAuthService auth;
  final ReadOnlyEnrollmentProfileService profiles;
  late final AuthSessionController authSession;
  late final AccountSessionController accountSession;
  late final AuthenticatedEnrollmentController enrollment;

  void dispose() {
    enrollment.dispose();
    accountSession.dispose();
    authSession.dispose();
  }
}
