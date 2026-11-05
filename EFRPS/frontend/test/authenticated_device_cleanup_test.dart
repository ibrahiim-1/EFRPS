import 'dart:async';
import 'dart:convert';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/push/authenticated_device_cleanup_controller.dart';
import 'package:efrps_mobile/core/push/authenticated_enrollment_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_device_cleanup_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_auth_service.dart';
import 'support/fake_account_profile_service.dart';

const _uid = 'synthetic-cleanup-owner',
    _install = 'auth-enroll-synthetic-cleanup';

class _Credential implements PushAccountCredential {
  @override
  final String uid;
  _Credential(this.uid);
  bool released = false;
  @override
  Future<String?> bearerToken() async =>
      released ? null : 'synthetic-$uid-token';
  @override
  void release() => released = true;
}

class _Credentials implements PushRegistrationCredentialProvider {
  _Credentials(this.auth);
  final FakeAuthService auth;
  final issued = <_Credential>[];
  Completer<void>? gate;
  @override
  String? get currentUid => auth.currentIdentity?.uid;
  @override
  Future<PushAccountCredential?> credentialFor(String uid) async {
    if (gate != null) await gate!.future;
    if (currentUid != uid) return null;
    final result = _Credential(uid);
    issued.add(result);
    return result;
  }
}

class _Lookup implements OwnedDeviceBindingLookup {
  int calls = 0;
  String? ownerOverride;
  Completer<OwnedDeviceBinding?>? gate;
  @override
  Future<OwnedDeviceBinding?> read({
    required PushAccountCredential credential,
    required String installationId,
  }) async {
    calls++;
    if (gate != null) return gate!.future;
    return OwnedDeviceBinding(
      ownerUid: ownerOverride ?? credential.uid,
      installationId: installationId,
      generation: 2,
      active: true,
    );
  }
}

class _Backend extends Fake implements ProofOfReceiptEnrollmentBackend {
  final generations = <int>[];
  String outcome = 'deactivated';
  bool fail = false;
  Completer<EnrollmentDeactivateResult>? gate;
  @override
  Future<EnrollmentDeactivateResult> deactivate({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required int bindingGeneration,
  }) async {
    generations.add(bindingGeneration);
    expect(await credential.bearerToken(), isNotNull);
    if (gate != null) return gate!.future;
    if (fail) throw StateError('synthetic-secret-must-not-render');
    return EnrollmentDeactivateResult(
      deactivated: outcome == 'deactivated',
      outcome: outcome,
      bindingGeneration: bindingGeneration,
    );
  }
}

class _Tokens extends Fake implements FcmTokenSource {}

Map<String, dynamic> _metadata() => {
  'schemaVersion': 1,
  'projectId': 'efrps-development-35b58',
  'androidAppId': 'com.example.efrps_mobile',
  'ownerUid': _uid,
  'installationId': _install,
  'registration': {
    'registrationDocId': 'ab' * 32,
    'bindingGeneration': 2,
    'active': true,
  },
};

class _Http implements PushBridgeTransport {
  final requests = <PushBridgeRequest>[];
  Map<String, dynamic> body = _metadata();
  int status = 200;
  bool redirected = false, oversized = false;
  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    requests.add(request);
    return PushBridgeResponse(
      statusCode: status,
      redirected: redirected,
      bodyBytes: oversized
          ? List.filled(4097, 65)
          : utf8.encode(jsonEncode(body)),
    );
  }
}

class _Harness {
  _Harness({Duration timeout = const Duration(seconds: 12)}) {
    profiles.profiles[_uid] = const AccountProfile(
      uid: _uid,
      email: 'synthetic@example.invalid',
      displayName: 'Synthetic owner',
      role: AccountRole.caretaker,
      status: AccountStatus.active,
    );
    authSession = AuthSessionController(authService: auth);
    account = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
    credentials = _Credentials(auth);
    enrollment = AuthenticatedEnrollmentController(
      accountSession: account,
      backend: backend,
      credentials: credentials,
      tokens: _Tokens(),
      messages: const Stream.empty(),
      pendingLifetime: const Duration(seconds: 300),
    );
    cleanup = AuthenticatedDeviceCleanupController(
      accountSession: account,
      credentials: credentials,
      lookup: lookup,
      backend: backend,
      enrollment: enrollment,
      installationId: _install,
      timeout: timeout,
    );
  }
  final auth = FakeAuthService(
    initialIdentity: const AuthenticatedIdentity(uid: _uid),
  );
  final profiles = FakeAccountProfileService();
  final lookup = _Lookup(), backend = _Backend();
  late final AuthSessionController authSession;
  late final AccountSessionController account;
  late final _Credentials credentials;
  late final AuthenticatedEnrollmentController enrollment;
  late final AuthenticatedDeviceCleanupController cleanup;
  Future<void> dispose() async {
    cleanup.dispose();
    enrollment.dispose();
    account.dispose();
    authSession.dispose();
    await profiles.dispose();
    await auth.dispose();
  }
}

