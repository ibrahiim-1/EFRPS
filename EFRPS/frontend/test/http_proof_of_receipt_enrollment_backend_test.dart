import 'dart:async';
import 'dart:convert';

import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/http_proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/core/push/token_fingerprint.dart';
import 'package:flutter_test/flutter_test.dart';

const _token = 'device-token-SECRET';
const _proof = 'proof-secret-value';
const _idToken = 'mock:care_http_a';

void main() {
  test('begin posts the handler fields and parses a challenge view', () async {
    final transport = _ScriptedTransport((request) {
      final decoded = jsonDecode(utf8.decode(request.body));
      expect(decoded, isA<Map>());
      final body = (decoded as Map).map(
        (key, value) => MapEntry(key.toString(), value),
      );
      expect(body.keys, <String>{
        'ownerUid',
        'projectId',
        'androidAppId',
        'installationId',
        'registrationToken',
        'enrollmentRequestId',
      });
      expect(request.headers['Authorization'], 'Bearer $_idToken');
      expect(request.url.path, kEnrollmentHttpBeginPath);
      return _json(200, _challenge(fingerprint: tokenFingerprint(_token)));
    });
    final view = await _backend(transport).begin(
      credential: _Cred('care_http_a', _idToken),
      projectId: kEnrollmentHttpProjectId,
      androidAppId: kEmergencyAlertPushAndroidAppId,
      installationId: 'inst_http',
      registrationToken: _token,
      enrollmentRequestId: 'enroll_http',
    );
    expect(view.status, kEnrollmentStatusPending);
    expect(view.installationId, 'inst_http');
    expect('$view', isNot(contains(_token)));
    expect('$view', isNot(contains(_proof)));
  });

  test('status omits installationId and rejects a mismatched view', () async {
    final transport = _ScriptedTransport((request) {
      final decoded = jsonDecode(utf8.decode(request.body));
      expect(decoded, isA<Map>());
      final body = (decoded as Map).map(
        (key, value) => MapEntry(key.toString(), value),
      );
      expect(body.containsKey('installationId'), isFalse);
      expect(body.containsKey('proof'), isFalse);
      final view = _challenge();
      view['installationId'] = 'inst_other';
      return _json(200, view);
    });
    Object? error;
    try {
      await _backend(transport).status(
        credential: _Cred('care_http_a', _idToken),
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        enrollmentRequestId: 'enroll_http',
      );
    } catch (caught) {
      error = caught;
    }
    expect(error, isA<EnrollmentTransportException>());
    expect('$error', isNot(contains(_idToken)));
  });

  test('handler invalid_proof stays a sanitized rejection', () async {
    final transport = _ScriptedTransport(
      (_) => _json(403, <String, Object?>{'error': 'invalid_proof'}),
    );
    Object? error;
    try {
      await _backend(transport).confirm(
        credential: _Cred('care_http_a', _idToken),
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
        proof: _proof,
      );
    } catch (caught) {
      error = caught;
    }
    expect(error, isA<EnrollmentBackendException>());
    final rejection = error! as EnrollmentBackendException;
    expect(rejection.code, 'invalid_proof');
    expect(rejection.statusCode, 403);
    expect('$rejection', isNot(contains(_proof)));
    expect('$rejection', isNot(contains(_token)));
    expect('$rejection', isNot(contains(_idToken)));
  });

  test('timeout does not claim the server mutation was cancelled', () async {
    final transport = _ScriptedTransport((_) => Completer<PushBridgeResponse>().future);
    Object? error;
    try {
      await _backend(
        transport,
        timeout: const Duration(milliseconds: 40),
      ).confirm(
        credential: _Cred('care_http_a', _idToken),
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
        proof: _proof,
      );
    } catch (caught) {
      error = caught;
    }
    expect(error, isA<EnrollmentTransportException>());
    expect((error! as EnrollmentTransportException).code, 'timeout');
    expect('$error', contains('does not cancel a server mutation'));
    expect(error, isNot(isA<EnrollmentBackendException>()));
  });

  test('redirects are refused without a retry', () async {
    var calls = 0;
    final transport = _ScriptedTransport((_) {
      calls += 1;
      return const PushBridgeResponse(
        statusCode: 302,
        bodyBytes: <int>[],
        redirected: true,
      );
    });
    Object? error;
    try {
      await _backend(transport).begin(
        credential: _Cred('care_http_a', _idToken),
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
      );
    } catch (caught) {
      error = caught;
    }
    expect((error! as EnrollmentTransportException).code, 'redirect_refused');
    expect(calls, 1);
    expect('$error', isNot(contains(_token)));
  });

  test('a confirmation for another installation is not adopted', () async {
    final transport = _ScriptedTransport((_) {
      final body = _confirmation();
      body['installationId'] = 'inst_other';
      return _json(200, body);
    });
    Object? error;
    try {
      await _backend(transport).confirm(
        credential: _Cred('care_http_a', _idToken),
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
        proof: _proof,
      );
    } catch (caught) {
      error = caught;
    }
    expect(error, isA<EnrollmentTransportException>());
    expect(error, isNot(isA<EnrollmentBackendException>()));
  });

  test('a challenge response that carries a proof is rejected', () async {
    final transport = _ScriptedTransport((_) {
      final body = _challenge(fingerprint: tokenFingerprint(_token));
      body['proof'] = _proof;
      return _json(200, body);
    });
    Object? error;
    try {
      await _backend(transport).begin(
        credential: _Cred('care_http_a', _idToken),
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
      );
    } catch (caught) {
      error = caught;
    }
    expect((error! as EnrollmentTransportException).code, 'malformed_response');
    expect('$error', isNot(contains(_proof)));
  });

  test('exact-generation deactivate keeps the requested generation', () async {
    final transport = _ScriptedTransport(
      (_) => _json(200, <String, Object?>{
        'deactivated': false,
        'outcome': 'generation_mismatch',
        'bindingGeneration': 4,
      }),
    );
    final result = await _backend(transport).deactivate(
      credential: _Cred('care_http_a', _idToken),
      projectId: kEnrollmentHttpProjectId,
      androidAppId: kEmergencyAlertPushAndroidAppId,
      installationId: 'inst_http',
      bindingGeneration: 4,
    );
    expect(result.outcome, 'generation_mismatch');
    expect(result.deactivated, isFalse);
    expect(result.bindingGeneration, 4);
  });

  test('a non-loopback destination is refused before transport', () async {
    expect(
      () => EnrollmentHttpDestination.parse(Uri.parse('http://example.com:18270')),
      throwsA(isA<EnrollmentTransportException>()),
    );
    expect(
      () => EnrollmentHttpDestination.parse(Uri.parse('http://127.0.0.1:18260')),
      throwsA(isA<EnrollmentTransportException>()),
    );
  });

  test('hung credential acquisition times out without an HTTP call', () async {
    final transport = _CountingTransport();
    final credential = _FutureCred(
      'care_http_a',
      Completer<String?>().future,
    );
    Object? error;
    try {
      await _backend(
        transport,
        timeout: const Duration(milliseconds: 40),
      ).begin(
        credential: credential,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
      );
    } catch (caught) {
      error = caught;
    }
    expect(error, isA<EnrollmentTransportException>());
    expect((error! as EnrollmentTransportException).code, 'timeout');
    expect('$error', contains('does not cancel a server mutation'));
    expect(transport.calls, 0);
    expect(credential.released, isFalse);
  });

  test('a credential that arrives after the deadline makes no HTTP call', () async {
    final transport = _CountingTransport();
    final gate = Completer<String?>();
    final credential = _FutureCred('care_http_a', gate.future);
    Object? error;
    try {
      await _backend(
        transport,
        timeout: const Duration(milliseconds: 40),
      ).begin(
        credential: credential,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
      );
    } catch (caught) {
      error = caught;
    }
    expect((error! as EnrollmentTransportException).code, 'timeout');
    gate.complete(_idToken);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(transport.calls, 0);
    expect(credential.released, isFalse);
    expect('$error', isNot(contains(_idToken)));
  });

  test('credential delay reduces the remaining HTTP budget', () async {
    const budget = Duration(milliseconds: 200);
    const delay = Duration(milliseconds: 50);
    final transport = _CountingTransport(
      (request) => _json(200, _challenge(fingerprint: tokenFingerprint(_token))),
    );
    await _backend(transport, timeout: budget).begin(
      credential: _FutureCred(
        'care_http_a',
        Future<String?>.delayed(delay, () => _idToken),
      ),
      projectId: kEnrollmentHttpProjectId,
      androidAppId: kEmergencyAlertPushAndroidAppId,
      installationId: 'inst_http',
      registrationToken: _token,
      enrollmentRequestId: 'enroll_http',
    );
    expect(transport.calls, 1);
    final handed = transport.timeouts.single;
    expect(handed, lessThan(budget));
    expect(handed, lessThan(budget - delay + const Duration(milliseconds: 20)));
    expect(handed, greaterThan(Duration.zero));
  });

  test('throwing credential and synchronous transport errors stay sanitized', () async {
    final leaked = StateError('raw credential $_idToken');
    final credential = _ThrowingCred('care_http_a', leaked);
    Object? credentialError;
    try {
      await _backend(_CountingTransport()).begin(
        credential: credential,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
      );
    } catch (caught) {
      credentialError = caught;
    }
    expect(credentialError, isA<EnrollmentTransportException>());
    expect(
      (credentialError! as EnrollmentTransportException).code,
      'credential_unavailable',
    );
    expect('$credentialError', isNot(contains(_idToken)));
    expect('$credentialError', isNot(contains('raw credential')));
    expect(credential.released, isFalse);

    final transport = _SyncThrowTransport(StateError('raw socket $_token'));
    Object? transportError;
    try {
      await _backend(transport).begin(
        credential: _Cred('care_http_a', _idToken),
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
      );
    } catch (caught) {
      transportError = caught;
    }
    expect(transportError, isA<EnrollmentTransportException>());
    expect((transportError! as EnrollmentTransportException).code, 'unavailable');
    expect(transportError, isNot(isA<EnrollmentBackendException>()));
    expect('$transportError', isNot(contains(_token)));
    expect('$transportError', isNot(contains('raw socket')));
  });

  test('an unknown lowercase 4xx code stays ambiguous', () async {
    const planted = 'unknown_code';
    final transport = _ScriptedTransport(
      (_) => _json(403, <String, Object?>{
        'error': planted,
        'detail': 'raw-handler-text',
      }),
    );
    Object? error;
    try {
      await _backend(transport).confirm(
        credential: _Cred('care_http_a', _idToken),
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_http',
        registrationToken: _token,
        enrollmentRequestId: 'enroll_http',
        proof: _proof,
      );
    } catch (caught) {
      error = caught;
    }
    expect(error, isA<EnrollmentTransportException>());
    expect(error, isNot(isA<EnrollmentBackendException>()));
    expect('$error', isNot(contains(planted)));
    expect('$error', isNot(contains('raw-handler-text')));
    expect('$error', isNot(contains(_proof)));
  });

  test('recognized handler errors keep their status and code', () async {
    const recognized = <(int, String)>[
      (400, 'invalid_argument'),
      (400, 'project_mismatch'),
      (400, 'app_mismatch'),
      (401, 'unauthenticated'),
      (401, 'expired'),
      (401, 'revoked'),
      (401, 'user_disabled'),
      (401, 'user_not_found'),
      (401, 'tenant_rejected'),
      (401, 'emulator_rejected'),
      (401, 'credential_unavailable'),
      (401, 'credential_rejected'),
      (401, 'certificate_unavailable'),
      (401, 'revocation_unavailable'),
      (401, 'project_rejected'),
      (403, 'challenge_expired'),
      (403, 'challenge_exhausted'),
      (403, 'challenge_rejected'),
      (403, 'invalid_proof'),
      (403, 'profile_ineligible'),
      (403, 'uid_mismatch'),
      (404, 'not_found'),
      (409, 'challenge_undelivered'),
      (409, 'challenge_uncertain'),
      (409, 'conflict'),
      (409, 'ownership_conflict'),
      (409, 'challenge_consumed'),
      (409, 'enrollment_conflict'),
      (429, 'pending_limit'),
    ];
    for (final pair in recognized) {
      final error = await _confirmError(
        pair.$1,
        pair.$2,
        detail: 'raw-handler-text',
      );
      expect(error, isA<EnrollmentBackendException>());
      final rejection = error as EnrollmentBackendException;
      expect(rejection.statusCode, pair.$1);
      expect(rejection.code, pair.$2);
      expect('$rejection', 'EnrollmentBackendException(${pair.$1}, ${pair.$2})');
      expect('$rejection', isNot(contains('raw-handler-text')));
    }
    for (final pair in const <(int, String)>[
      (400, 'invalid_proof'),
      (403, 'pending_limit'),
      (401, 'ownership_conflict'),
      (500, 'invalid_argument'),
    ]) {
      final error = await _confirmError(pair.$1, pair.$2);
      expect(error, isA<EnrollmentTransportException>());
      expect(error, isNot(isA<EnrollmentBackendException>()));
      expect('$error', isNot(contains(pair.$2)));
    }
  });

  test('timeout and response-size configuration are rejected', () {
    expect(
      () => HttpProofOfReceiptEnrollmentBackend(
        destination: EnrollmentHttpDestination.parse(
          Uri.parse('http://127.0.0.1:18270'),
        ),
        transport: _CountingTransport(),
        timeout: Duration.zero,
      ),
      throwsA(
        isA<EnrollmentTransportException>().having(
          (error) => error.code,
          'code',
          'invalid_configuration',
        ),
      ),
    );
    expect(
      () => HttpProofOfReceiptEnrollmentBackend(
        destination: EnrollmentHttpDestination.parse(
          Uri.parse('http://127.0.0.1:18270'),
        ),
        transport: _CountingTransport(),
        timeout: const Duration(milliseconds: -1),
      ),
      throwsA(isA<EnrollmentTransportException>()),
    );
    expect(
      () => HttpProofOfReceiptEnrollmentBackend(
        destination: EnrollmentHttpDestination.parse(
          Uri.parse('http://127.0.0.1:18270'),
        ),
        transport: _CountingTransport(),
        maxResponseBytes: 0,
      ),
      throwsA(isA<EnrollmentTransportException>()),
    );
    expect(
      () => HttpProofOfReceiptEnrollmentBackend(
        destination: EnrollmentHttpDestination.parse(
          Uri.parse('http://127.0.0.1:18270'),
        ),
        transport: _CountingTransport(),
        maxResponseBytes: kEnrollmentHttpMaxBodyBytes + 1,
      ),
      throwsA(isA<EnrollmentTransportException>()),
    );
  });
}

