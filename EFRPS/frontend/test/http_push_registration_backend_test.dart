import 'dart:async';
import 'dart:convert';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_state.dart';
import 'package:efrps_mobile/core/push/http_push_registration_backend.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_installation_store.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_registration_backend.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/core/push/push_registration_failure.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';

/// Injected credential and transport evidence.
///
/// These tests do not construct FirebaseAuth and do not prove the Auth SDK.
const _project = 'demo-efrps-accounts';
const _app = 'com.example.efrps_mobile';
const _doc = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _bridge = 'http://127.0.0.1:18260';

void main() {
  tearDown(() {
    debugEmergencyAlertPushEnabledOverride = null;
    debugEmergencyAlertPushEnvironmentOverride = null;
    debugEmergencyAlertPushForceAndroidOverride = null;
  });

  test('config rejects live project, non-loopback, and other demo ports', () {
    final provider = ScriptedCredentialProvider('care_a')
      ..tokens['care_a'] = 'token-a';
    for (final uri in <String>[
      'https://securetoken.google.com/demo-efrps-accounts',
      'http://203.0.113.10:18260',
      'http://127.0.0.1:9250',
      'http://127.0.0.1:9260',
      'http://127.0.0.1:8260',
      'http://user:secret@127.0.0.1:18260',
    ]) {
      expect(
        () => EmulatorPushBridgeConfig.parse(
          projectId: _project,
          baseUri: Uri.parse(uri),
        ),
        throwsA(
          isA<PushRegistrationFailure>().having(
            (error) => error.code,
            'code',
            PushRegistrationFailureCode.invalidConfiguration,
          ),
        ),
        reason: uri,
      );
    }
    expect(
      () => EmulatorPushBridgeConfig.parse(
        projectId: 'efrps-development-35b58',
        baseUri: Uri.parse(_bridge),
      ),
      throwsA(isA<PushRegistrationFailure>()),
    );
    expect(provider.credentialCalls, 0);
  });

  test('upsert, rotation, and exact deactivate use the owner token', () async {
    final harness = _harness();
    final backend = harness.backend;
    final created = await backend.upsertAndroidRegistration(
      projectId: _project,
      ownerUid: 'care_a',
      installationId: 'inst_a',
      registrationToken: 'synthetic-fcm-token-a',
      androidAppId: _app,
    );
    expect(created.bindingGeneration, 1);
    expect(created.active, isTrue);
    expect(_bearer(harness.transport.requests.single), 'token-a');

    harness.transport.script.add(_upsertBody(generation: 2));
    final rotated = await backend.upsertAndroidRegistration(
      projectId: _project,
      ownerUid: 'care_a',
      installationId: 'inst_a',
      registrationToken: 'synthetic-fcm-token-a2',
      androidAppId: _app,
    );
    expect(rotated.bindingGeneration, 2);
    expect(_bearer(harness.transport.requests.last), 'token-a');

    harness.transport.script.add(_deactivateBody(generation: 2));
    final deactivated = await backend.deactivateAndroidRegistration(
      projectId: _project,
      ownerUid: 'care_a',
      installationId: 'inst_a',
      bindingGeneration: 2,
    );
    expect(deactivated, isTrue);
    final deactivate = harness.transport.requests.last;
    expect(deactivate.url.path, kPushRegistrationBridgeDeactivatePath);
    expect(_bearer(deactivate), 'token-a');
    expect(jsonDecode(utf8.decode(deactivate.body))['bindingGeneration'], 2);
    expect(harness.provider.credentialCalls, 2);
    expect(harness.transport.requests.map(_bearer), isNot(contains('token-b')));
  });

  test('missing identity and uid change send no request', () async {
    final missing = _harness()..provider.sessionUid = null;
    await _expectCode(
      missing.backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_a',
        installationId: 'inst_a',
        registrationToken: 'synthetic-fcm-token-a',
        androidAppId: _app,
      ),
      PushRegistrationFailureCode.unauthenticated,
    );
    expect(missing.provider.credentialCalls, 0);
    expect(missing.transport.requests, isEmpty);

    final switched = _harness();
    final gate = Completer<void>();
    switched.provider.onCredential = () => gate.future;
    final pending = switched.backend.upsertAndroidRegistration(
      projectId: _project,
      ownerUid: 'care_a',
      installationId: 'inst_a',
      registrationToken: 'synthetic-fcm-token-a',
      androidAppId: _app,
    );
    await Future<void>.delayed(Duration.zero);
    switched.provider.sessionUid = 'care_b';
    gate.complete();
    await _expectCode(pending, PushRegistrationFailureCode.identityChanged);
    expect(switched.transport.requests, isEmpty);
  });

  test('wrong project is rejected before credentials or HTTP', () async {
    final harness = _harness();
    await _expectCode(
      harness.backend.upsertAndroidRegistration(
        projectId: 'efrps-development-35b58',
        ownerUid: 'care_a',
        installationId: 'inst_a',
        registrationToken: 'synthetic-fcm-token-a',
        androidAppId: _app,
      ),
      PushRegistrationFailureCode.invalidConfiguration,
    );
    expect(harness.provider.credentialCalls, 0);
    expect(harness.transport.requests, isEmpty);
  });

  test('account switch cleans A with A token and does not touch B', () async {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = _project;
    debugEmergencyAlertPushForceAndroidOverride = true;
    final session = await _readyCaretaker('care_a');
    final harness = _harness();
    harness.transport.script.add(_deactivateBody(generation: 1));
    final hold = Completer<void>();
    harness.transport.hold = hold;
    final messaging = FakePushMessagingAdapter()
      ..token = 'synthetic-fcm-token-a';
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: harness.backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_a'),
    );
    final enabling = controller.enableNotifications();
    for (var i = 0; i < 30 && harness.transport.requests.isEmpty; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(harness.transport.requests, hasLength(1));
    expect(_bearer(harness.transport.requests.single), 'token-a');

    session.profiles.profiles['care_b'] = _caretakerProfile('care_b');
    harness.provider.sessionUid = 'care_b';
    session.auth.restoreIdentity(
      AuthenticatedIdentity(uid: 'care_b', email: 'care_b@example.com'),
    );
    await Future<void>.delayed(Duration.zero);
    hold.complete();
    await enabling;
    await Future<void>.delayed(Duration.zero);

    expect(controller.state.phase, EmergencyAlertPushPhase.idle);
    expect(controller.state.registration, isNull);
    expect(harness.transport.requests, hasLength(2));
    final cleanup = harness.transport.requests.last;
    expect(cleanup.url.path, kPushRegistrationBridgeDeactivatePath);
    expect(_bearer(cleanup), 'token-a');
    final body = jsonDecode(utf8.decode(cleanup.body)) as Map<String, Object?>;
    expect(body['ownerUid'], 'care_a');
    expect(body['installationId'], 'inst_a');
    expect(body['bindingGeneration'], 1);
    expect(
      harness.transport.requests.where(
        (request) => _bearer(request) == 'token-b',
      ),
      isEmpty,
    );
    expect(
      harness.transport.requests.where((request) {
        final decoded = jsonDecode(utf8.decode(request.body));
        return decoded is Map && decoded['ownerUid'] == 'care_b';
      }),
      isEmpty,
    );
    controller.dispose();
    await messaging.dispose();
    session.accountSession.dispose();
    session.authSession.dispose();
  });

  test('expired cleanup credential fails closed without B token', () async {
    final harness = _harness();
    await harness.backend.upsertAndroidRegistration(
      projectId: _project,
      ownerUid: 'care_a',
      installationId: 'inst_a',
      registrationToken: 'synthetic-fcm-token-a',
      androidAppId: _app,
    );
    harness.issued.single.token = null;
    harness.provider.sessionUid = 'care_b';
    final calls = harness.provider.credentialCalls;
    final sent = harness.transport.requests.length;
    await _expectCode(
      harness.backend.deactivateAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_a',
        installationId: 'inst_a',
        bindingGeneration: 1,
      ),
      PushRegistrationFailureCode.cleanupUnavailable,
    );
    expect(harness.provider.credentialCalls, calls);
    expect(harness.transport.requests, hasLength(sent));
    expect(harness.transport.requests.map(_bearer), isNot(contains('token-b')));
  });

  test(
    'mismatched success does not become a registered controller state',
    () async {
      debugEmergencyAlertPushEnabledOverride = true;
      debugEmergencyAlertPushEnvironmentOverride = _project;
      debugEmergencyAlertPushForceAndroidOverride = true;
      final session = await _readyCaretaker('care_a');
      final harness = _harness();
      harness.transport.script
        ..clear()
        ..add(_upsertBody(ownerUid: 'care_b'));
      final messaging = FakePushMessagingAdapter()
        ..token = 'synthetic-fcm-token-a';
      final controller = EmergencyAlertPushController(
        accountSession: session.accountSession,
        messaging: messaging,
        registrationBackend: harness.backend,
        installationStore: MemoryPushInstallationStore(seedId: 'inst_a'),
      );
      await controller.enableNotifications();
      expect(controller.state.phase, EmergencyAlertPushPhase.failed);
      expect(controller.state.registration, isNull);
      expect(controller.state.lastError, isNot(contains('token-a')));
      expect(controller.state.lastError, contains('malformedResponse'));
      expect(messaging.autoInitEnabled, isFalse);
      controller.dispose();
      await messaging.dispose();
      session.accountSession.dispose();
      session.authSession.dispose();
    },
  );

  test(
    'auth, eligibility, conflict, timeout, and redirect are sanitized',
    () async {
      final cases = <_FailureCase>[
        _FailureCase(
          status: 401,
          body: {'error': 'unauthenticated'},
          code: PushRegistrationFailureCode.unauthenticated,
        ),
        _FailureCase(
          status: 403,
          body: {'error': 'profile_ineligible'},
          code: PushRegistrationFailureCode.profileIneligible,
        ),
        _FailureCase(
          status: 409,
          body: {'error': 'ownership_conflict'},
          code: PushRegistrationFailureCode.ownershipConflict,
        ),
        _FailureCase(
          status: 409,
          body: {'error': 'conflict'},
          code: PushRegistrationFailureCode.versionConflict,
        ),
      ];
      for (final item in cases) {
        final harness = _harness();
        harness.transport.script
          ..clear()
          ..add(
            PushBridgeResponse(
              statusCode: item.status,
              bodyBytes: utf8.encode(jsonEncode(item.body)),
              redirected: false,
            ),
          );
        await _expectCode(
          harness.backend.upsertAndroidRegistration(
            projectId: _project,
            ownerUid: 'care_a',
            installationId: 'inst_a',
            registrationToken: 'synthetic-secret-token',
            androidAppId: _app,
          ),
          item.code,
        );
        expect(harness.transport.requests, hasLength(1));
        expect(item.code.name, isNot(contains('synthetic-secret-token')));
      }

      final timeout = _harness();
      timeout.transport.failWith = TimeoutException('slow');
      await _expectCode(
        timeout.backend.upsertAndroidRegistration(
          projectId: _project,
          ownerUid: 'care_a',
          installationId: 'inst_a',
          registrationToken: 'synthetic-secret-token',
          androidAppId: _app,
        ),
        PushRegistrationFailureCode.timeout,
      );
      expect(timeout.transport.requests, hasLength(1));

      final redirect = _harness();
      redirect.transport.script
        ..clear()
        ..add(
          const PushBridgeResponse(
            statusCode: 302,
            bodyBytes: <int>[],
            redirected: true,
          ),
        );
      await _expectCode(
        redirect.backend.upsertAndroidRegistration(
          projectId: _project,
          ownerUid: 'care_a',
          installationId: 'inst_a',
          registrationToken: 'synthetic-secret-token',
          androidAppId: _app,
        ),
        PushRegistrationFailureCode.redirectRefused,
      );
      expect(redirect.transport.requests, hasLength(1));
    },
  );

  test('invalid generation is not a registered record', () async {
    final harness = _harness();
    harness.transport.script
      ..clear()
      ..add(_upsertBody(generation: 0));
    await _expectCode(
      harness.backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_a',
        installationId: 'inst_a',
        registrationToken: 'synthetic-fcm-token-a',
        androidAppId: _app,
      ),
      PushRegistrationFailureCode.malformedResponse,
    );
  });

  test('server generation mismatch does not claim deactivation', () async {
    final harness = _harness();
    await harness.backend.upsertAndroidRegistration(
      projectId: _project,
      ownerUid: 'care_a',
      installationId: 'inst_a',
      registrationToken: 'synthetic-fcm-token-a',
      androidAppId: _app,
    );
    harness.transport.script.add(
      PushBridgeResponse(
        statusCode: 200,
        bodyBytes: utf8.encode(
          jsonEncode({
            'deactivated': false,
            'outcome': 'generation_mismatch',
            'bindingGeneration': 1,
          }),
        ),
        redirected: false,
      ),
    );
    final deactivated = await harness.backend.deactivateAndroidRegistration(
      projectId: _project,
      ownerUid: 'care_a',
      installationId: 'inst_a',
      bindingGeneration: 1,
    );
    expect(deactivated, isFalse);
    expect(_bearer(harness.transport.requests.last), 'token-a');
  });

  test('session credential keeps A token and rejects a uid change', () async {
    final session = _FakeAuthSession();
    final userA = _FakeAuthUser('care_a', 'token-a');
    session.currentUser = userA;
    final provider = SessionPushCredentialProvider(session);
    final credential = await provider.credentialFor('care_a');
    session.currentUser = _FakeAuthUser('care_b', 'token-b');
    expect(credential, isNotNull);
    expect(credential!.uid, 'care_a');
    expect(await credential.bearerToken(), 'token-a');

    final changing = _FakeAuthSession();
    final slow = _FakeAuthUser('care_a', 'token-b');
    final gate = Completer<void>();
    slow.gate = () async {
      changing.currentUser = _FakeAuthUser('care_b', 'token-b');
      gate.complete();
    };
    changing.currentUser = slow;
    final changed = SessionPushCredentialProvider(changing);
    final pending = changed.credentialFor('care_a');
    await gate.future;
    expect(await pending, isNull);
  });

  test(
    'pending credential timeout releases the queue and ignores a late token',
    () async {
      final provider = PendingCredentialProvider();
      final transport = ScriptedTransport();
      final backend = _backend(
        provider,
        transport,
        timeout: const Duration(milliseconds: 120),
      );
      final first = backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_a',
        installationId: 'inst_a',
        registrationToken: 'synthetic-fcm-token-a',
        androidAppId: _app,
      );
      final second = backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_b',
        installationId: 'inst_b',
        registrationToken: 'synthetic-fcm-token-b',
        androidAppId: _app,
      );
      await Future.wait<void>([
        _expectCode(first, PushRegistrationFailureCode.timeout),
        _expectCode(second, PushRegistrationFailureCode.timeout),
      ]);
      expect(transport.requests, isEmpty);
      expect(provider.calls, ['care_a']);

      final late = FakePushCredential(uid: 'care_a', token: 'token-a');
      provider.stall!.complete(late);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(late.released, isTrue);
      expect(transport.requests, isEmpty);
      expect(transport.requests.map(_bearer), isNot(contains('token-b')));

      provider.sessionUid = 'care_c';
      transport.script.add(
        _upsertBody(ownerUid: 'care_c', installationId: 'inst_c'),
      );
      final recovered = await backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_c',
        installationId: 'inst_c',
        registrationToken: 'synthetic-fcm-token-c',
        androidAppId: _app,
      );
      expect(recovered.ownerUid, 'care_c');
      expect(transport.requests, hasLength(1));
      expect(_bearer(transport.requests.single), 'token-c');
      expect(provider.calls, ['care_a', 'care_c']);
    },
  );

  test(
    'pending cleanup bearer times out without another account token',
    () async {
      final provider = CleanupHangProvider();
      final transport = ScriptedTransport()..script.add(_upsertBody());
      final backend = _backend(
        provider,
        transport,
        timeout: const Duration(milliseconds: 120),
      );
      await backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_a',
        installationId: 'inst_a',
        registrationToken: 'synthetic-fcm-token-a',
        androidAppId: _app,
      );
      expect(transport.requests, hasLength(1));
      final cleanup = backend.deactivateAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_a',
        installationId: 'inst_a',
        bindingGeneration: 1,
      );
      await _expectCode(cleanup, PushRegistrationFailureCode.timeout);
      expect(transport.requests, hasLength(1));

      provider.hung!.hang.complete('token-b');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(transport.requests, hasLength(1));
      expect(provider.hung!.released, isTrue);

      provider.sessionUid = 'care_c';
      transport.script.add(
        _upsertBody(ownerUid: 'care_c', installationId: 'inst_c'),
      );
      await backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_c',
        installationId: 'inst_c',
        registrationToken: 'synthetic-fcm-token-c',
        androidAppId: _app,
      );
      expect(_bearer(transport.requests.last), 'token-c');
      expect(transport.requests.map(_bearer), isNot(contains('token-b')));
    },
  );

  test(
    'credential provider failures stay sanitized and the queue recovers',
    () async {
      final provider = ThrowingCredentialProvider();
      final transport = ScriptedTransport()..script.add(_upsertBody());
      final backend = _backend(provider, transport);
      await _expectCode(
        backend.upsertAndroidRegistration(
          projectId: _project,
          ownerUid: 'care_a',
          installationId: 'inst_a',
          registrationToken: 'synthetic-fcm-token-a',
          androidAppId: _app,
        ),
        PushRegistrationFailureCode.unavailable,
      );
      expect(transport.requests, isEmpty);
      final recovered = await backend.upsertAndroidRegistration(
        projectId: _project,
        ownerUid: 'care_a',
        installationId: 'inst_a',
        registrationToken: 'synthetic-fcm-token-a',
        androidAppId: _app,
      );
      expect(recovered.bindingGeneration, 1);
      expect(_bearer(transport.requests.single), 'token-a');
    },
  );

  test('unavailable backend still performs no registration HTTP', () async {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = _project;
    debugEmergencyAlertPushForceAndroidOverride = true;
    final session = await _readyCaretaker('care_a');
    final messaging = FakePushMessagingAdapter()
      ..token = 'synthetic-fcm-token-a';
    final transport = ScriptedTransport();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: const UnavailablePushRegistrationBackend(),
      installationStore: MemoryPushInstallationStore(seedId: 'inst_a'),
    );
    await controller.enableNotifications();
    expect(controller.state.phase, EmergencyAlertPushPhase.backendUnavailable);
    expect(messaging.setAutoInitCalls, 0);
    expect(messaging.getTokenCalls, 0);
    expect(transport.requests, isEmpty);
    controller.dispose();
    await messaging.dispose();
    session.accountSession.dispose();
    session.authSession.dispose();
  });
}

