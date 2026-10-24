import 'dart:async';
import 'dart:convert';

import 'emergency_alert_push_feature.dart';
import 'proof_of_receipt_enrollment_backend.dart';
import 'push_bridge_transport.dart';
import 'push_registration_credentials.dart';
import 'token_fingerprint.dart';

/// Loopback HTTP mapping for the in-process confirmation handler.
///
/// These paths are the explicit contract exercised by the isolated harness.
/// They are not registered on the emulator registration bridge. The debug
/// enrollment FCM demo is the only app target that constructs the HTTP
/// client. `main.dart`, the token probe, and the registration demo do not.
const String kEnrollmentHttpBeginPath = '/v1/proof-of-receipt-enrollments:begin';
const String kEnrollmentHttpStatusPath =
    '/v1/proof-of-receipt-enrollments:status';
const String kEnrollmentHttpConfirmPath =
    '/v1/proof-of-receipt-enrollments:confirm';
const String kEnrollmentHttpDeactivatePath =
    '/v1/proof-of-receipt-enrollments:deactivate';

const int kEnrollmentHttpMaxBodyBytes = 8192;

const String kEnrollmentHttpProjectId = 'efrps-development-35b58';

const Set<String> _loopbackHosts = {'127.0.0.1', 'localhost', '::1'};

/// Ports this client must not treat as the enrollment harness.
const Set<int> kEnrollmentHttpForbiddenPorts = {
  8080,
  8088,
  8200,
  8210,
  8220,
  8230,
  8240,
  8250,
  8260,
  8270,
  9099,
  9200,
  9210,
  9230,
  9250,
  9260,
  18260,
  4472,
  4572,
};

final RegExp _safeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$');
final RegExp _sha256Hex = RegExp(r'^[a-f0-9]{64}$');
final RegExp _safeCode = RegExp(r'^[a-z_]{1,40}$');
final RegExp _proof = RegExp(r'^[A-Za-z0-9_-]{16,128}$');

const Set<String> _secretKeys = <String>{
  'proof',
  'registrationToken',
  'idToken',
  'challenge',
  'challengeSecret',
  'Authorization',
};

/// Status and code pairs `RegistrationConfirmationService.handle` returns.
const Map<int, Set<String>> _handlerErrors = <int, Set<String>>{
  400: <String>{'invalid_argument', 'project_mismatch', 'app_mismatch'},
  401: <String>{
    'unauthenticated',
    'expired',
    'revoked',
    'user_disabled',
    'user_not_found',
    'tenant_rejected',
    'emulator_rejected',
    'credential_unavailable',
    'credential_rejected',
    'certificate_unavailable',
    'revocation_unavailable',
    'project_rejected',
  },
  403: <String>{
    'challenge_expired',
    'challenge_exhausted',
    'challenge_rejected',
    'invalid_proof',
    'profile_ineligible',
    'uid_mismatch',
  },
  404: <String>{'not_found'},
  409: <String>{
    'challenge_undelivered',
    'challenge_uncertain',
    'conflict',
    'ownership_conflict',
    'challenge_consumed',
    'enrollment_conflict',
  },
  429: <String>{'pending_limit'},
};

const Set<String> _statuses = <String>{
  kEnrollmentStatusPending,
  kEnrollmentStatusDeliveryUncertain,
  kEnrollmentStatusDeliveryRejected,
  kEnrollmentStatusConfirmed,
  kEnrollmentStatusExhausted,
  kEnrollmentStatusExpired,
};

/// Transport or local failure. This is not a handler rejection.
///
/// A [code] of `timeout` means the wait ended. It does not mean the server
/// mutation was cancelled.
class EnrollmentTransportException implements Exception {
  const EnrollmentTransportException(this.code);

  final String code;

  @override
  String toString() {
    if (code == 'timeout') {
      return 'EnrollmentTransportException(timeout). '
          'A timeout does not cancel a server mutation.';
    }
    return 'EnrollmentTransportException($code)';
  }
}

/// Explicit loopback destination for the enrollment HTTP contract.
class EnrollmentHttpDestination {
  EnrollmentHttpDestination._(this.baseUri);

  final Uri baseUri;

  factory EnrollmentHttpDestination.parse(Uri baseUri) {
    if (baseUri.scheme != 'http' || !baseUri.hasPort) {
      throw const EnrollmentTransportException('invalid_configuration');
    }
    if (baseUri.userInfo.isNotEmpty ||
        baseUri.hasQuery ||
        baseUri.hasFragment ||
        (baseUri.path.isNotEmpty && baseUri.path != '/')) {
      throw const EnrollmentTransportException('invalid_configuration');
    }
    final host = _normalizeHost(baseUri.host);
    if (!_loopbackHosts.contains(host)) {
      throw const EnrollmentTransportException('invalid_configuration');
    }
    final port = baseUri.port;
    if (port <= 0 || port > 65535 || kEnrollmentHttpForbiddenPorts.contains(port)) {
      throw const EnrollmentTransportException('invalid_configuration');
    }
    return EnrollmentHttpDestination._(
      Uri(scheme: 'http', host: host, port: port),
    );
  }

