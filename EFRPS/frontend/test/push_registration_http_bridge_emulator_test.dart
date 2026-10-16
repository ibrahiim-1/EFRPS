import 'dart:convert';
import 'dart:io';

import 'package:efrps_mobile/core/push/http_push_registration_backend.dart';
import 'package:efrps_mobile/core/push/io_push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/core/push/push_registration_failure.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real Dart HTTP adapter against the dedicated Python bridge.
///
/// Credentials are Auth-emulator `accounts:signUp` ID tokens held by an
/// injected provider. This file does not import `firebase_auth` and does not
/// verify the FirebaseAuth SDK.
const _integration = bool.fromEnvironment('EFRPS_PUSH_BRIDGE_INTEGRATION');
const _bridgeBase = String.fromEnvironment('EFRPS_PUSH_BRIDGE_BASE');
const _authHost = String.fromEnvironment('EFRPS_AUTH_EMULATOR_HOST');
const _firestoreHost = String.fromEnvironment('EFRPS_FIRESTORE_EMULATOR_HOST');
const _project = 'demo-efrps-accounts';
const _app = 'com.example.efrps_mobile';

void main() {
  test(
    'dart HTTP adapter registers and deactivates on the dedicated bridge',
    () async {
      expect(_authHost, '127.0.0.1:9260');
      expect(_firestoreHost, '127.0.0.1:8260');
      expect(_bridgeBase, 'http://127.0.0.1:18260');

      final caretaker = await _signUp('push-flutter-bridge@example.com');
      final other = await _signUp('push-flutter-bridge-other@example.com');
      await _seedCaretaker(caretaker);
      await _seedCaretaker(other);

      final provider = _EmulatorTokenProvider({
        caretaker.uid: caretaker.idToken,
        other.uid: other.idToken,
      }, caretaker.uid);
      final backend = HttpPushRegistrationBackend(
        config: EmulatorPushBridgeConfig.parse(
          projectId: _project,
          baseUri: Uri.parse(_bridgeBase),
        ),
        credentials: provider,
        transport: const IoPushBridgeTransport(),
      );

      const token = 'synthetic-fcm-token-flutter-a';
      const rotated = 'synthetic-fcm-token-flutter-a2';
      final created = await backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: caretaker.uid,
        installationId: 'inst_flutter',
        registrationToken: token,
        androidAppId: _app,
      );
      expect(created.bindingGeneration, 1);
      expect(created.active, isTrue);
      expect(created.ownerUid, caretaker.uid);
      final stored = await _readRegistration(
        caretaker.uid,
        created.registrationDocId,
      );
      expect(stored['registrationToken'], token);
      expect(stored['active'], isTrue);

      final again = await backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: caretaker.uid,
        installationId: 'inst_flutter',
        registrationToken: token,
        androidAppId: _app,
      );
      expect(again.bindingGeneration, 1);
      expect(again.registrationDocId, created.registrationDocId);

      final next = await backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: caretaker.uid,
        installationId: 'inst_flutter',
        registrationToken: rotated,
        androidAppId: _app,
      );
      expect(next.bindingGeneration, 2);

      provider.current = other.uid;
      Object? conflict;
      try {
        await backend.upsertAndroidRegistration(
          projectId: _project,
          ownerUid: other.uid,
          installationId: 'inst_other',
          registrationToken: rotated,
          androidAppId: _app,
        );
      } on PushRegistrationFailure catch (error) {
        conflict = error.code;
      }
      expect(conflict, PushRegistrationFailureCode.ownershipConflict);
      final stillOwned = await _readRegistration(
        caretaker.uid,
        created.registrationDocId,
      );
      expect(stillOwned['registrationToken'], rotated);
      expect(stillOwned['ownerUid'], caretaker.uid);
      expect(stillOwned['active'], isTrue);

      provider.current = caretaker.uid;
      final deactivated = await backend.deactivateAndroidRegistration(
        projectId: _project,
        ownerUid: caretaker.uid,
        installationId: 'inst_flutter',
        bindingGeneration: 2,
      );
      expect(deactivated, isTrue);
      final after = await _readRegistration(
        caretaker.uid,
        created.registrationDocId,
      );
      expect(after['active'], isFalse);
    },
    skip: _integration
        ? false
        : 'Run npm run test:push-registration-bridge-flutter. '
              'This skip is not FirebaseAuth SDK verification.',
  );
}

class _EmulatorAccount {
  const _EmulatorAccount({
    required this.uid,
    required this.idToken,
    required this.email,
  });

  final String uid;
  final String idToken;
  final String email;
}