Future<void> _settle() async {
  await pumpEventQueue();
  await Future<void>.delayed(Duration.zero);
}

void main() {
  test(
    'owned binding HTTP response is owner/device bound and request contains no proof or generation',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      final http = _Http(), credential = _Credential(_uid);
      final lookup = HttpOwnedDeviceBindingLookup(
        base: Uri.parse('http://127.0.0.1:18273'),
        credentials: h.credentials,
        transport: http,
      );
      final result = await lookup.read(
        credential: credential,
        installationId: _install,
      );
      expect(result!.generation, 2);
      expect(result.active, true);
      expect(http.requests.single.url.path, '/v1/device-registrations:read');
      expect(
        (jsonDecode(utf8.decode(http.requests.single.body)) as Map).keys
            .toSet(),
        {'projectId', 'androidAppId', 'installationId'},
      );
      expect(credential.released, false);
      credential.release();
    },
  );

  test(
    'owned binding HTTP parser rejects other owners/devices and malformed metadata',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      for (final change in [
        (Map<String, dynamic> data) => data['ownerUid'] = 'other-owner',
        (Map<String, dynamic> data) => data['installationId'] = 'other-device',
        (Map<String, dynamic> data) => data['schemaVersion'] = 1.0,
        (Map<String, dynamic> data) =>
            (data['registration'] as Map)['bindingGeneration'] = true,
        (Map<String, dynamic> data) =>
            (data['registration'] as Map)['registrationToken'] = 'SECRET',
      ]) {
        final http = _Http();
        change(http.body);
        await expectLater(
          HttpOwnedDeviceBindingLookup(
            base: Uri.parse('http://127.0.0.1:18273'),
            credentials: h.credentials,
            transport: http,
          ).read(credential: _Credential(_uid), installationId: _install),
          throwsA(isA<DeviceCleanupFailure>()),
        );
      }
    },
  );

  test(
    'owned binding HTTP client refuses redirect, denial and oversized response',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      for (final http in [
        _Http()..redirected = true,
        _Http()..status = 401,
        _Http()..status = 500,
        _Http()..oversized = true,
      ]) {
        await expectLater(
          HttpOwnedDeviceBindingLookup(
            base: Uri.parse('http://127.0.0.1:18273'),
            credentials: h.credentials,
            transport: http,
          ).read(credential: _Credential(_uid), installationId: _install),
          throwsA(isA<DeviceCleanupFailure>()),
        );
      }
    },
  );

  test(
    'late deactivate receipt cannot confirm cleanup in a signed-out session',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      await h.cleanup.check();
      h.backend.gate = Completer<EnrollmentDeactivateResult>();
      final action = h.cleanup.deactivateDisplayedGeneration();
      await _settle();
      await h.auth.signOut();
      await _settle();
      h.backend.gate!.complete(
        const EnrollmentDeactivateResult(
          deactivated: true,
          outcome: 'deactivated',
          bindingGeneration: 2,
        ),
      );
      await action;
      expect(h.cleanup.phase, DeviceCleanupPhase.idle);
      expect(h.cleanup.binding, isNull);
    },
  );

  test('lookup of another owner cannot enable a cleanup action', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _settle();
    h.lookup.ownerOverride = 'other-owner';
    await h.cleanup.check();
    expect(h.cleanup.phase, DeviceCleanupPhase.failed);
    expect(h.cleanup.binding, isNull);
    await h.cleanup.deactivateDisplayedGeneration();
    expect(h.backend.generations, isEmpty);
  });
  setUp(() {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushForceAndroidOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'efrps-development-35b58';
  });
  tearDown(() {
    debugEmergencyAlertPushEnabledOverride = null;
    debugEmergencyAlertPushForceAndroidOverride = null;
    debugEmergencyAlertPushEnvironmentOverride = null;
  });

  test(
    'check is explicit and mutation uses a second fresh owner credential for the displayed generation',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      expect(h.lookup.calls, 0);
      expect(h.credentials.issued, isEmpty);
      await h.cleanup.check();
      expect(h.lookup.calls, 1);
      expect(h.backend.generations, isEmpty);
      expect(h.cleanup.binding!.generation, 2);
      await h.cleanup.deactivateDisplayedGeneration();
      expect(h.backend.generations, [2]);
      expect(h.credentials.issued.length, 2);
      expect(
        identical(h.credentials.issued[0], h.credentials.issued[1]),
        false,
      );
      expect(h.credentials.issued.every((item) => item.released), true);
      expect(h.cleanup.phase, DeviceCleanupPhase.confirmed);
      expect(h.enrollment.isRegistered, false);
    },
  );

  test(
    'failed cleanup stays unconfirmed without retry or reenrollment',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      await h.cleanup.check();
      h.backend.fail = true;
      await h.cleanup.deactivateDisplayedGeneration();
      expect(h.cleanup.phase, DeviceCleanupPhase.failed);
      expect(h.backend.generations, [2]);
      expect(h.cleanup.binding, isNull);
      await h.cleanup.deactivateDisplayedGeneration();
      expect(h.backend.generations, [2]);
    },
  );

  test(
    'newer server generation requires another check, never an automatic replacement cleanup',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      await h.cleanup.check();
      h.backend.outcome = 'generation_mismatch';
      await h.cleanup.deactivateDisplayedGeneration();
      expect(h.cleanup.phase, DeviceCleanupPhase.changed);
      expect(h.cleanup.binding, isNull);
      await h.cleanup.deactivateDisplayedGeneration();
      expect(h.backend.generations, [2]);
    },
  );

  test(
    'account change fences a late lookup and never selects another owners binding',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      h.lookup.gate = Completer<OwnedDeviceBinding?>();
      final pending = h.cleanup.check();
      await _settle();
      await h.auth.signOut();
      await _settle();
      h.lookup.gate!.complete(
        const OwnedDeviceBinding(
          ownerUid: _uid,
          installationId: _install,
          generation: 2,
          active: true,
        ),
      );
      await pending;
      expect(h.cleanup.binding, isNull);
      expect(h.backend.generations, isEmpty);
      expect(h.cleanup.phase, DeviceCleanupPhase.idle);
    },
  );

  test(
    'duplicate checks do not create concurrent credential or lookup calls',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _settle();
      h.lookup.gate = Completer<OwnedDeviceBinding?>();
      final pending = h.cleanup.check();
      await _settle();
      await h.cleanup.check();
      expect(h.lookup.calls, 1);
      expect(h.credentials.issued.length, 1);
      h.lookup.gate!.complete(null);
      await pending;
      expect(h.cleanup.phase, DeviceCleanupPhase.missing);
    },
  );

  test(
    'credential arriving after deadline is released without lookup or mutation',
    () async {
      final h = _Harness(timeout: const Duration(milliseconds: 10));
      addTearDown(h.dispose);
      await _settle();
      h.credentials.gate = Completer<void>();
      await h.cleanup.check();
      expect(h.cleanup.phase, DeviceCleanupPhase.failed);
      h.credentials.gate!.complete();
      await _settle();
      expect(h.credentials.issued.single.released, true);
      expect(h.lookup.calls, 0);
      expect(h.backend.generations, isEmpty);
    },
  );

  testWidgets(
    'cleanup panel requires Check before Deactivate and hides SDK errors',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await tester.pump();
      await tester.pump();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AuthenticatedDeviceCleanupPanel(controller: h.cleanup),
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('device-cleanup-confirm')), findsNothing);
      await tester.tap(find.byKey(const Key('device-cleanup-check')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Server generation: 2'), findsOneWidget);
      h.backend.fail = true;
      await tester.tap(find.byKey(const Key('device-cleanup-confirm')));
      await tester.pump();
      await tester.pump();
      expect(
        find.text(
          'Cleanup is unconfirmed. Check this device registration again.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('synthetic-secret'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
