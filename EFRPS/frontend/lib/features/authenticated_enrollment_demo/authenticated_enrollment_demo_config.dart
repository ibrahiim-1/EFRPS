import '../../core/push/fcm_token_probe.dart';
import '../../core/push/http_proof_of_receipt_enrollment_backend.dart';
import '../../core/push/proof_of_receipt_enrollment_backend.dart';

const kAuthenticatedEnrollmentDemoBase = String.fromEnvironment(
  'EFRPS_AUTH_ENROLLMENT_HTTP_BASE',
);
const kAuthenticatedEnrollmentDemoInstallation = String.fromEnvironment(
  'EFRPS_AUTH_ENROLLMENT_INSTALLATION_ID',
);
const kAuthenticatedEnrollmentDemoPolicy = String.fromEnvironment(
  'EFRPS_AUTH_ENROLLMENT_POLICY',
);
const kAuthenticatedEnrollmentDemoBanner =
    'Authenticated enrollment test — real login, real FCM';
const kAuthenticatedEnrollmentDemoSources =
    'Real Firebase Auth and read-only live account profile. '
    'Backend caretaker role and registration: local emulator 8280. '
    'No emergency dispatch.';
const kAuthenticatedEmergencyDemoBanner =
    'Authenticated emergency test — real login, real FCM';
const kAuthenticatedEmergencyDemoSources =
    'Real Firebase Auth and read-only live account profile. '
    'Incident access, caretaker role and registration: local emulator 8280 '
    'through backend 18273. Notification IDs alone do not grant access.';

class AuthenticatedEnrollmentDemoRefused implements Exception {
  AuthenticatedEnrollmentDemoRefused(String code)
    : code = _codes.contains(code) ? code : 'startup_unavailable';

  static const _codes = {
    'android_debug_only',
    'push_build_required',
    'destination_rejected',
    'installation_id_required',
    'policy_required',
    'emulator_configuration_rejected',
    'firebase_app_rejected',
    'profile_endpoint_rejected',
    'startup_unavailable',
  };
  final String code;
  @override
  String toString() => 'AuthenticatedEnrollmentDemoRefused($code)';
}

/// Explicit single-phone configuration; does not access Firebase or a token.
class AuthenticatedEnrollmentDemoConfig {
  const AuthenticatedEnrollmentDemoConfig._(
    this.base,
    this.installationId,
    this.emergencyDemo,
  );

  factory AuthenticatedEnrollmentDemoConfig.parse({
    required bool debugBuild,
    required bool android,
    required bool pushEnabled,
    required String environment,
    required String base,
    required String installationId,
    required String policy,
    String authEmulator = '',
    String firestoreEmulator = '',
    bool emergencyDemo = false,
  }) {
    if (!debugBuild || !android) {
      throw AuthenticatedEnrollmentDemoRefused('android_debug_only');
    }
    if (!pushEnabled || environment != kEnrollmentHttpProjectId) {
      throw AuthenticatedEnrollmentDemoRefused('push_build_required');
    }
    if (authEmulator.isNotEmpty || firestoreEmulator.isNotEmpty) {
      throw AuthenticatedEnrollmentDemoRefused(
        'emulator_configuration_rejected',
      );
    }
    final uri = Uri.tryParse(base);
    if (uri == null ||
        uri.scheme != 'http' ||
        uri.host != '127.0.0.1' ||
        !uri.hasPort ||
        uri.port != (emergencyDemo ? 18273 : 18272) ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw AuthenticatedEnrollmentDemoRefused('destination_rejected');
    }
    if (!enrollmentSafeId(installationId) ||
        !installationId.startsWith('auth-enroll-')) {
      throw AuthenticatedEnrollmentDemoRefused('installation_id_required');
    }
    if (policy != 'proposed_default') {
      throw AuthenticatedEnrollmentDemoRefused('policy_required');
    }
    return AuthenticatedEnrollmentDemoConfig._(
      Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: emergencyDemo ? 18273 : 18272,
      ),
      installationId,
      emergencyDemo,
    );
  }

  final Uri base;
  final String installationId;
  final bool emergencyDemo;

  EnrollmentHttpDestination get destination =>
      EnrollmentHttpDestination.parse(base);

  void requireFirebaseApp({
    required String name,
    required String project,
    required String appId,
  }) {
    if (name != '[DEFAULT]' ||
        project != kFcmTokenProbeProjectId ||
        appId != kFcmTokenProbeAndroidAppId) {
      throw AuthenticatedEnrollmentDemoRefused('firebase_app_rejected');
    }
  }

  void requireLiveProfileEndpoint({
    required String? host,
    required bool? sslEnabled,
  }) {
    if ((host != null && host != 'firestore.googleapis.com') ||
        sslEnabled == false) {
      throw AuthenticatedEnrollmentDemoRefused('profile_endpoint_rejected');
    }
  }
}