Future<Object> _confirmError(int status, String code, {String? detail}) async {
  final body = <String, Object?>{'error': code};
  if (detail != null) {
    body['detail'] = detail;
  }
  final transport = _ScriptedTransport((_) => _json(status, body));
  try {
    await _backend(transport).confirm(
      credential: _Cred('care_http_a', _idToken),
      projectId: kEnrollmentHttpProjectId,
      androidAppId: kEmergencyAlertPushAndroidAppId,
      installationId: 'inst_http',
      registrationToken: _token,
      enrollmentRequestId: 'enroll_http',
      proof: _proof,
    );
  } catch (caught) {
    return caught;
  }
  fail('confirm returned a success for HTTP $status');
}

HttpProofOfReceiptEnrollmentBackend _backend(
  PushBridgeTransport transport, {
  Duration timeout = const Duration(seconds: 2),
}) {
  return HttpProofOfReceiptEnrollmentBackend(
    destination: EnrollmentHttpDestination.parse(
      Uri.parse('http://127.0.0.1:18270'),
    ),
    transport: transport,
    timeout: timeout,
  );
}

PushBridgeResponse _json(int status, Map<String, Object?> body) {
  return PushBridgeResponse(
    statusCode: status,
    bodyBytes: utf8.encode(jsonEncode(body)),
    redirected: false,
  );
}