class _EmulatorTokenProvider implements PushRegistrationCredentialProvider {
  _EmulatorTokenProvider(this.tokens, this.current);

  final Map<String, String> tokens;
  String? current;

  @override
  String? get currentUid => current;

  @override
  Future<PushAccountCredential?> credentialFor(String uid) async {
    final before = current;
    final token = tokens[uid];
    if (before != uid || token == null || token.isEmpty) {
      return null;
    }
    if (current != uid) {
      return null;
    }
    return _HeldToken(uid: uid, token: token);
  }
}

class _HeldToken implements PushAccountCredential {
  _HeldToken({required this.uid, required String token}) : _token = token;

  @override
  final String uid;
  String? _token;

  @override
  Future<String?> bearerToken() async => _token;

  @override
  void release() {
    _token = null;
  }
}

Future<_EmulatorAccount> _signUp(String email) async {
  final payload = await _postJson(
    Uri.parse(
      'http://$_authHost/identitytoolkit.googleapis.com/v1/accounts:signUp'
      '?key=fake-api-key',
    ),
    {
      'email': email,
      'password': 'synthetic-auth-password',
      'returnSecureToken': true,
    },
  );
  final uid = payload['localId'];
  final idToken = payload['idToken'];
  if (uid is! String || idToken is! String || uid.isEmpty || idToken.isEmpty) {
    throw StateError('Auth emulator sign-up did not return an ID token.');
  }
  return _EmulatorAccount(uid: uid, idToken: idToken, email: email);
}

Future<void> _seedCaretaker(_EmulatorAccount account) async {
  final status = await _send(
    'POST',
    Uri.parse(
      'http://$_firestoreHost/v1/projects/$_project/databases/(default)/documents/users'
      '?documentId=${account.uid}',
    ),
    <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer owner',
    },
    utf8.encode(
      jsonEncode({
        'fields': {
          'displayName': {'stringValue': 'Caretaker'},
          'email': {'stringValue': account.email},
          'role': {'stringValue': 'caretaker'},
          'status': {'stringValue': 'active'},
        },
      }),
    ),
  );
  if (status.code != 200) {
    throw StateError('Profile seed failed with HTTP ${status.code}.');
  }
}

Future<Map<String, Object?>> _readRegistration(String uid, String docId) async {
  final response = await _send(
    'GET',
    Uri.parse(
      'http://$_firestoreHost/v1/projects/$_project/databases/(default)/documents/'
      'users/$uid/deviceRegistrations/$docId',
    ),
    <String, String>{'Authorization': 'Bearer owner'},
    const <int>[],
  );
  if (response.code != 200) {
    throw StateError('Registration read failed with HTTP ${response.code}.');
  }
  final payload =
      jsonDecode(utf8.decode(response.body)) as Map<String, Object?>;
  final fields = payload['fields'];
  if (fields is! Map) {
    throw StateError('Registration document has no fields.');
  }
  return <String, Object?>{
    'registrationToken': _stringField(fields, 'registrationToken'),
    'ownerUid': _stringField(fields, 'ownerUid'),
    'active': _boolField(fields, 'active'),
  };
}

String? _stringField(Map<Object?, Object?> fields, String name) {
  final value = fields[name];
  if (value is Map && value['stringValue'] is String) {
    return value['stringValue'] as String;
  }
  return null;
}

bool? _boolField(Map<Object?, Object?> fields, String name) {
  final value = fields[name];
  if (value is Map && value['booleanValue'] is bool) {
    return value['booleanValue'] as bool;
  }
  return null;
}

Future<Map<String, Object?>> _postJson(
  Uri url,
  Map<String, Object?> body,
) async {
  final response = await _send('POST', url, <String, String>{
    'Content-Type': 'application/json',
  }, utf8.encode(jsonEncode(body)));
  if (response.code != 200) {
    throw StateError('HTTP ${response.code} for ${url.path}.');
  }
  final decoded = jsonDecode(utf8.decode(response.body));
  if (decoded is! Map) {
    throw StateError('Expected a JSON object from ${url.path}.');
  }
  return decoded.map((key, value) => MapEntry(key.toString(), value));
}

Future<({int code, List<int> body})> _send(
  String method,
  Uri url,
  Map<String, String> headers,
  List<int> body,
) async {
  final client = HttpClient();
  client.findProxy = (_) => 'DIRECT';
  try {
    final request = await client.openUrl(method, url);
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    if (body.isNotEmpty) {
      request.contentLength = body.length;
      request.add(body);
    }
    final response = await request.close();
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
    }
    return (code: response.statusCode, body: bytes);
  } finally {
    client.close(force: true);
  }
}