class _FailureCase {
  const _FailureCase({
    required this.status,
    required this.body,
    required this.code,
  });

  final int status;
  final Map<String, Object?> body;
  final PushRegistrationFailureCode code;
}

class _Harness {
  _Harness({
    required this.backend,
    required this.transport,
    required this.provider,
  });

  final HttpPushRegistrationBackend backend;
  final ScriptedTransport transport;
  final ScriptedCredentialProvider provider;

  List<FakePushCredential> get issued => provider.issued;
}

_Harness _harness() {
  final provider = ScriptedCredentialProvider('care_a')
    ..tokens['care_a'] = 'token-a'
    ..tokens['care_b'] = 'token-b';
  final transport = ScriptedTransport()..script.add(_upsertBody());
  return _Harness(
    backend: _backend(provider, transport),
    transport: transport,
    provider: provider,
  );
}

HttpPushRegistrationBackend _backend(
  PushRegistrationCredentialProvider provider,
  PushBridgeTransport transport, {
  Duration timeout = const Duration(seconds: 8),
}) {
  return HttpPushRegistrationBackend(
    config: EmulatorPushBridgeConfig.parse(
      projectId: _project,
      baseUri: Uri.parse(_bridge),
    ),
    credentials: provider,
    transport: transport,
    timeout: timeout,
  );
}