Map<String, Object?> _challenge({String? fingerprint}) {
  return <String, Object?>{
    'enrollmentRequestId': 'enroll_http',
    'status': 'pending',
    'projectId': kEnrollmentHttpProjectId,
    'androidAppId': kEmergencyAlertPushAndroidAppId,
    'ownerUid': 'care_http_a',
    'installationId': 'inst_http',
    'tokenFingerprint': fingerprint ?? 'ab' * 32,
    'challengeDigest': 'cd' * 32,
    'expiresAt': '2026-10-18T00:00:30.000000Z',
    'attemptCount': 0,
    'deliveryAccepted': true,
    'policyName': 'test',
  };
}

Map<String, Object?> _confirmation() {
  return <String, Object?>{
    'registrationDocId': 'ef' * 32,
    'ownerUid': 'care_http_a',
    'projectId': kEnrollmentHttpProjectId,
    'androidAppId': kEmergencyAlertPushAndroidAppId,
    'installationId': 'inst_http',
    'bindingGeneration': 1,
    'active': true,
    'enrollmentRequestId': 'enroll_http',
    'duplicate': false,
  };
}

class _Cred implements PushAccountCredential {
  _Cred(this.uid, this._token);

  @override
  final String uid;
  String? _token;

  @override
  Future<String?> bearerToken() async => _token;

