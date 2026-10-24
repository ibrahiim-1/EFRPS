import 'dart:async';

import '../../core/accounts/account_session_controller.dart';
import '../../core/auth/auth_session_controller.dart';
import '../../core/push/fcm_token_probe.dart';
import '../../core/push/http_proof_of_receipt_enrollment_backend.dart';
import '../../core/push/io_push_bridge_transport.dart';
import '../../core/push/proof_of_receipt_enrollment_backend.dart';
import '../../core/push/proof_of_receipt_enrollment_controller.dart';
import '../../core/push/push_registration_credentials.dart';

import 'enrollment_fcm_demo_controller.dart';
import 'enrollment_fcm_demo_identity.dart';

/// Loopback confirm target. Firestore stays on the computer at port 8270.
const String kEnrollmentFcmDemoHttpBase = String.fromEnvironment(
  'EFRPS_ENROLLMENT_HTTP_BASE',
  defaultValue: 'http://127.0.0.1:18271',
);

/// Injected test identity plus the existing enrollment controller.
///
/// The proposed 300s pending bound matches the demo launcher policy. It is
/// not an approved production policy.
class EnrollmentFcmDemoScope {
  EnrollmentFcmDemoScope.inject({
    required ProofOfReceiptEnrollmentBackend backend,
    required FcmTokenSource tokens,
    required Stream<Map<String, String>> messages,
    Duration pendingLifetime = kProposedEnrollmentPendingLifetime,
    Duration operationTimeout = const Duration(seconds: 12),
  }) : auth = EnrollmentFcmDemoAuth(),
       profiles = EnrollmentFcmDemoProfileService() {
    authSession = AuthSessionController(authService: auth);
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
    enrollment = ProofOfReceiptEnrollmentController(
      accountSession: accountSession,
      backend: backend,
      credentials: SessionPushCredentialProvider(
        EnrollmentFcmDemoPushSession(auth),
      ),
      pendingLifetime: pendingLifetime,
      operationTimeout: operationTimeout,
    );
    demo = EnrollmentFcmDemoController(
      enrollment: enrollment,
      tokens: tokens,
      messages: messages,
    );
  }

  factory EnrollmentFcmDemoScope.loopback({
    required String base,
    required FcmTokenSource tokens,
    required Stream<Map<String, String>> messages,
  }) {
    final destination = EnrollmentHttpDestination.parse(Uri.parse(base));
    return EnrollmentFcmDemoScope.inject(
      backend: HttpProofOfReceiptEnrollmentBackend(
        destination: destination,
        transport: const IoPushBridgeTransport(),
      ),
      tokens: tokens,
      messages: messages,
    );
  }

  final EnrollmentFcmDemoAuth auth;
  final EnrollmentFcmDemoProfileService profiles;
  late final AuthSessionController authSession;
  late final AccountSessionController accountSession;
  late final ProofOfReceiptEnrollmentController enrollment;
  late final EnrollmentFcmDemoController demo;

  Future<void> signOut() => auth.signOut();

  void dispose() {
    demo.dispose();
    enrollment.dispose();
    accountSession.dispose();
    authSession.dispose();
    unawaited(auth.dispose());
  }
}