PushBridgeResponse _upsertBody({
  int generation = 1,
  String ownerUid = 'care_a',
  String installationId = 'inst_a',
}) {
  return PushBridgeResponse(
    statusCode: 200,
    bodyBytes: utf8.encode(
      jsonEncode({
        'registrationDocId': _doc,
        'ownerUid': ownerUid,
        'installationId': installationId,
        'bindingGeneration': generation,
        'active': true,
        'projectId': _project,
        'androidAppId': _app,
      }),
    ),
    redirected: false,
  );
}

PushBridgeResponse _deactivateBody({required int generation}) {
  return PushBridgeResponse(
    statusCode: 200,
    bodyBytes: utf8.encode(
      jsonEncode({
        'deactivated': true,
        'outcome': 'deactivated',
        'bindingGeneration': generation,
      }),
    ),
    redirected: false,
  );
}

String _bearer(PushBridgeRequest request) {
  final header = request.headers['Authorization'] ?? '';
  const prefix = 'Bearer ';
  return header.startsWith(prefix) ? header.substring(prefix.length) : header;
}

Future<void> _expectCode(
  Future<Object?> action,
  PushRegistrationFailureCode code,
) async {
  try {
    await action;
    fail('expected $code');
  } on PushRegistrationFailure catch (error) {
    expect(error.code, code);
    expect(error.toString(), 'PushRegistrationFailure(${code.name})');
    expect(error.toString(), isNot(contains('token')));
    expect(error.toString(), isNot(contains('Bearer')));
  }
}

