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
import 'caretaker_hospital_response.dart';

class EmergencyIncidentReadFailure implements Exception {
  const EmergencyIncidentReadFailure();
  @override
  String toString() => 'EmergencyIncidentReadFailure(incident_unavailable)';
}

class AuthorizedEmergencyIncident {
  const AuthorizedEmergencyIncident({
    required this.alert,
    required this.fall,
    this.hospital,
  });
  final EmergencyAlert alert;
  final AuthenticatedFallEvent fall;
  final CaretakerHospitalResponse? hospital;
}

abstract class EmergencyIncidentReader {
  Future<AuthorizedEmergencyIncident> read({
    required String uid,
    required EmergencyAlertPushPayload payload,
  });
}

class RecentEmergencyItem {
  const RecentEmergencyItem._({
    required this.payload,
    required this.patientId,
    required this.createdAt,
  });
  final EmergencyAlertPushPayload payload;
  final String patientId;
  final String createdAt;
}

abstract class RecentEmergencyReader {
  Future<List<RecentEmergencyItem>> recent({required String uid});
}

List<RecentEmergencyItem> parseRecentEmergencies(
  Object? value, {
  required String uid,
}) {
  try {
    const keys = {'schemaVersion', 'projectId', 'ownerUid', 'items'};
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        value.keys.any((key) => !keys.contains(key)) ||
        value['schemaVersion'] is! int ||
        value['schemaVersion'] != 1 ||
        value['projectId'] != kEnrollmentHttpProjectId ||
        value['ownerUid'] != uid ||
        value['items'] is! List ||
        (value['items'] as List).length > 20) {
      throw const EmergencyIncidentReadFailure();
    }
    const rowKeys = {
      'pushDispatchId',
      'linkId',
      'fallDocumentId',
      'patientId',
      'createdAt',
    };
    final out = <RecentEmergencyItem>[];
    final seen = <String>{};
    String? previous;
    for (final row in value['items'] as List) {
      if (row is! Map<String, dynamic> ||
          row.length != rowKeys.length ||
          row.keys.any((key) => !rowKeys.contains(key)) ||
          ['pushDispatchId', 'linkId', 'fallDocumentId', 'patientId'].any(
            (key) =>
                row[key] is! String || !enrollmentSafeId(row[key] as String),
          )) {
        throw const EmergencyIncidentReadFailure();
      }
      final payload = parseEmergencyAlertPushPayload(row);
      final created = requireFixedPrecisionUtcCreatedAt(row['createdAt']).$1;
      if (payload == null ||
          !seen.add('${payload.linkId}/${payload.fallDocumentId}') ||
          (previous != null && created.compareTo(previous) > 0)) {
        throw const EmergencyIncidentReadFailure();
      }
      previous = created;
      out.add(
        RecentEmergencyItem._(
          payload: payload,
          patientId: row['patientId'] as String,
          createdAt: created,
        ),
      );
    }
    return List.unmodifiable(out);
  } catch (_) {
    throw const EmergencyIncidentReadFailure();
  }
}

/// Real account credential; local, read-only incident backend on 18273 only.
/// No retry, credential discovery, URL navigation or Firestore admin access.
class HttpEmergencyIncidentReader
    implements EmergencyIncidentReader, RecentEmergencyReader {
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
    return parseAuthorizedEmergencyIncident(
      await _request(
        uid: uid,
        path: '/v1/emergency-incidents:read',
        body: {
          'pushDispatchId': payload.pushDispatchId,
          'linkId': payload.linkId,
          'fallDocumentId': payload.fallDocumentId,
          'viewVersion': 2,
        },
      ),
      uid: uid,
      payload: payload,
      expectedVersion: 2,
    );
  }

  @override
  Future<List<RecentEmergencyItem>> recent({required String uid}) async =>
      parseRecentEmergencies(
        await _request(
          uid: uid,
          path: '/v1/emergency-incidents:recent',
          body: {},
        ),
        uid: uid,
      );

  Future<Object?> _request({
    required String uid,
    required String path,
    required Map<String, dynamic> body,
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
              url: base.replace(path: path),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: utf8.encode(jsonEncode(body)),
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
      return jsonDecode(utf8.decode(response.bodyBytes));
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
  int? expectedVersion,
}) {
  try {
    final version = value is Map<String, dynamic>
        ? value['schemaVersion']
        : null;
    final keys = {
      'schemaVersion',
      'projectId',
      'ownerUid',
      'pushDispatchId',
      'alert',
      'fall',
      if (version == 2) 'hospital',
    };
    if (value is! Map<String, dynamic> ||
        value.keys.toSet().difference(keys).isNotEmpty ||
        value.length != keys.length ||
        value['schemaVersion'] is! int ||
        (version != 1 && version != 2) ||
        (expectedVersion != null && version != expectedVersion) ||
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
    final hospital = version == 2 && value['hospital'] != null
        ? CaretakerHospitalResponse.parse(
            value['hospital'],
            patientId: patient,
            incidentId: payload.fallDocumentId,
          )
        : null;
    return AuthorizedEmergencyIncident(
      alert: alert,
      fall: fall,
      hospital: hospital,
    );
  } catch (_) {
    throw const EmergencyIncidentReadFailure();
  }
}