  @override
  void release() {
    _token = null;
  }

  @override
  String toString() => 'PushAccountCredential(uid: $uid)';
}

class _ScriptedTransport implements PushBridgeTransport {
  _ScriptedTransport(this._handler);

  final FutureOr<PushBridgeResponse> Function(PushBridgeRequest request) _handler;

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    return _handler(request);
  }
}

class _FutureCred implements PushAccountCredential {
  _FutureCred(this.uid, this._pending);

  @override
  final String uid;
  final Future<String?> _pending;
  var released = false;

  @override
  Future<String?> bearerToken() => _pending;

  @override
  void release() {
    released = true;
  }

  @override
  String toString() => 'PushAccountCredential(uid: $uid)';
}

class _ThrowingCred implements PushAccountCredential {
  _ThrowingCred(this.uid, this._error);

  @override
  final String uid;
  final Object _error;
  var released = false;

  @override
  Future<String?> bearerToken() => throw _error;

  @override
  void release() {
    released = true;
  }

  @override
  String toString() => 'PushAccountCredential(uid: $uid)';
}

class _CountingTransport implements PushBridgeTransport {
  _CountingTransport([this._handler]);

  final PushBridgeResponse Function(PushBridgeRequest request)? _handler;
  var calls = 0;
  final timeouts = <Duration>[];

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    calls += 1;
    timeouts.add(request.timeout);
    final handler = _handler;
    if (handler == null) {
      return _json(200, _challenge(fingerprint: tokenFingerprint(_token)));
    }
    return handler(request);
  }
}

class _SyncThrowTransport implements PushBridgeTransport {
  _SyncThrowTransport(this._error);

  final Object _error;

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) {
    throw _error;
  }
}