class ScriptedTransport implements PushBridgeTransport {
  final List<PushBridgeRequest> requests = <PushBridgeRequest>[];
  final List<PushBridgeResponse> script = <PushBridgeResponse>[];
  Completer<void>? hold;
  Object? failWith;

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    requests.add(request);
    final pending = hold;
    hold = null;
    if (pending != null) {
      await pending.future;
    }
    final failure = failWith;
    if (failure != null) {
      failWith = null;
      throw failure;
    }
    return script.removeAt(0);
  }
}

class FakePushCredential implements PushAccountCredential {
  FakePushCredential({required this.uid, required this.token});

  @override
  final String uid;
  String? token;
  bool released = false;

  @override
  Future<String?> bearerToken() async {
    if (released) {
      return null;
    }
    return token;
  }

  @override
  void release() {
    released = true;
    token = null;
  }
}

class PendingCredentialProvider implements PushRegistrationCredentialProvider {
  String? sessionUid = 'care_a';
  final Map<String, String> tokens = <String, String>{
    'care_a': 'token-a',
    'care_b': 'token-b',
    'care_c': 'token-c',
  };
  final List<String> calls = <String>[];
  Completer<PushAccountCredential?>? stall;
  bool stallNext = true;

  @override
  String? get currentUid => sessionUid;

