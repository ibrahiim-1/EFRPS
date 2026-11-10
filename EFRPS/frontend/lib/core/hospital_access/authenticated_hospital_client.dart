import 'dart:convert';

import '../accounts/account_profile_schema.dart';
import '../push/push_bridge_transport.dart';
import '../push/push_registration_credentials.dart';

class HospitalAccessFailure implements Exception {
  const HospitalAccessFailure([this.status = 503]);
  final int status;
}

class HospitalAccessContext {
  const HospitalAccessContext({
    required this.uid,
    required this.role,
    this.hospitalId,
    this.hospitalName,
  });
  final String uid;
  final AccountRole role;
  final String? hospitalId;
  final String? hospitalName;
}

class HospitalAccessReply {
  const HospitalAccessReply({required this.context, required this.result});
  final HospitalAccessContext context;
  final Map<String, dynamic> result;
}

abstract class HospitalAccessClient {
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  });
}

/// Only the bearer-protected 18275 API. No actor endpoint fallback or automatic retry.
class HttpHospitalAccessClient implements HospitalAccessClient {
  HttpHospitalAccessClient({
    required this.credentials,
    required this.transport,
    this.timeout = const Duration(seconds: 12),
    this.patientMonitoring = false,
    this.accountLinks = false,
  });
  final PushRegistrationCredentialProvider credentials;
  final PushBridgeTransport transport;
  final Duration timeout;
  final bool patientMonitoring;
  final bool accountLinks;
  static final endpoint = Uri.parse(
    'http://127.0.0.1:18275/v1/hospital-access',
  );

  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    final watch = Stopwatch()..start();
    Duration remaining() {
      final left = timeout - watch.elapsed;
      if (left <= Duration.zero || credentials.currentUid != uid) {
        throw const HospitalAccessFailure();
      }
      return left;
    }

    PushAccountCredential? credential;
    var abandoned = false;
    try {
      if (body.containsKey('actor') || body.containsKey('ownerUid')) {
        throw const HospitalAccessFailure(400);
      }
      remaining();
      final pending = credentials.credentialFor(uid);
      pending.then<void>((value) {
        if (abandoned) value?.release();
      }, onError: (Object _, StackTrace _) {});
      credential = await pending.timeout(remaining());
      if (credential == null || credential.uid != uid) {
        throw const HospitalAccessFailure();
      }
      final token = await credential.bearerToken().timeout(remaining());
      remaining();
      if (token == null ||
          token.isEmpty ||
          token.length > 8192 ||
          RegExp(r'[\s\x00]').hasMatch(token)) {
        throw const HospitalAccessFailure();
      }
      final response = await transport
          .send(
            PushBridgeRequest(
              url: accountLinks
                  ? Uri.parse('http://127.0.0.1:18275/v1/account-links')
                  : patientMonitoring
                  ? Uri.parse('http://127.0.0.1:18275/v1/patient-monitoring')
                  : endpoint,
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $token',
              },
              body: utf8.encode(jsonEncode(body)),
              timeout: remaining(),
              maxResponseBytes: 65536,
            ),
          )
          .timeout(remaining());
      remaining();
      if (response.redirected || response.bodyBytes.length > 65536) {
        throw const HospitalAccessFailure();
      }
      if (response.statusCode != 200) {
        throw HospitalAccessFailure(response.statusCode);
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      const keys = {
        'schemaVersion',
        'projectId',
        'ownerUid',
        'role',
        'hospitalId',
        'result',
      };
      if (data is! Map<String, dynamic> ||
          data.length != keys.length ||
          data.keys.any((key) => !keys.contains(key)) ||
          data['schemaVersion'] is! int ||
          data['schemaVersion'] != 1 ||
          data['projectId'] != 'efrps-development-35b58' ||
          data['ownerUid'] != uid ||
          data['result'] is! Map<String, dynamic>) {
        throw const HospitalAccessFailure();
      }
      final role = AccountRole.tryParse(data['role']);
      final hospital = data['hospitalId'];
      if ((accountLinks
              ? role != AccountRole.patient && role != AccountRole.caretaker
              : patientMonitoring
              ? role != AccountRole.patient
              : role != AccountRole.admin && role != AccountRole.hospital) ||
          (role != AccountRole.hospital
              ? hospital != null
              : hospital is! String ||
                    !RegExp(r'^hreg-[a-z0-9-]{1,80}$').hasMatch(hospital))) {
        throw const HospitalAccessFailure();
      }
      if (expected != null &&
          (expected.uid != uid ||
              expected.role != role ||
              expected.hospitalId != hospital)) {
        throw const HospitalAccessFailure(403);
      }
      final result = data['result'] as Map<String, dynamic>;
      final name = body['action'] == 'session'
          ? result['hospitalName']
          : expected?.hospitalName;
      if (!patientMonitoring &&
          !accountLinks &&
          body['action'] == 'session' &&
          ((result.length != 1 && result.length != 2) ||
              result.keys.any(
                (key) => key != 'hospitalName' && key != 'caseDiscovery',
              ) ||
              (result.containsKey('caseDiscovery') &&
                  result['caseDiscovery'] != true) ||
              !result.containsKey('hospitalName') ||
              (role == AccountRole.hospital
                  ? name is! String || name.trim().isEmpty || name.length > 100
                  : name != null))) {
        throw const HospitalAccessFailure();
      }
      return HospitalAccessReply(
        context: HospitalAccessContext(
          uid: uid,
          role: role!,
          hospitalId: hospital as String?,
          hospitalName: name as String?,
        ),
        result: result,
      );
    } on HospitalAccessFailure {
      rethrow;
    } catch (_) {
      throw const HospitalAccessFailure();
    } finally {
      abandoned = true;
      credential?.release();
    }
  }
}