  Uri resolve(String path) => baseUri.replace(path: path);
}

String _normalizeHost(String host) {
  final trimmed = host.trim().toLowerCase();
  if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
    return trimmed.substring(1, trimmed.length - 1);
  }
  return trimmed;
}

/// HTTP client for [ProofOfReceiptEnrollmentBackend].
///
/// Uses the initiating [PushAccountCredential] on each call. `ownerUid` in
/// the JSON body is that credential's uid, which the handler must match to
/// the verified identity. One monotonic deadline covers credential acquisition
/// and HTTP. Redirects are refused. There are no hidden retries.
class HttpProofOfReceiptEnrollmentBackend
    implements ProofOfReceiptEnrollmentBackend {
  HttpProofOfReceiptEnrollmentBackend({
    required EnrollmentHttpDestination destination,
    required PushBridgeTransport transport,
    this.timeout = const Duration(seconds: 8),
    this.maxResponseBytes = kEnrollmentHttpMaxBodyBytes,
  }) : _destination = destination,
       _transport = transport {
    if (timeout <= Duration.zero ||
        maxResponseBytes < 1 ||
        maxResponseBytes > kEnrollmentHttpMaxBodyBytes) {
      throw const EnrollmentTransportException('invalid_configuration');
    }
  }

  final EnrollmentHttpDestination _destination;
  final PushBridgeTransport _transport;
  final Duration timeout;
  final int maxResponseBytes;

  @override
  Future<EnrollmentChallengeView> begin({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
  }) async {
    _requireCommon(
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      enrollmentRequestId: enrollmentRequestId,
    );
    _requireToken(registrationToken);
    final payload = await _post(
      path: kEnrollmentHttpBeginPath,
      credential: credential,
      body: <String, Object?>{
        'ownerUid': credential.uid,
        'projectId': projectId,
        'androidAppId': androidAppId,
        'installationId': installationId,
        'registrationToken': registrationToken,
        'enrollmentRequestId': enrollmentRequestId,
      },
    );
    return _challengeView(
      payload,
      projectId: projectId,
      androidAppId: androidAppId,
      ownerUid: credential.uid,
      installationId: installationId,
      enrollmentRequestId: enrollmentRequestId,
      tokenFingerprint: tokenFingerprint(registrationToken),
    );
  }

  @override
  Future<EnrollmentChallengeView> status({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String enrollmentRequestId,
  }) async {
    _requireCommon(
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      enrollmentRequestId: enrollmentRequestId,
    );
    final payload = await _post(
      path: kEnrollmentHttpStatusPath,
      credential: credential,
      body: <String, Object?>{
        'ownerUid': credential.uid,
        'projectId': projectId,
        'androidAppId': androidAppId,
        'enrollmentRequestId': enrollmentRequestId,
      },
    );
    return _challengeView(
      payload,
      projectId: projectId,
      androidAppId: androidAppId,
      ownerUid: credential.uid,
      installationId: installationId,
      enrollmentRequestId: enrollmentRequestId,
    );
  }

  @override
  Future<EnrollmentConfirmation> confirm({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
    required String proof,
  }) async {
    _requireCommon(
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      enrollmentRequestId: enrollmentRequestId,
    );
    _requireToken(registrationToken);
    if (!_proof.hasMatch(proof)) {
      throw const EnrollmentBackendException('invalid_argument');
    }
    final payload = await _post(
      path: kEnrollmentHttpConfirmPath,
      credential: credential,
      body: <String, Object?>{
        'ownerUid': credential.uid,
        'projectId': projectId,
        'androidAppId': androidAppId,
        'installationId': installationId,
        'registrationToken': registrationToken,
        'enrollmentRequestId': enrollmentRequestId,
        'proof': proof,
      },
    );
    return _confirmation(
      payload,
      projectId: projectId,
      androidAppId: androidAppId,
      ownerUid: credential.uid,
      installationId: installationId,
      enrollmentRequestId: enrollmentRequestId,
    );
  }

  @override
  Future<EnrollmentDeactivateResult> deactivate({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required int bindingGeneration,
  }) async {
    _requireCommon(
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      enrollmentRequestId: 'generation',
    );
    if (bindingGeneration < 1) {
      throw const EnrollmentBackendException('invalid_argument');
    }
    final payload = await _post(
      path: kEnrollmentHttpDeactivatePath,
      credential: credential,
      body: <String, Object?>{
        'ownerUid': credential.uid,
        'projectId': projectId,
        'androidAppId': androidAppId,
        'installationId': installationId,
        'bindingGeneration': bindingGeneration,
      },
    );
    return _deactivate(payload, bindingGeneration: bindingGeneration);
  }

  Future<Map<String, Object?>> _post({
    required String path,
    required PushAccountCredential credential,
    required Map<String, Object?> body,
  }) async {
    final budget = Stopwatch()..start();
    if (credential.uid.isEmpty || !_safeId.hasMatch(credential.uid)) {
      throw const EnrollmentTransportException('credential_unavailable');
    }
    final token = await _tokenWithin(credential, budget);
    if (!_budgetOpen(budget)) {
      throw const EnrollmentTransportException('timeout');
    }
    final encoded = utf8.encode(jsonEncode(body));
    if (encoded.length > maxResponseBytes) {
      throw const EnrollmentBackendException('invalid_argument');
    }
    final httpBudget = _remaining(budget);
    final Future<PushBridgeResponse> responseFuture;
    try {
      responseFuture = _transport.send(
        PushBridgeRequest(
          url: _destination.resolve(path),
          headers: <String, String>{
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: encoded,
          timeout: httpBudget,
          maxResponseBytes: maxResponseBytes,
        ),
      );
    } on EnrollmentTransportException {
      rethrow;
    } catch (_) {
      throw const EnrollmentTransportException('unavailable');
    }
    final PushBridgeResponse response;
    try {
      response = await responseFuture.timeout(_remaining(budget));
    } on EnrollmentTransportException {
      _ignore(responseFuture);
      rethrow;
    } on TimeoutException {
      _ignore(responseFuture);
      throw const EnrollmentTransportException('timeout');
    } catch (_) {
      _ignore(responseFuture);
      throw const EnrollmentTransportException('unavailable');
    }
    if (!_budgetOpen(budget)) {
      throw const EnrollmentTransportException('timeout');
    }
    if (response.redirected ||
        (response.statusCode >= 300 && response.statusCode < 400)) {
      throw const EnrollmentTransportException('redirect_refused');
    }
    if (response.bodyBytes.length > maxResponseBytes) {
      throw const EnrollmentTransportException('malformed_response');
    }
    final decoded = _decodeObject(response.bodyBytes);
    if (_containsSecretKey(decoded)) {
      throw const EnrollmentTransportException('malformed_response');
    }
    if (response.statusCode == 200) {
      return decoded;
    }
    throw _rejection(response.statusCode, decoded);
  }

  /// Credential acquisition and HTTP share [timeout]. The borrowed credential
  /// is not released here; the enrollment controller owns that call.
  Future<String> _tokenWithin(
    PushAccountCredential credential,
    Stopwatch budget,
  ) async {
    final Future<String?> pending;
    try {
      pending = credential.bearerToken();
    } catch (_) {
      throw const EnrollmentTransportException('credential_unavailable');
    }
    if (!_budgetOpen(budget)) {
      _ignore(pending);
      throw const EnrollmentTransportException('timeout');
    }
    final String? token;
    try {
      token = await pending.timeout(_remaining(budget));
    } on TimeoutException {
      _ignore(pending);
      throw const EnrollmentTransportException('timeout');
    } on EnrollmentTransportException {
      _ignore(pending);
      rethrow;
    } catch (_) {
      _ignore(pending);
      throw const EnrollmentTransportException('credential_unavailable');
    }
    if (!_budgetOpen(budget)) {
      throw const EnrollmentTransportException('timeout');
    }
    if (token == null || token.isEmpty) {
      throw const EnrollmentTransportException('credential_unavailable');
    }
    return token;
  }

  Duration _remaining(Stopwatch budget) {
    final remaining = timeout - budget.elapsed;
    if (remaining <= Duration.zero) {
      throw const EnrollmentTransportException('timeout');
    }
    return remaining;
  }

  bool _budgetOpen(Stopwatch budget) => budget.elapsed < timeout;

  void _ignore(Future<Object?> pending) {
    unawaited(pending.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
  }

  /// Definite pairs returned by `RegistrationConfirmationService.handle`.
  ///
  /// A code is accepted only with the status the handler uses for it. Any
  /// other 4xx text, including a lowercase code the handler does not return,
  /// stays a transport failure. Status 500 `invalid_argument` is an internal
  /// handler rejection and is not treated as proof the mutation was refused.
  Exception _rejection(int status, Map<String, Object?> body) {
    final raw = body['error'];
    final codes = _handlerErrors[status];
    if (raw is! String || codes == null || !codes.contains(raw)) {
      return const EnrollmentTransportException('malformed_response');
    }
    return EnrollmentBackendException(raw, statusCode: status);
  }

  Map<String, Object?> _decodeObject(List<int> bytes) {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      if (value is! Map) {
        throw const EnrollmentTransportException('malformed_response');
      }
      return value.map((key, item) => MapEntry(key.toString(), item));
    } on EnrollmentTransportException {
      rethrow;
    } catch (_) {
      throw const EnrollmentTransportException('malformed_response');
    }
  }

  EnrollmentChallengeView _challengeView(
    Map<String, Object?> payload, {
    required String projectId,
    required String androidAppId,
    required String ownerUid,
    required String installationId,
    required String enrollmentRequestId,
    String? tokenFingerprint,
  }) {
    final fingerprint = payload['tokenFingerprint'];
    final digest = payload['challengeDigest'];
    final expiresRaw = payload['expiresAt'];
    final attempts = payload['attemptCount'];
    final status = payload['status'];
    DateTime? expiresAt;
    if (expiresRaw is String) {
      expiresAt = DateTime.tryParse(expiresRaw)?.toUtc();
    }
    if (payload['enrollmentRequestId'] != enrollmentRequestId ||
        payload['projectId'] != projectId ||
        payload['androidAppId'] != androidAppId ||
        payload['ownerUid'] != ownerUid ||
        payload['installationId'] != installationId ||
        status is! String ||
        !_statuses.contains(status) ||
        fingerprint is! String ||
        !_sha256Hex.hasMatch(fingerprint) ||
        (tokenFingerprint != null && fingerprint != tokenFingerprint) ||
        digest is! String ||
        !_sha256Hex.hasMatch(digest) ||
        expiresAt == null ||
        attempts is! int ||
        attempts < 0 ||
        payload['deliveryAccepted'] is! bool ||
        payload['policyName'] is! String ||
        !_safeId.hasMatch(payload['policyName'] as String)) {
      throw const EnrollmentTransportException('malformed_response');
    }
    return EnrollmentChallengeView(
      enrollmentRequestId: enrollmentRequestId,
      status: status,
      projectId: projectId,
      androidAppId: androidAppId,
      ownerUid: ownerUid,
      installationId: installationId,
      tokenFingerprint: fingerprint,
      challengeDigest: digest,
      expiresAt: expiresAt,
      attemptCount: attempts,
      deliveryAccepted: payload['deliveryAccepted'] as bool,
      policyName: payload['policyName'] as String,
    );
  }

  EnrollmentConfirmation _confirmation(
    Map<String, Object?> payload, {
    required String projectId,
    required String androidAppId,
    required String ownerUid,
    required String installationId,
    required String enrollmentRequestId,
  }) {
    final docId = payload['registrationDocId'];
    final generation = payload['bindingGeneration'];
    if (payload['ownerUid'] != ownerUid ||
        payload['projectId'] != projectId ||
        payload['androidAppId'] != androidAppId ||
        payload['installationId'] != installationId ||
        payload['enrollmentRequestId'] != enrollmentRequestId ||
        payload['active'] != true ||
        payload['duplicate'] is! bool ||
        docId is! String ||
        !_sha256Hex.hasMatch(docId) ||
        generation is! int ||
        generation < 1) {
      throw const EnrollmentTransportException('malformed_response');
    }
    return EnrollmentConfirmation(
      registrationDocId: docId,
      ownerUid: ownerUid,
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      bindingGeneration: generation,
      active: true,
      enrollmentRequestId: enrollmentRequestId,
      duplicate: payload['duplicate'] as bool,
    );
  }

  EnrollmentDeactivateResult _deactivate(
    Map<String, Object?> payload, {
    required int bindingGeneration,
  }) {
    final outcome = payload['outcome'];
    final generation = payload['bindingGeneration'];
    if (payload['deactivated'] is! bool ||
        outcome is! String ||
        !_safeCode.hasMatch(outcome) ||
        generation != bindingGeneration) {
      throw const EnrollmentTransportException('malformed_response');
    }
    return EnrollmentDeactivateResult(
      deactivated: payload['deactivated'] as bool,
      outcome: outcome,
      bindingGeneration: bindingGeneration,
    );
  }

  void _requireCommon({
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String enrollmentRequestId,
  }) {
    if (projectId != kEnrollmentHttpProjectId ||
        androidAppId != kEmergencyAlertPushAndroidAppId ||
        !_safeId.hasMatch(installationId) ||
        !_safeId.hasMatch(enrollmentRequestId)) {
      throw const EnrollmentBackendException('invalid_argument');
    }
  }

  void _requireToken(String token) {
    if (token.isEmpty ||
        token.length > 4096 ||
        token != token.trim() ||
        token.contains(' ') ||
        token.contains('\n') ||
        token.contains('\r')) {
      throw const EnrollmentBackendException('invalid_argument');
    }
  }

  bool _containsSecretKey(Map<String, Object?> payload) {
    for (final key in payload.keys) {
      if (_secretKeys.contains(key)) {
        return true;
      }
    }
    return false;
  }
}