  @override
  Future<PushAccountCredential?> credentialFor(String uid) {
    calls.add(uid);
    if (stallNext) {
      stallNext = false;
      final gate = Completer<PushAccountCredential?>();
      stall = gate;
      return gate.future;
    }
    if (sessionUid != uid) {
      return Future<PushAccountCredential?>.value();
    }
    final token = tokens[uid];
    if (token == null) {
      return Future<PushAccountCredential?>.value();
    }
    return Future<PushAccountCredential?>.value(
      FakePushCredential(uid: uid, token: token),
    );
  }
}

class HangBearerCredential implements PushAccountCredential {
  HangBearerCredential({required this.uid, required this.token});

  @override
  final String uid;
  final String token;
  final hang = Completer<String?>();
  int reads = 0;
  bool released = false;

  @override
  Future<String?> bearerToken() {
    if (released) {
      return Future<String?>.value();
    }
    reads += 1;
    if (reads <= 2) {
      return Future<String?>.value(token);
    }
    return hang.future.then((value) => released ? null : value);
  }

  @override
  void release() {
    released = true;
  }
}

class CleanupHangProvider implements PushRegistrationCredentialProvider {
  String? sessionUid = 'care_a';
  HangBearerCredential? hung;

  @override
  String? get currentUid => sessionUid;

