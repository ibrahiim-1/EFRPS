import 'dart:convert';

import '../emergency_alerts/emergency_alert_models.dart';
import '../emergency_alerts/emergency_alert_parsing.dart';
import '../patient_records/patient_record_models.dart';
import '../patient_records/patient_record_parsing.dart';
import 'http_proof_of_receipt_enrollment_backend.dart';
import 'proof_of_receipt_enrollment_backend.dart';
import 'push_bridge_transport.dart';
import 'push_notification_payload.dart';
import 'push_registration_credentials.dart';

class EmergencyIncidentReadFailure implements Exception {
  const EmergencyIncidentReadFailure();
  @override
  String toString() => 'EmergencyIncidentReadFailure(incident_unavailable)';
}

class AuthorizedEmergencyIncident {
  const AuthorizedEmergencyIncident({required this.alert, required this.fall});
  final EmergencyAlert alert;
  final AuthenticatedFallEvent fall;
}

abstract class EmergencyIncidentReader {
  Future<AuthorizedEmergencyIncident> read({
    required String uid,
    required EmergencyAlertPushPayload payload,
  });
}

/// Real account credential; local, read-only incident backend on 18273 only.
/// No retry, credential discovery, URL navigation or Firestore admin access.
class HttpEmergencyIncidentReader implements EmergencyIncidentReader {
  HttpEmergencyIncidentReader({
    required this.base,
    required this.credentials,
    required this.transport,
    this.timeout = const Duration(seconds: 12),
  }) {
    if (base.scheme != 'http' ||
        base.host != '127.0.0.1' ||
        base.port != 18273 ||
        !base.hasPort ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        (base.path.isNotEmpty && base.path != '/') ||
        timeout <= Duration.zero) {
      throw const EmergencyIncidentReadFailure();
    }
  }

  final Uri base;
  final PushRegistrationCredentialProvider credentials;
  final PushBridgeTransport transport;
  final Duration timeout;

  @override
  Future<AuthorizedEmergencyIncident> read({
    required String uid,
    required EmergencyAlertPushPayload payload,
  }) async {
    final watch = Stopwatch()..start();
    Duration remaining() {
      final left = timeout - watch.elapsed;
      if (left <= Duration.zero || credentials.currentUid != uid) {
        throw const EmergencyIncidentReadFailure();
      }
      return left;
    }

    PushAccountCredential? credential;
    var abandoned = false;
    try {
      remaining();
      final pending = credentials.credentialFor(uid);
      pending.then<void>((value) {
        if (abandoned) value?.release();
      }, onError: (Object _, StackTrace _) {});
      credential = await pending.timeout(remaining());
      if (credential == null || credential.uid != uid) {
        throw const EmergencyIncidentReadFailure();
      }
      final token = await credential.bearerToken().timeout(remaining());
      remaining();
      if (token == null ||
          token.isEmpty ||
          token.length > 8192 ||
          RegExp(r'[\s\x00]').hasMatch(token)) {
        throw const EmergencyIncidentReadFailure();
      }
      final response = await transport
          .send(
            PushBridgeRequest(
              url: base.replace(path: '/v1/emergency-incidents:read'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: utf8.encode(
                jsonEncode({
                  'pushDispatchId': payload.pushDispatchId,
                  'linkId': payload.linkId,
                  'fallDocumentId': payload.fallDocumentId,
                }),
              ),
              timeout: remaining(),
              maxResponseBytes: 32768,
            ),
          )
          .timeout(remaining());
      remaining();
      if (response.redirected ||
          response.statusCode != 200 ||
          response.bodyBytes.length > 32768) {
        throw const EmergencyIncidentReadFailure();
      }
      return parseAuthorizedEmergencyIncident(
        jsonDecode(utf8.decode(response.bodyBytes)),
        uid: uid,
        payload: payload,
      );
    } catch (_) {
      throw const EmergencyIncidentReadFailure();
    } finally {
      abandoned = true;
      credential?.release();
    }
  }
}

AuthorizedEmergencyIncident parseAuthorizedEmergencyIncident(
  Object? value, {
  required String uid,
  required EmergencyAlertPushPayload payload,
}) {
  try {
    const keys = {
      'schemaVersion',
      'projectId',
      'ownerUid',
      'pushDispatchId',
      'alert',
      'fall',
    };
    if (value is! Map<String, dynamic> ||
        value.keys.toSet().difference(keys).isNotEmpty ||
        value.length != keys.length ||
        value['schemaVersion'] is! int ||
        value['schemaVersion'] != 1 ||
        value['projectId'] != kEnrollmentHttpProjectId ||
        value['ownerUid'] != uid ||
        value['pushDispatchId'] != payload.pushDispatchId ||
        value['alert'] is! Map<String, dynamic> ||
        value['fall'] is! Map<String, dynamic>) {
      throw const EmergencyIncidentReadFailure();
    }
    final alertData = value['alert'] as Map<String, dynamic>;
    final patient = alertData['patientId'];
    if (patient is! String || !enrollmentSafeId(patient)) {
      throw const EmergencyIncidentReadFailure();
    }
    final alert = parseEmergencyAlertDocument(
      documentId: payload.fallDocumentId,
      expectedPatientId: patient,
      expectedCaretakerId: uid,
      expectedLinkId: payload.linkId,
      data: alertData,
    );
    final fall = parseFallEventDocument(
      documentId: payload.fallDocumentId,
      expectedPatientId: patient,
      data: value['fall'] as Map<String, dynamic>,
    );
    if (fall.record.status != alert.resolutionStatus ||
        fall.record.confirmationResult != alert.resolutionAction ||
        !parseNaiveTimestamp(
          fall.record.resolvedAt!,
          'resolvedAt',
        ).isAtSameMomentAs(alert.clinicalResolvedAt)) {
      throw const EmergencyIncidentReadFailure();
    }
    return AuthorizedEmergencyIncident(alert: alert, fall: fall);
  } catch (_) {
    throw const EmergencyIncidentReadFailure();
  }
}
