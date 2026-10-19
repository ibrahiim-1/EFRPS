import 'dart:convert';
import 'dart:io';

import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/http_proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/io_push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:flutter_test/flutter_test.dart';

const _contractEnabled = bool.fromEnvironment(
  'EFRPS_ENROLLMENT_HTTP_CONTRACT',
);

const _firestoreHost = '127.0.0.1:8270';
const _firestoreProject = 'demo-efrps-accounts';
const _harnessPort = 18270;
const _appId = kEmergencyAlertPushAndroidAppId;

void main() {
  test(
    'Dart HTTP client matches the Python enrollment handler',
    () async {
      expect(
        Platform.environment['FIRESTORE_EMULATOR_HOST'],
        _firestoreHost,
        reason: 'This contract uses the isolated Firestore emulator only.',
      );
      final root = Directory.current.parent;
      final harness = File(
        '${root.path}${Platform.pathSeparator}ai${Platform.pathSeparator}'
        'verification${Platform.pathSeparator}serve_enrollment_http_harness.py',
      );
      expect(harness.existsSync(), isTrue);
      final python = Platform.environment['PYTHON'];
      final process = await Process.start(
        (python == null || python.isEmpty) ? 'python' : python,
        ['-m', 'ai.verification.serve_enrollment_http_harness'],
        workingDirectory: root.path,
        environment: Platform.environment,
      );
      final output = StringBuffer();
      final ready = process.stdout
          .transform(utf8.decoder)
          .listen(output.write);
      final errors = StringBuffer();
      final errorsDone = process.stderr
          .transform(utf8.decoder)
          .listen(errors.write);
      addTearDown(() async {
        await ready.cancel();
        await errorsDone.cancel();
        process.kill();
        await process.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => -1,
        );
      });
      final started = DateTime.now();
      while (!output.toString().contains(
        'enrollment_http_harness_ready port=$_harnessPort',
      )) {
        if (DateTime.now().difference(started) > const Duration(seconds: 20)) {
          fail(
            'Enrollment harness did not become ready. '
            '${errors.toString()}',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(output.toString(), contains('identity=mocked'));
      expect(output.toString(), contains('delivery=fake'));
      expect(output.toString(), contains('storage=firestore_emulator'));
      expect(output.toString(), contains('http=real'));

      final http = HttpClient();
      addTearDown(http.close);
      await _seed(http, 'careHttpA');
      await _seed(http, 'careHttpB');
      final backend = HttpProofOfReceiptEnrollmentBackend(
        destination: EnrollmentHttpDestination.parse(
          Uri.parse('http://127.0.0.1:$_harnessPort'),
        ),
        transport: const IoPushBridgeTransport(),
      );
      const ownerA = _Cred('careHttpA', 'mock:careHttpA');
      const ownerB = _Cred('careHttpB', 'mock:careHttpB');
      const tokenA = 'device-token-http-a';

      final began = await backend.begin(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpA',
        registrationToken: tokenA,
        enrollmentRequestId: 'enrollHttpA',
      );
      final proof = await _proofFor(http, 'enrollHttpA');
      expect('$began', isNot(contains(proof)));
      expect(began.status, 'pending');
      expect(began.installationId, 'instHttpA');
      expect(began.deliveryAccepted, isTrue);
      final status = await backend.status(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpA',
        enrollmentRequestId: 'enrollHttpA',
      );
      expect(status.enrollmentRequestId, began.enrollmentRequestId);
      expect('$status', isNot(contains(proof)));

      final confirmed = await backend.confirm(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpA',
        registrationToken: tokenA,
        enrollmentRequestId: 'enrollHttpA',
        proof: proof,
      );
      expect(confirmed.duplicate, isFalse);
      expect(confirmed.bindingGeneration, 1);
      expect(confirmed.active, isTrue);
      final replay = await backend.confirm(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpA',
        registrationToken: tokenA,
        enrollmentRequestId: 'enrollHttpA',
        proof: proof,
      );
      expect(replay.duplicate, isTrue);
      expect(replay.bindingGeneration, confirmed.bindingGeneration);
      expect(replay.registrationDocId, confirmed.registrationDocId);
      var stored = await _registration(
        http,
        'careHttpA',
        confirmed.registrationDocId,
      );
      expect(stored.bindingGeneration, 1);
      expect(stored.active, isTrue);

      await _arm(
        http,
        <String, Object?>{
          'responseOverride': <String, Object?>{
            'status': 200,
            'body': <String, Object?>{'proof': proof},
          },
        },
      );
      await _expectTransport(
        () => backend.begin(
          credential: ownerA,
          projectId: kEnrollmentHttpProjectId,
          androidAppId: _appId,
          installationId: 'instHttpA',
          registrationToken: tokenA,
          enrollmentRequestId: 'enrollHttpA',
        ),
        hidden: proof,
      );
      await _arm(
        http,
        <String, Object?>{
          'responseOverride': <String, Object?>{
            'status': 200,
            'body': <String, Object?>{
              'registrationDocId': confirmed.registrationDocId,
              'ownerUid': 'careHttpA',
              'projectId': kEnrollmentHttpProjectId,
              'androidAppId': _appId,
              'installationId': 'instOther',
              'bindingGeneration': 1,
              'active': true,
              'enrollmentRequestId': 'enrollHttpA',
              'duplicate': false,
            },
          },
        },
      );
      await _expectTransport(
        () => backend.confirm(
          credential: ownerA,
          projectId: kEnrollmentHttpProjectId,
          androidAppId: _appId,
          installationId: 'instHttpA',
          registrationToken: tokenA,
          enrollmentRequestId: 'enrollHttpA',
          proof: proof,
        ),
        hidden: proof,
      );
      await _arm(
        http,
        <String, Object?>{
          'responseOverride': <String, Object?>{
            'status': 400,
            'body': <String, Object?>{'error': 'Not A Code'},
          },
        },
      );
      await _expectTransport(
        () => backend.status(
          credential: ownerA,
          projectId: kEnrollmentHttpProjectId,
          androidAppId: _appId,
          installationId: 'instHttpA',
          enrollmentRequestId: 'enrollHttpA',
        ),
        hidden: 'Not A Code',
      );

      const wrongProof = 'wrong-proof-value';
      await backend.begin(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpWrong',
        registrationToken: 'device-token-http-wrong',
        enrollmentRequestId: 'enrollHttpWrong',
      );
      final wrong = await _expectBackend(
        () => backend.confirm(
          credential: ownerA,
          projectId: kEnrollmentHttpProjectId,
          androidAppId: _appId,
          installationId: 'instHttpWrong',
          registrationToken: 'device-token-http-wrong',
          enrollmentRequestId: 'enrollHttpWrong',
          proof: wrongProof,
        ),
        hidden: wrongProof,
      );
      expect(wrong.code, 'invalid_proof');
      expect(wrong.statusCode, 403);
      final missing = await _expectBackend(
        () => backend.begin(
          credential: const _Cred('careHttpC', 'mock:careHttpC'),
          projectId: kEnrollmentHttpProjectId,
          androidAppId: _appId,
          installationId: 'instHttpC',
          registrationToken: 'device-token-http-c',
          enrollmentRequestId: 'enrollHttpC',
        ),
        hidden: 'mock:careHttpC',
      );
      expect(missing.code, 'profile_ineligible');
      final anonymous = await _expectBackend(
        () => backend.begin(
          credential: const _Cred('careHttpA', 'plain-token'),
          projectId: kEnrollmentHttpProjectId,
          androidAppId: _appId,
          installationId: 'instHttpA',
          registrationToken: tokenA,
          enrollmentRequestId: 'enrollHttpAnon',
        ),
        hidden: 'plain-token',
      );
      expect(anonymous.code, 'unauthenticated');

      await backend.begin(
        credential: ownerB,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpB',
        registrationToken: tokenA,
        enrollmentRequestId: 'enrollHttpB',
      );
      final proofB = await _proofFor(http, 'enrollHttpB');
      final conflict = await _expectBackend(
        () => backend.confirm(
          credential: ownerB,
          projectId: kEnrollmentHttpProjectId,
          androidAppId: _appId,
          installationId: 'instHttpB',
          registrationToken: tokenA,
          enrollmentRequestId: 'enrollHttpB',
          proof: proofB,
        ),
        hidden: proofB,
      );
      expect(conflict.code, 'ownership_conflict');
      expect(conflict.statusCode, 409);
      stored = await _registration(
        http,
        'careHttpA',
        confirmed.registrationDocId,
      );
      expect(stored.bindingGeneration, 1);
      expect(stored.active, isTrue);

      final stale = await backend.deactivate(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpA',
        bindingGeneration: 9,
      );
      expect(stale.outcome, 'generation_mismatch');
      expect(stale.deactivated, isFalse);
      expect(stale.bindingGeneration, 9);
      stored = await _registration(
        http,
        'careHttpA',
        confirmed.registrationDocId,
      );
      expect(stored.bindingGeneration, 1);
      expect(stored.active, isTrue);
      final cleaned = await backend.deactivate(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpA',
        bindingGeneration: 1,
      );
      expect(cleaned.outcome, 'deactivated');
      expect(cleaned.deactivated, isTrue);
      expect(cleaned.bindingGeneration, 1);
      stored = await _registration(
        http,
        'careHttpA',
        confirmed.registrationDocId,
      );
      expect(stored.active, isFalse);
      expect(stored.bindingGeneration, 1);

      final before = await _calls(http);
      const lossToken = 'device-token-http-loss';
      await backend.begin(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpLoss',
        registrationToken: lossToken,
        enrollmentRequestId: 'enrollHttpLoss',
      );
      final lossProof = await _proofFor(http, 'enrollHttpLoss');
      await _arm(http, <String, Object?>{'dropNextConfirmResponse': true});
      await _expectTransport(
        () => backend.confirm(
          credential: ownerA,
          projectId: kEnrollmentHttpProjectId,
          androidAppId: _appId,
          installationId: 'instHttpLoss',
          registrationToken: lossToken,
          enrollmentRequestId: 'enrollHttpLoss',
          proof: lossProof,
        ),
        hidden: lossProof,
      );
      final recovered = await backend.confirm(
        credential: ownerA,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: _appId,
        installationId: 'instHttpLoss',
        registrationToken: lossToken,
        enrollmentRequestId: 'enrollHttpLoss',
        proof: lossProof,
      );
      expect(recovered.duplicate, isTrue);
      expect(recovered.bindingGeneration, 1);
      stored = await _registration(
        http,
        'careHttpA',
        recovered.registrationDocId,
      );
      expect(stored.bindingGeneration, 1);
      expect(stored.active, isTrue);
      expect(stored.ownerUid, 'careHttpA');
      final after = await _calls(http);
      expect(after['begin'], before['begin']! + 1);
      expect(after['confirm'], before['confirm']! + 2);
      expect(recovered.registrationDocId, isNot(confirmed.registrationDocId));
    },
    skip: _contractEnabled
        ? false
        : 'Set EFRPS_ENROLLMENT_HTTP_CONTRACT to run the isolated '
            'Dart/Python enrollment HTTP contract. A skip is not evidence '
            'that the contract passed.',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<void> _seed(HttpClient http, String uid) async {
  final response = await _request(
    http,
    'POST',
    Uri.parse(
      'http://$_firestoreHost/v1/projects/$_firestoreProject/databases/'
      '(default)/documents/users?documentId=$uid',
    ),
    <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer owner',
    },
    utf8.encode(
      jsonEncode(<String, Object?>{
        'fields': <String, Object?>{
          'role': <String, String>{'stringValue': 'caretaker'},
          'status': <String, String>{'stringValue': 'active'},
          'displayName': <String, String>{'stringValue': uid},
        },
      }),
    ),
  );
  if (response.code != 200) {
    throw StateError('Profile seed failed with HTTP ${response.code}.');
  }
}

Future<String> _proofFor(HttpClient http, String requestId) async {
  final response = await _request(
    http,
    'GET',
    Uri.parse('http://127.0.0.1:$_harnessPort/harness/delivered-challenges'),
    const <String, String>{},
    const <int>[],
  );
  if (response.code != 200) {
    throw StateError('Challenge read failed with HTTP ${response.code}.');
  }
  final payload = jsonDecode(utf8.decode(response.body));
  if (payload is! Map || payload['deliveries'] is! List) {
    throw StateError('Challenge read was not a delivery list.');
  }
  for (final item in payload['deliveries'] as List) {
    if (item is Map && item['enrollmentRequestId'] == requestId) {
      final proof = item['proof'];
      if (proof is String && proof.isNotEmpty) {
        expect(item.containsKey('registrationToken'), isFalse);
        return proof;
      }
    }
  }
  throw StateError('No delivered challenge for the enrollment request.');
}

Future<void> _arm(HttpClient http, Map<String, Object?> body) async {
  final response = await _request(
    http,
    'POST',
    Uri.parse('http://127.0.0.1:$_harnessPort/harness/faults'),
    <String, String>{'Content-Type': 'application/json'},
    utf8.encode(jsonEncode(body)),
  );
  if (response.code != 200) {
    throw StateError('Fault arm failed with HTTP ${response.code}.');
  }
}

Future<Map<String, int>> _calls(HttpClient http) async {
  final response = await _request(
    http,
    'GET',
    Uri.parse('http://127.0.0.1:$_harnessPort/harness/calls'),
    const <String, String>{},
    const <int>[],
  );
  if (response.code != 200) {
    throw StateError('Call count failed with HTTP ${response.code}.');
  }
  final payload = jsonDecode(utf8.decode(response.body));
  if (payload is! Map) {
    throw StateError('Call count was not an object.');
  }
  return <String, int>{
    'begin': _count(payload['begin']),
    'confirm': _count(payload['confirm']),
  };
}

int _count(Object? value) {
  if (value is int) {
    return value;
  }
  throw StateError('Call count was not an integer.');
}

Future<_StoredRegistration> _registration(
  HttpClient http,
  String uid,
  String docId,
) async {
  final response = await _request(
    http,
    'GET',
    Uri.parse(
      'http://$_firestoreHost/v1/projects/$_firestoreProject/databases/'
      '(default)/documents/users/$uid/deviceRegistrations/$docId',
    ),
    <String, String>{'Authorization': 'Bearer owner'},
    const <int>[],
  );
  if (response.code != 200) {
    throw StateError('Registration read failed with HTTP ${response.code}.');
  }
  final payload = jsonDecode(utf8.decode(response.body));
  if (payload is! Map || payload['fields'] is! Map) {
    throw StateError('Registration document has no fields.');
  }
  final fields = payload['fields'] as Map;
  return _StoredRegistration(
    ownerUid: _stringField(fields, 'ownerUid'),
    active: _boolField(fields, 'active'),
    bindingGeneration: _intField(fields, 'bindingGeneration'),
  );
}

String _stringField(Map<dynamic, dynamic> fields, String name) {
  final value = fields[name];
  if (value is Map && value['stringValue'] is String) {
    return value['stringValue'] as String;
  }
  throw StateError('Registration field $name was not a string.');
}

bool _boolField(Map<dynamic, dynamic> fields, String name) {
  final value = fields[name];
  if (value is Map && value['booleanValue'] is bool) {
    return value['booleanValue'] as bool;
  }
  throw StateError('Registration field $name was not a boolean.');
}

int _intField(Map<dynamic, dynamic> fields, String name) {
  final value = fields[name];
  if (value is Map && value['integerValue'] != null) {
    return int.parse(value['integerValue'].toString());
  }
  throw StateError('Registration field $name was not an integer.');
}

Future<void> _expectTransport(
  Future<Object?> Function() action, {
  required String hidden,
}) async {
  Object? error;
  try {
    await action();
  } catch (caught) {
    error = caught;
  }
  expect(error, isA<EnrollmentTransportException>());
  expect(error, isNot(isA<EnrollmentBackendException>()));
  expect('$error', isNot(contains(hidden)));
}

Future<EnrollmentBackendException> _expectBackend(
  Future<Object?> Function() action, {
  required String hidden,
}) async {
  Object? error;
  try {
    await action();
  } catch (caught) {
    error = caught;
  }
  expect(error, isA<EnrollmentBackendException>());
  expect('$error', isNot(contains(hidden)));
  return error! as EnrollmentBackendException;
}

Future<_HttpResult> _request(
  HttpClient http,
  String method,
  Uri uri,
  Map<String, String> headers,
  List<int> body,
) async {
  final request = await http.openUrl(method, uri);
  request.followRedirects = false;
  headers.forEach(request.headers.set);
  request.contentLength = body.length;
  request.add(body);
  final response = await request.close();
  final bytes = await response.fold<List<int>>(
    <int>[],
    (collected, chunk) => collected..addAll(chunk),
  );
  return _HttpResult(response.statusCode, bytes);
}

class _StoredRegistration {
  const _StoredRegistration({
    required this.ownerUid,
    required this.active,
    required this.bindingGeneration,
  });

  final String ownerUid;
  final bool active;
  final int bindingGeneration;
}

class _HttpResult {
  const _HttpResult(this.code, this.body);

  final int code;
  final List<int> body;
}

class _Cred implements PushAccountCredential {
  const _Cred(this.uid, this._token);

  @override
  final String uid;
  final String _token;

  @override
  Future<String?> bearerToken() async => _token;

  @override
  void release() {}

  @override
  String toString() => 'PushAccountCredential(uid: $uid)';
}