  @override
  Future<PushAccountCredential?> credentialFor(String uid) async {
    if (uid == 'care_a' && hung == null) {
      hung = HangBearerCredential(uid: uid, token: 'token-a');
      return hung;
    }
    if (sessionUid != uid) {
      return null;
    }
    return FakePushCredential(uid: uid, token: 'token-c');
  }
}

class ThrowingCredentialProvider implements PushRegistrationCredentialProvider {
  String? sessionUid = 'care_a';
  bool throwNext = true;

  @override
  String? get currentUid => sessionUid;

  @override
  Future<PushAccountCredential?> credentialFor(String uid) {
    if (throwNext) {
      throwNext = false;
      return Future<PushAccountCredential?>.error(
        StateError('secret-bearer-value'),
      );
    }
    if (sessionUid != uid) {
      return Future<PushAccountCredential?>.value();
    }
    return Future<PushAccountCredential?>.value(
      FakePushCredential(uid: uid, token: 'token-a'),
    );
  }
}

class ScriptedCredentialProvider implements PushRegistrationCredentialProvider {
  ScriptedCredentialProvider(this.sessionUid);

  String? sessionUid;
  final Map<String, String> tokens = <String, String>{};
  final List<FakePushCredential> issued = <FakePushCredential>[];
  int credentialCalls = 0;
  Future<void> Function()? onCredential;

  @override
  String? get currentUid => sessionUid;

  @override
  Future<PushAccountCredential?> credentialFor(String uid) async {
    credentialCalls += 1;
    final before = sessionUid;
    final hook = onCredential;
    if (hook != null) {
      await hook();
    }
    if (before != uid || sessionUid != uid) {
      return null;
    }
    final token = tokens[uid];
    if (token == null || token.isEmpty) {
      return null;
    }
    final credential = FakePushCredential(uid: uid, token: token);
    issued.add(credential);
    return credential;
  }
}

class _FakeAuthUser implements PushAuthUser {
  _FakeAuthUser(this.uid, this.token);

  @override
  final String uid;
  final String? token;
  Future<void> Function()? gate;

  @override
  Future<String?> idToken() async {
    final hook = gate;
    if (hook != null) {
      await hook();
    }
    return token;
  }
}

class _FakeAuthSession implements PushAuthSession {
  @override
  PushAuthUser? currentUser;
}

AccountProfile _caretakerProfile(String uid) => AccountProfile(
  uid: uid,
  email: '$uid@example.com',
  displayName: 'Care $uid',
  role: AccountRole.caretaker,
  status: AccountStatus.active,
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

Future<
  ({
    AuthSessionController authSession,
    AccountSessionController accountSession,
    FakeAuthService auth,
    FakeAccountProfileService profiles,
  })
>
_readyCaretaker(String uid) async {
  final auth = FakeAuthService(deferInitialEvent: true);
  final profiles = FakeAccountProfileService();
  profiles.profiles[uid] = _caretakerProfile(uid);
  final authSession = AuthSessionController(authService: auth);
  final accountSession = AccountSessionController(
    authSession: authSession,
    profileService: profiles,
  );
  auth.emitInitial(AuthenticatedIdentity(uid: uid, email: '$uid@example.com'));
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
  return (
    authSession: authSession,
    accountSession: accountSession,
    auth: auth,
    profiles: profiles,
  );
}
