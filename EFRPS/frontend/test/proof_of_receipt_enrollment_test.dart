import 'dart:async';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_state.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_controller.dart';
import 'package:efrps_mobile/core/push/push_installation_store.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_registration_backend.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/core/push/token_fingerprint.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';

const _deviceToken = 'device-token-SECRET';
const _proof = 'proof-secret-value';
const _idTokenMark = 'super-secret-id-token';

AuthenticatedIdentity _id(String uid) =>
    AuthenticatedIdentity(uid: uid, email: '$uid@example.com');

AccountProfile _profile(
  String uid, {
  AccountRole role = AccountRole.caretaker,
}) {
  return AccountProfile(
    uid: uid,
    email: '$uid@example.com',
    displayName: 'Care $uid',
    role: role,
    status: AccountStatus.active,
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
  );
}

void _enablePush([String env = 'demo-efrps-accounts']) {
  debugEmergencyAlertPushEnabledOverride = true;
  debugEmergencyAlertPushEnvironmentOverride = env;
  debugEmergencyAlertPushForceAndroidOverride = true;
}

void _clearPush() {
  debugEmergencyAlertPushEnabledOverride = null;
  debugEmergencyAlertPushEnvironmentOverride = null;
  debugEmergencyAlertPushForceAndroidOverride = null;
}

Future<void> _settle() async {
  await pumpEventQueue();
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _until(bool Function() ready) async {
  for (var i = 0; i < 40; i++) {
    if (ready()) {
      return;
    }
    await pumpEventQueue();
    await Future<void>.delayed(Duration.zero);
  }
  expect(ready(), isTrue);
}

class _HeldCredential implements PushAccountCredential {
  _HeldCredential(this.uid, this._secret);

  @override
  final String uid;
  String? _secret;

  @override
  Future<String?> bearerToken() async {
    final secret = _secret;
    if (secret == null || secret.isEmpty) {
      return null;
    }
    return secret;
  }

  bool get released => _secret == null;

  @override
  void release() {
    _secret = null;
  }

  @override
  String toString() => 'PushAccountCredential(uid: $uid)';
}

class _ScriptedCredentials implements PushRegistrationCredentialProvider {
  _ScriptedCredentials(this.currentUid);

  @override
  String? currentUid;
  final List<String> requestedUids = <String>[];
  final Map<String, _HeldCredential> issued = <String, _HeldCredential>{};
  final List<_HeldCredential> issuedInOrder = <_HeldCredential>[];
  final List<Completer<void>> queuedCredentialGates = <Completer<void>>[];
  Completer<void>? credentialGate;
  Object? throwOnCredential;

  Completer<void>? _takeGate() {
    if (queuedCredentialGates.isNotEmpty) {
      return queuedCredentialGates.removeAt(0);
    }
    return credentialGate;
  }

  void releaseGates() {
    final queued = List<Completer<void>>.of(queuedCredentialGates);
    queuedCredentialGates.clear();
    for (final gate in queued) {
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
    final gate = credentialGate;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  @override
  Future<PushAccountCredential?> credentialFor(String uid) async {
    requestedUids.add(uid);
    final gate = _takeGate();
    if (gate != null) {
      await gate.future;
    }
    final failure = throwOnCredential;
    if (failure != null) {
      throw failure;
    }
    if (currentUid != uid) {
      return null;
    }
    final credential = _HeldCredential(uid, '$_idTokenMark-$uid');
    issued[uid] = credential;
    issuedInOrder.add(credential);
    return credential;
  }
}

class _GatedInstallationStore implements PushInstallationStore {
  _GatedInstallationStore(this.id);

  final String id;
  Completer<void>? gate;
  int calls = 0;

  @override
  Future<String> getOrCreateInstallationId() async {
    calls += 1;
    final pending = gate;
    if (pending != null) {
      await pending.future;
    }
    return id;
  }

  @override
  Future<void> clear() async {}

  void releaseGate() {
    final pending = gate;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
  }
}

class _World {
  _World({
    required this.authSession,
    required this.accountSession,
    required this.auth,
    required this.profiles,
    required this.backend,
    required this.credentials,
    required this.controller,
  });

  final AuthSessionController authSession;
  final AccountSessionController accountSession;
  final FakeAuthService auth;
  final FakeAccountProfileService profiles;
  final FakeProofOfReceiptEnrollmentBackend backend;
  final _ScriptedCredentials credentials;
  final ProofOfReceiptEnrollmentController controller;
  bool _disposed = false;

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    controller.dispose();
    credentials.releaseGates();
    backend.releaseGates();
    await pumpEventQueue();
    accountSession.dispose();
    authSession.dispose();
  }
}

Future<_World> _start({
  String uid = 'care_1',
  AccountRole role = AccountRole.caretaker,
  bool enablePush = true,
  Duration pendingLifetime = const Duration(minutes: 30),
  Duration operationTimeout = const Duration(seconds: 3),
  DateTime Function()? clock,
  String installationId = 'inst_1',
  PushInstallationStore? installationStore,
}) async {
  if (enablePush) {
    _enablePush();
  }
  final auth = FakeAuthService(deferInitialEvent: true);
  final profiles = FakeAccountProfileService();
  profiles.profiles[uid] = _profile(uid, role: role);
  final authSession = AuthSessionController(authService: auth);
  final accountSession = AccountSessionController(
    authSession: authSession,
    profileService: profiles,
  );
  auth.emitInitial(_id(uid));
  await _settle();
  final backend = FakeProofOfReceiptEnrollmentBackend(clock: clock);
  final credentials = _ScriptedCredentials(uid);
  final controller = ProofOfReceiptEnrollmentController(
    accountSession: accountSession,
    backend: backend,
    credentials: credentials,
    pendingLifetime: pendingLifetime,
    installationStore:
        installationStore ?? MemoryPushInstallationStore(seedId: installationId),
    clock: clock,
    operationTimeout: operationTimeout,
  );
  return _World(
    authSession: authSession,
    accountSession: accountSession,
    auth: auth,
    profiles: profiles,
    backend: backend,
    credentials: credentials,
    controller: controller,
  );
}

Map<String, String> _challenge({
  required String requestId,
  required String fingerprint,
  String ownerUid = 'care_1',
  String installationId = 'inst_1',
  String projectId = 'demo-efrps-accounts',
  String proof = _proof,
  String androidAppId = kEmergencyAlertPushAndroidAppId,
}) {
  return <String, String>{
    'type': kEnrollmentChallengeMessageType,
    'projectId': projectId,
    'androidAppId': androidAppId,
    'ownerUid': ownerUid,
    'installationId': installationId,
    'enrollmentRequestId': requestId,
    'tokenFingerprint': fingerprint,
    'proof': proof,
  };
}

void _expectNoSecrets(Object? value) {
  final text = '$value';
  expect(text, isNot(contains(_deviceToken)));
  expect(text, isNot(contains(_proof)));
  expect(text, isNot(contains(_idTokenMark)));
}

void main() {
  final worlds = <_World>[];

  test(
    'unobserved cleanup receipt cannot suppress a future generations failure',
    () async {
      final world = await _start();
      worlds.add(world);
      world.controller.reconcileVerifiedCleanup(
        ownerUid: 'care_1',
        projectId: 'demo-efrps-accounts',
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_1',
        bindingGeneration: 3,
        result: const EnrollmentDeactivateResult(
          deactivated: false,
          outcome: 'generation_mismatch',
          bindingGeneration: 3,
        ),
      );
      world.backend.confirmationBindingGeneration = 3;
      await world.controller.enroll(registrationToken: _deviceToken);
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      world.backend.deactivateError = const EnrollmentBackendException(
        'unauthenticated',
        statusCode: 401,
      );
      world.accountSession.retryProfileObservation();
      await _until(() => world.backend.deactivateCalls == 1);
      await _settle();
      expect(world.controller.state.cleanupUncertain, true);
    },
  );

  test(
    'fresh verified cleanup settles only its matching known generation',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 2;
      await world.controller.enroll(registrationToken: _deviceToken);
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      world.backend.deactivateError = const EnrollmentBackendException(
        'unauthenticated',
        statusCode: 401,
      );
      world.accountSession.retryProfileObservation();
      await _until(() => world.controller.state.cleanupUncertain);
      await _settle();
      void receipt(String uid, int generation) =>
          world.controller.reconcileVerifiedCleanup(
            ownerUid: uid,
            projectId: 'demo-efrps-accounts',
            androidAppId: kEmergencyAlertPushAndroidAppId,
            installationId: 'inst_1',
            bindingGeneration: generation,
            result: EnrollmentDeactivateResult(
              deactivated: true,
              outcome: 'deactivated',
              bindingGeneration: generation,
            ),
          );
      receipt('care_other', 2);
      expect(world.controller.state.cleanupUncertain, true);
      receipt('care_1', 3);
      expect(world.controller.state.cleanupUncertain, true);
      receipt('care_1', 2);
      expect(world.controller.state.cleanupUncertain, false);
      expect(world.controller.state.isRegistered, false);
      _expectNoSecrets(world.controller.state);
    },
  );

  test('fresh cleanup does not clear unknown confirmation recovery', () async {
    final world = await _start();
    worlds.add(world);
    await _loseConfirmation(world, generation: 7);
    world.controller.reconcileVerifiedCleanup(
      ownerUid: 'care_1',
      projectId: 'demo-efrps-accounts',
      androidAppId: kEmergencyAlertPushAndroidAppId,
      installationId: 'inst_1',
      bindingGeneration: 7,
      result: const EnrollmentDeactivateResult(
        deactivated: true,
        outcome: 'deactivated',
        bindingGeneration: 7,
      ),
    );
    expect(world.controller.state.cleanupUncertain, true);
    expect(world.controller.debugRetainedRecoveryCount, 1);
  });

  test(
    'late old cleanup failure cannot undo a newer verified cleanup receipt',
    () async {
      final world = await _start(
        operationTimeout: const Duration(milliseconds: 20),
      );
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 2;
      await world.controller.enroll(registrationToken: _deviceToken);
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      final gate = Completer<void>();
      world.backend.deactivateSteps.add(
        FakeDeactivateStep(
          gate: gate,
          error: const EnrollmentBackendException(
            'unauthenticated',
            statusCode: 401,
          ),
        ),
      );
      world.accountSession.retryProfileObservation();
      await _until(() => world.controller.state.cleanupUncertain);
      await _settle();
      world.controller.reconcileVerifiedCleanup(
        ownerUid: 'care_1',
        projectId: 'demo-efrps-accounts',
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_1',
        bindingGeneration: 2,
        result: const EnrollmentDeactivateResult(
          deactivated: true,
          outcome: 'deactivated',
          bindingGeneration: 2,
        ),
      );
      expect(world.controller.state.cleanupUncertain, false);
      gate.complete();
      await _settle();
      expect(world.controller.state.cleanupUncertain, false);
    },
  );

  tearDown(() async {
    for (final world in worlds) {
      await world.dispose();
    }
    worlds.clear();
    _clearPush();
  });

  test('sha256 matches the empty and abc vectors', () {
    expect(
      sha256Hex(const <int>[]),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    expect(
      tokenFingerprint('abc'),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    expect(kProposedEnrollmentPendingLifetime, const Duration(seconds: 300));
  });

  test(
    'matching challenge confirms and begin acceptance does not register',
    () async {
      final world = await _start();
      worlds.add(world);
      expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.idle);
      expect(world.backend.beginCalls, 0);

      await world.controller.enroll(registrationToken: _deviceToken);
      expect(
        world.controller.state.phase,
        ProofOfReceiptEnrollmentPhase.pending,
      );
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.controller.state.registration, isNull);
      expect(world.backend.beginCalls, 1);
      expect(
        world.backend.beginFingerprints.single,
        tokenFingerprint(_deviceToken),
      );
      final requestId = world.controller.state.enrollmentRequestId!;
      final fingerprint = world.controller.state.tokenFingerprint!;

      final statusCredential = world.credentials.issued['care_1']!;
      final status = await world.backend.status(
        credential: statusCredential,
        projectId: 'demo-efrps-accounts',
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_1',
        enrollmentRequestId: requestId,
      );
      expect(status, isA<EnrollmentChallengeView>());
      expect(status.deliveryAccepted, isTrue);
      expect(world.controller.state.isRegistered, isFalse);

      world.controller.receiveChallenge(
        _challenge(requestId: requestId, fingerprint: fingerprint),
      );
      await _until(() => world.controller.state.isRegistered);
      final registration = world.controller.state.registration!;
      expect(registration.ownerUid, 'care_1');
      expect(registration.bindingGeneration, 1);
      expect(registration.active, isTrue);
      expect(registration.duplicate, isFalse);
      expect(registration.enrollmentRequestId, requestId);
    expect(world.backend.confirmCalls, 1);
    expect(world.backend.confirmCredentialUids, <String>['care_1']);
    _expectNoSecrets(world.controller.state);

    world.credentials.currentUid = null;
    await world.auth.signOut();
    await _settle();
    await _until(() => world.backend.deactivateCalls == 1);
    expect(world.backend.deactivateCredentialUids, <String>['care_1']);
    expect(world.backend.deactivateGenerations, <int>[1]);
    expect(world.credentials.requestedUids, <String>['care_1']);
    expect(world.controller.state.registration, isNull);
    expect(world.controller.state.cleanupUncertain, isFalse);
      _expectNoSecrets(world.backend);
      _expectNoSecrets(
        parseEnrollmentChallengeMessage(
          _challenge(requestId: requestId, fingerprint: fingerprint),
        ),
      );
    },
  );

  test('challenge inside begin can confirm before begin returns', () async {
    final world = await _start();
    worlds.add(world);
    final gate = Completer<void>();
    world.backend.beginGate = gate;
    late String requestId;
    world.backend.onBeginEntered = () {
      expect(
        world.controller.state.phase,
        ProofOfReceiptEnrollmentPhase.pending,
      );
      requestId = world.controller.state.enrollmentRequestId!;
      final fingerprint = world.controller.state.tokenFingerprint!;
      expect(fingerprint, tokenFingerprint(_deviceToken));
      world.controller.receiveChallenge(
        _challenge(requestId: requestId, fingerprint: fingerprint),
      );
    };

    final enroll = world.controller.enroll(registrationToken: _deviceToken);
    await _until(() => world.controller.state.isRegistered);
    expect(world.backend.confirmCalls, 1);
    expect(gate.isCompleted, isFalse);
    gate.complete();
    await enroll;
    expect(world.controller.state.isRegistered, isTrue);
    expect(world.controller.state.registration!.bindingGeneration, 1);
    expect(world.backend.beginCalls, 1);
    expect(world.backend.confirmCalls, 1);
    expect(world.backend.deactivateCalls, 0);
  });

  test(
    'uncertain begin stays pending until a matching challenge confirms',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.beginError = const EnrollmentBackendException(
        'challenge_uncertain',
        statusCode: 409,
      );
      await world.controller.enroll(registrationToken: _deviceToken);
      expect(
        world.controller.state.phase,
        ProofOfReceiptEnrollmentPhase.pending,
      );
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.controller.state.lastError, 'challenge_uncertain');
      final requestId = world.controller.state.enrollmentRequestId!;
      world.controller.receiveChallenge(
        _challenge(
          requestId: requestId,
          fingerprint: tokenFingerprint(_deviceToken),
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      expect(world.backend.confirmCalls, 1);
    },
  );

  test(
    'begin timeout keeps pending and a later challenge can confirm',
    () async {
      final world = await _start(
        operationTimeout: const Duration(milliseconds: 40),
      );
      worlds.add(world);
      final gate = Completer<void>();
      world.backend.beginGate = gate;
      final enroll = world.controller.enroll(registrationToken: _deviceToken);
      await enroll;
      expect(
        world.controller.state.phase,
        ProofOfReceiptEnrollmentPhase.pending,
      );
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.controller.state.lastError, 'challenge_uncertain');
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      expect(world.backend.confirmCalls, 1);
      gate.complete();
      await pumpEventQueue();
      expect(world.controller.state.isRegistered, isTrue);
      expect(world.controller.state.registration!.bindingGeneration, 1);
    },
  );

  test('undelivered begin drops pending and does not confirm', () async {
    final world = await _start();
    worlds.add(world);
    world.backend.beginError = const EnrollmentBackendException(
      'challenge_undelivered',
      statusCode: 409,
    );
    await world.controller.enroll(registrationToken: _deviceToken);
    expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.failed);
    expect(world.controller.state.enrollmentRequestId, isNull);
    expect(world.controller.state.isRegistered, isFalse);
    world.controller.receiveChallenge(
      _challenge(
        requestId: 'enroll_lost_1',
        fingerprint: tokenFingerprint(_deviceToken),
      ),
    );
    await pumpEventQueue();
    expect(world.backend.confirmCalls, 0);
    expect(world.controller.state.isRegistered, isFalse);
  });

  test('begin view confirmed and deliveryAccepted do not register', () async {
    final world = await _start();
    worlds.add(world);
    world.backend.beginStatus = kEnrollmentStatusConfirmed;
    world.backend.beginDeliveryAccepted = true;
    await world.controller.enroll(registrationToken: _deviceToken);
    expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.pending);
    expect(world.controller.state.isRegistered, isFalse);
    world.controller.receiveChallenge(
      _challenge(
        requestId: world.controller.state.enrollmentRequestId!,
        fingerprint: world.controller.state.tokenFingerprint!,
      ),
    );
    await _until(() => world.controller.state.isRegistered);
    expect(world.backend.confirmCalls, 1);
  });

  test('unsolicited and mismatched challenges are ignored', () async {
    final world = await _start();
    worlds.add(world);
    final fingerprint = tokenFingerprint(_deviceToken);
    world.controller.receiveChallenge(
      _challenge(requestId: 'enroll_nobody_1', fingerprint: fingerprint),
    );
    world.controller.receiveChallenge(<String, dynamic>{
      'pushDispatchId': 'ab' * 32,
      'linkId': 'rel_1',
      'fallDocumentId': 'fall_secret_1',
      'url': 'https://evil.example',
    });
    await pumpEventQueue();
    expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.idle);
    expect(world.controller.state.enrollmentRequestId, isNull);
    expect(world.backend.confirmCalls, 0);
    expect(world.backend.beginCalls, 0);
    _expectNoSecrets(world.controller.state);
    expect('${world.controller.state}', isNot(contains('fall_secret_1')));

    await world.controller.enroll(registrationToken: _deviceToken);
    final requestId = world.controller.state.enrollmentRequestId!;
    final mismatched = <Map<String, String>>[
      _challenge(
        requestId: requestId,
        fingerprint: fingerprint,
        ownerUid: 'care_b',
      ),
      _challenge(
        requestId: requestId,
        fingerprint: fingerprint,
        installationId: 'inst_2',
      ),
      _challenge(requestId: 'enroll_other_1', fingerprint: fingerprint),
      _challenge(requestId: requestId, fingerprint: 'ab' * 32),
      _challenge(
        requestId: requestId,
        fingerprint: fingerprint,
        projectId: 'efrps-development-35b58',
      ),
      _challenge(
        requestId: requestId,
        fingerprint: fingerprint,
        proof: 'short',
      ),
      <String, String>{
        'type': 'not-a-challenge',
        'projectId': 'demo-efrps-accounts',
        'androidAppId': kEmergencyAlertPushAndroidAppId,
        'ownerUid': 'care_1',
        'installationId': 'inst_1',
        'enrollmentRequestId': requestId,
        'tokenFingerprint': fingerprint,
        'proof': _proof,
      },
    ];
    for (final message in mismatched) {
      world.controller.receiveChallenge(message);
    }
    await pumpEventQueue();
    expect(world.backend.confirmCalls, 0);
    expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.pending);
    expect(world.controller.state.enrollmentRequestId, requestId);

    await world.auth.signOut();
    world.credentials.currentUid = null;
    await _settle();
    world.controller.receiveChallenge(
      _challenge(requestId: requestId, fingerprint: fingerprint),
    );
    await pumpEventQueue();
    expect(world.backend.confirmCalls, 0);
    expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.idle);
    expect(world.controller.state.isRegistered, isFalse);
  });

  test('duplicate challenge callbacks start one confirmation', () async {
    final world = await _start();
    worlds.add(world);
    await world.controller.enroll(registrationToken: _deviceToken);
    final gate = Completer<void>();
    world.backend.confirmGate = gate;
    final message = _challenge(
      requestId: world.controller.state.enrollmentRequestId!,
      fingerprint: world.controller.state.tokenFingerprint!,
    );
    world.controller.receiveChallenge(message);
    world.controller.receiveChallenge(message);
    expect(world.backend.confirmCalls, 1);
    expect(
      world.controller.state.phase,
      ProofOfReceiptEnrollmentPhase.confirming,
    );
    gate.complete();
    await _until(() => world.controller.state.isRegistered);
    expect(world.backend.confirmCalls, 1);
  });

  test('account switch and sign-out during begin do not register', () async {
    final switched = await _start();
    worlds.add(switched);
    final beginGate = Completer<void>();
    switched.backend.beginGate = beginGate;
    final enroll = switched.controller.enroll(registrationToken: _deviceToken);
    await _until(
      () =>
          switched.controller.state.phase ==
          ProofOfReceiptEnrollmentPhase.pending,
    );
    switched.credentials.currentUid = 'care_b';
    switched.profiles.profiles['care_b'] = _profile('care_b');
    switched.auth.restoreIdentity(_id('care_b'));
    await _settle();
    expect(switched.controller.state.registration, isNull);
    expect(switched.controller.state.phase, ProofOfReceiptEnrollmentPhase.idle);
    beginGate.complete();
    await enroll;
    await pumpEventQueue();
    expect(switched.controller.state.isRegistered, isFalse);
    expect(switched.backend.confirmCalls, 0);
    expect(switched.backend.deactivateCalls, 0);
    expect(switched.credentials.requestedUids, <String>['care_1']);

    final signedOut = await _start();
    worlds.add(signedOut);
    final signOutGate = Completer<void>();
    signedOut.backend.beginGate = signOutGate;
    final second = signedOut.controller.enroll(registrationToken: _deviceToken);
    await _until(
      () =>
          signedOut.controller.state.phase ==
          ProofOfReceiptEnrollmentPhase.pending,
    );
    signedOut.credentials.currentUid = null;
    await signedOut.auth.signOut();
    await _settle();
    signOutGate.complete();
    await second;
    await pumpEventQueue();
    expect(signedOut.controller.state.isRegistered, isFalse);
    expect(signedOut.backend.confirmCalls, 0);
    expect(signedOut.backend.deactivateCalls, 0);
  });

  test(
    'late confirm after account switch deactivates that generation',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 4;
      await world.controller.enroll(registrationToken: _deviceToken);
      final gate = Completer<void>();
      world.backend.confirmGate = gate;
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(
        () =>
            world.controller.state.phase ==
            ProofOfReceiptEnrollmentPhase.confirming,
      );
      world.credentials.currentUid = 'care_b';
      world.profiles.profiles['care_b'] = _profile('care_b');
      world.auth.restoreIdentity(_id('care_b'));
      await _settle();
      expect(world.controller.state.registration, isNull);
      expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.idle);
      gate.complete();
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[4]);
      expect(world.credentials.requestedUids, <String>['care_1']);
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.controller.state.registration, isNull);
      expect(world.controller.state.cleanupUncertain, isFalse);
      _expectNoSecrets(world.controller.state);
    },
  );

  test(
    'sign-out during confirm cleans up with the initiating credential',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 2;
      await world.controller.enroll(registrationToken: _deviceToken);
      final gate = Completer<void>();
      world.backend.confirmGate = gate;
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(
        () =>
            world.controller.state.phase ==
            ProofOfReceiptEnrollmentPhase.confirming,
      );
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      expect(world.controller.state.registration, isNull);
      gate.complete();
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[2]);
      expect(world.credentials.requestedUids, <String>['care_1']);
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.controller.state.cleanupUncertain, isFalse);
    },
  );

  test(
    'cleanup failure stays uncertain and does not claim a rollback',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 3;
      world.backend.deactivateError = const EnrollmentBackendException(
        'conflict',
        statusCode: 409,
      );
      await world.controller.enroll(registrationToken: _deviceToken);
      final gate = Completer<void>();
      world.backend.confirmGate = gate;
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(
        () =>
            world.controller.state.phase ==
            ProofOfReceiptEnrollmentPhase.confirming,
      );
      world.credentials.currentUid = 'care_b';
      world.profiles.profiles['care_b'] = _profile('care_b');
      world.auth.restoreIdentity(_id('care_b'));
      await _settle();
      gate.complete();
      await _until(() => world.controller.state.cleanupUncertain);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[3]);
      expect(world.credentials.requestedUids, <String>['care_1']);
      expect(world.controller.state.registration, isNull);
      expect(world.controller.state.isRegistered, isFalse);
      expect(
        world.controller.state.lastError,
        kEnrollmentCleanupUncertainMessage,
      );
      expect(
        world.controller.state.lastError,
        contains('does not roll back a server mutation'),
      );
    },
  );

  test('generation mismatch does not mark cleanup uncertain', () async {
    final world = await _start();
    worlds.add(world);
    world.backend.confirmationBindingGeneration = 5;
    world.backend.deactivateResult = const EnrollmentDeactivateResult(
      deactivated: false,
      outcome: 'generation_mismatch',
      bindingGeneration: 5,
    );
    await world.controller.enroll(registrationToken: _deviceToken);
    final gate = Completer<void>();
    world.backend.confirmGate = gate;
    world.controller.receiveChallenge(
      _challenge(
        requestId: world.controller.state.enrollmentRequestId!,
        fingerprint: world.controller.state.tokenFingerprint!,
      ),
    );
    await _until(
      () =>
          world.controller.state.phase ==
          ProofOfReceiptEnrollmentPhase.confirming,
    );
    await world.auth.signOut();
    world.credentials.currentUid = null;
    await _settle();
    gate.complete();
    await _until(() => world.backend.deactivateCalls == 1);
    await pumpEventQueue();
    expect(world.backend.deactivateGenerations, <int>[5]);
    expect(world.backend.deactivateCredentialUids, <String>['care_1']);
    expect(world.controller.state.cleanupUncertain, isFalse);
    expect(world.controller.state.registration, isNull);
  });

  test(
    'confirm timeout after sign-out reports uncertainty then cleans up',
    () async {
      final world = await _start(
        operationTimeout: const Duration(milliseconds: 250),
      );
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 6;
      await world.controller.enroll(registrationToken: _deviceToken);
      final gate = Completer<void>();
      world.backend.confirmGate = gate;
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(
        () =>
            world.controller.state.phase ==
            ProofOfReceiptEnrollmentPhase.confirming,
      );
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(world.controller.state.cleanupUncertain, isTrue);
      expect(world.backend.deactivateCalls, 0);
      expect(world.controller.state.registration, isNull);
      expect(
        world.controller.state.lastError,
        kEnrollmentCleanupUncertainMessage,
      );
      gate.complete();
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[6]);
      expect(world.credentials.requestedUids, <String>['care_1']);
      expect(world.controller.state.cleanupUncertain, isFalse);
      expect(world.controller.state.isRegistered, isFalse);
    },
  );

  test('expiry requires an explicit retry with a new request id', () async {
    var now = DateTime.utc(2026, 10, 18, 12);
    final world = await _start(
      clock: () => now,
      pendingLifetime: const Duration(hours: 1),
    );
    worlds.add(world);
    world.backend.beginLifetime = const Duration(seconds: 1);
    await world.controller.enroll(registrationToken: _deviceToken);
    final expiredId = world.controller.state.enrollmentRequestId!;
    final fingerprint = world.controller.state.tokenFingerprint!;
    now = now.add(const Duration(seconds: 1));
    world.controller.receiveChallenge(
      _challenge(requestId: expiredId, fingerprint: fingerprint),
    );
    await pumpEventQueue();
    expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.expired);
    expect(world.backend.confirmCalls, 0);
    expect(world.controller.state.isRegistered, isFalse);

    world.backend.beginLifetime = const Duration(minutes: 5);
    await world.controller.enroll(registrationToken: _deviceToken);
    final retryId = world.controller.state.enrollmentRequestId!;
    expect(retryId, isNot(expiredId));
    world.controller.receiveChallenge(
      _challenge(requestId: expiredId, fingerprint: fingerprint),
    );
    await pumpEventQueue();
    expect(world.backend.confirmCalls, 0);
    world.controller.receiveChallenge(
      _challenge(requestId: retryId, fingerprint: fingerprint),
    );
    await _until(() => world.controller.state.isRegistered);
    expect(world.controller.state.registration!.enrollmentRequestId, retryId);
    expect(world.backend.confirmCalls, 1);
  });

  test(
    'local lifetime is the injected value when begin does not return',
    () async {
      var now = DateTime.utc(2026, 10, 18, 12);
      final world = await _start(
        clock: () => now,
        pendingLifetime: const Duration(seconds: 45),
        operationTimeout: const Duration(milliseconds: 40),
      );
      worlds.add(world);
      final gate = Completer<void>();
      world.backend.beginGate = gate;
      await world.controller.enroll(registrationToken: _deviceToken);
      expect(
        world.controller.state.phase,
        ProofOfReceiptEnrollmentPhase.pending,
      );
      final requestId = world.controller.state.enrollmentRequestId!;
      now = now.add(const Duration(seconds: 45));
      world.controller.receiveChallenge(
        _challenge(
          requestId: requestId,
          fingerprint: tokenFingerprint(_deviceToken),
        ),
      );
      await pumpEventQueue();
      expect(
        world.controller.state.phase,
        ProofOfReceiptEnrollmentPhase.expired,
      );
      expect(world.backend.confirmCalls, 0);
      gate.complete();
      await pumpEventQueue();
      expect(world.controller.state.isRegistered, isFalse);
    },
  );

  test(
    'a new controller has no pending enrollment after the old one is gone',
    () async {
      final first = await _start();
      worlds.add(first);
      await first.controller.enroll(registrationToken: _deviceToken);
      final requestId = first.controller.state.enrollmentRequestId!;
      final fingerprint = first.controller.state.tokenFingerprint!;
      first.controller.dispose();
      final second = ProofOfReceiptEnrollmentController(
        accountSession: first.accountSession,
        backend: first.backend,
        credentials: first.credentials,
        pendingLifetime: const Duration(minutes: 30),
        installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
      );
      addTearDown(second.dispose);
      expect(second.state.phase, ProofOfReceiptEnrollmentPhase.idle);
      expect(second.state.enrollmentRequestId, isNull);
      second.receiveChallenge(
        _challenge(requestId: requestId, fingerprint: fingerprint),
      );
      await pumpEventQueue();
      expect(first.backend.confirmCalls, 0);
      expect(second.state.enrollmentRequestId, isNull);
      expect(second.state.isRegistered, isFalse);
    },
  );

  test('replacement invalidates the previous begin', () async {
    final world = await _start();
    worlds.add(world);
    final firstGate = Completer<void>();
    world.backend.beginGate = firstGate;
    final first = world.controller.enroll(registrationToken: _deviceToken);
    await _until(
      () =>
          world.controller.state.phase == ProofOfReceiptEnrollmentPhase.pending,
    );
    final firstId = world.controller.state.enrollmentRequestId!;
    final secondGate = Completer<void>();
    world.backend.beginGate = secondGate;
    final second = world.controller.enroll(registrationToken: _deviceToken);
    await _until(() => world.controller.state.enrollmentRequestId != firstId);
    firstGate.complete();
    await first;
    await pumpEventQueue();
    expect(world.controller.state.isRegistered, isFalse);
    expect(world.controller.state.enrollmentRequestId, isNot(firstId));
    secondGate.complete();
    await second;
    expect(world.controller.state.phase, ProofOfReceiptEnrollmentPhase.pending);
    expect(world.backend.beginRequestIds.first, firstId);
    expect(world.backend.beginRequestIds.last, isNot(firstId));
    expect(world.controller.state.enrollmentRequestId, isNot(firstId));
    expect(world.backend.confirmCalls, 0);
  });

  test('default-off enroll does not call the backend', () async {
    final world = await _start(enablePush: false);
    worlds.add(world);
    expect(
      world.controller.state.phase,
      ProofOfReceiptEnrollmentPhase.inactive,
    );
    await world.controller.enroll(registrationToken: _deviceToken);
    world.controller.receiveChallenge(
      _challenge(
        requestId: 'enroll_ignored_1',
        fingerprint: tokenFingerprint(_deviceToken),
      ),
    );
    await pumpEventQueue();
    expect(world.backend.beginCalls, 0);
    expect(world.backend.confirmCalls, 0);
    expect(
      world.controller.state.phase,
      ProofOfReceiptEnrollmentPhase.inactive,
    );
  });

  test('empty token and a non-caretaker do not begin', () async {
    final caretaker = await _start();
    worlds.add(caretaker);
    await caretaker.controller.enroll(registrationToken: '   ');
    expect(caretaker.backend.beginCalls, 0);
    expect(caretaker.controller.state.enrollmentRequestId, isNull);
    expect(
      caretaker.controller.state.phase,
      ProofOfReceiptEnrollmentPhase.failed,
    );

    final patient = await _start(role: AccountRole.patient);
    worlds.add(patient);
    await patient.controller.enroll(registrationToken: _deviceToken);
    expect(patient.backend.beginCalls, 0);
    expect(patient.controller.state.enrollmentRequestId, isNull);
    expect(patient.controller.state.isRegistered, isFalse);
  });

  test('emulator registration still upserts without enrollment', () async {
    _enablePush();
    final session = await _readyCaretakerSession();
    final messaging = FakePushMessagingAdapter()..token = 'emulator-token';
    final registration = FakePushRegistrationBackend();
    final enrollment = FakeProofOfReceiptEnrollmentBackend();
    final push = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: registration,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    final proof = ProofOfReceiptEnrollmentController(
      accountSession: session.accountSession,
      backend: enrollment,
      credentials: _ScriptedCredentials('care_1'),
      pendingLifetime: const Duration(seconds: 30),
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    addTearDown(() async {
      proof.dispose();
      push.dispose();
      await messaging.dispose();
      session.accountSession.dispose();
      session.authSession.dispose();
    });

    await push.enableNotifications();
    await pumpEventQueue();
    expect(push.state.phase, EmergencyAlertPushPhase.registered);
    expect(registration.upsertCalls, 1);
    expect(enrollment.beginCalls, 0);
    expect(enrollment.confirmCalls, 0);
    expect(proof.state.phase, ProofOfReceiptEnrollmentPhase.idle);
    expect(messaging.getTokenCalls, 1);
  });

  test('regression: preparation deadline releases a late credential', () async {
    final world = await _start(
      operationTimeout: const Duration(milliseconds: 200),
    );
    worlds.add(world);
    final gate = Completer<void>();
    world.credentials.credentialGate = gate;
    final completed = Completer<void>();
    final enroll = world.controller.enroll(registrationToken: _deviceToken);
    enroll.whenComplete(completed.complete);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(completed.isCompleted, isTrue);
    expect(world.backend.beginCalls, 0);
    gate.complete();
    await enroll;
    await pumpEventQueue();
    expect(world.backend.beginCalls, 0);
    expect(world.credentials.issuedInOrder, isNotEmpty);
    expect(world.credentials.issuedInOrder.single.released, isTrue);
    expect(world.controller.state.isRegistered, isFalse);
  });

  test('regression: throwing credential acquisition does not begin', () async {
    final world = await _start();
    worlds.add(world);
    world.credentials.throwOnCredential = StateError(_idTokenMark);
    Object? error;
    try {
      await world.controller.enroll(registrationToken: _deviceToken);
    } catch (caught) {
      error = caught;
    }
    expect(error, isNull);
    expect(world.backend.beginCalls, 0);
    expect(world.controller.state.enrollmentRequestId, isNull);
    expect(world.controller.state.isRegistered, isFalse);
    _expectNoSecrets(world.controller.state);
  });

  test(
    'regression: same-UID sign-in does not continue an old preparation',
    () async {
      final world = await _start();
      worlds.add(world);
      final gate = Completer<void>();
      world.credentials.credentialGate = gate;
      final enroll = world.controller.enroll(registrationToken: _deviceToken);
      await _until(() => world.credentials.requestedUids.length == 1);
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      world.credentials.currentUid = 'care_1';
      world.auth.restoreIdentity(_id('care_1'));
      await _settle();
      gate.complete();
      await enroll;
      await pumpEventQueue();
      expect(world.backend.beginCalls, 0);
      expect(world.credentials.issuedInOrder.single.released, isTrue);
      expect(world.controller.state.isRegistered, isFalse);
      expect(
        world.controller.state.phase,
        isNot(ProofOfReceiptEnrollmentPhase.pending),
      );
    },
  );

  test('regression: replacement invalidates an outstanding preparation', () async {
    final world = await _start();
    worlds.add(world);
    final firstGate = Completer<void>();
    final secondGate = Completer<void>();
    world.credentials.queuedCredentialGates.addAll(<Completer<void>>[
      firstGate,
      secondGate,
    ]);
    final first = world.controller.enroll(registrationToken: _deviceToken);
    await _until(() => world.credentials.requestedUids.length == 1);
    final second = world.controller.enroll(registrationToken: _deviceToken);
    await _until(() => world.credentials.requestedUids.length == 2);
    firstGate.complete();
    await pumpEventQueue();
    expect(world.backend.beginCalls, 0);
    secondGate.complete();
    await first;
    await second;
    await pumpEventQueue();
    expect(world.backend.beginCalls, 1);
    expect(world.credentials.issuedInOrder.first.released, isTrue);
    expect(world.controller.state.isRegistered, isFalse);
  });

  test(
    'regression: installation lookup is inside the preparation deadline',
    () async {
      final store = _GatedInstallationStore('inst_1');
      final gate = Completer<void>();
      store.gate = gate;
      final world = await _start(
        operationTimeout: const Duration(milliseconds: 200),
        installationStore: store,
      );
      worlds.add(world);
      try {
        final completed = Completer<void>();
        final enroll = world.controller.enroll(registrationToken: _deviceToken);
        enroll.whenComplete(completed.complete);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(completed.isCompleted, isTrue);
        expect(world.credentials.requestedUids, isEmpty);
        expect(world.backend.beginCalls, 0);
        gate.complete();
        await enroll;
        await pumpEventQueue();
        expect(world.backend.beginCalls, 0);
        expect(world.credentials.requestedUids, isEmpty);
      } finally {
        store.releaseGate();
      }
    },
  );

  test(
    'regression: same-UID sign-in during installation lookup does not begin',
    () async {
      final store = _GatedInstallationStore('inst_1');
      final gate = Completer<void>();
      store.gate = gate;
      final world = await _start(installationStore: store);
      worlds.add(world);
      try {
        final enroll = world.controller.enroll(registrationToken: _deviceToken);
        await _until(() => store.calls == 1);
        world.credentials.currentUid = null;
        await world.auth.signOut();
        await _settle();
        world.credentials.currentUid = 'care_1';
        world.auth.restoreIdentity(_id('care_1'));
        await _settle();
        gate.complete();
        await enroll;
        await pumpEventQueue();
        expect(world.backend.beginCalls, 0);
        expect(world.credentials.requestedUids, isEmpty);
        expect(world.controller.state.isRegistered, isFalse);
      } finally {
        store.releaseGate();
      }
    },
  );

  test(
    'regression: expiry during confirmation keeps the cleanup credential',
    () async {
      var now = DateTime.utc(2026, 10, 18, 12);
      final world = await _start(
        clock: () => now,
        pendingLifetime: const Duration(hours: 1),
      );
      worlds.add(world);
      world.backend.beginLifetime = const Duration(seconds: 30);
      world.backend.confirmationBindingGeneration = 4;
      await world.controller.enroll(registrationToken: _deviceToken);
      final requestId = world.controller.state.enrollmentRequestId!;
      final fingerprint = world.controller.state.tokenFingerprint!;
      final gate = Completer<void>();
      world.backend.confirmGate = gate;
      world.controller.receiveChallenge(
        _challenge(requestId: requestId, fingerprint: fingerprint),
      );
      await _until(
        () =>
            world.controller.state.phase ==
            ProofOfReceiptEnrollmentPhase.confirming,
      );
      now = now.add(const Duration(seconds: 31));
      world.controller.receiveChallenge(
        _challenge(requestId: requestId, fingerprint: fingerprint),
      );
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      gate.complete();
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[4]);
      expect(world.controller.state.cleanupUncertain, isFalse);
      expect(world.controller.state.isRegistered, isFalse);
    },
  );

  test(
    'regression: a later cleanup success does not hide an earlier failure',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 1;
      await world.controller.enroll(registrationToken: _deviceToken);
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      final failGate = Completer<void>();
      final successGate = Completer<void>();
      world.backend.deactivateSteps.add(
        FakeDeactivateStep(
          gate: failGate,
          error: const EnrollmentBackendException('conflict', statusCode: 409),
        ),
      );
      world.backend.deactivateSteps.add(FakeDeactivateStep(gate: successGate));
      world.backend.confirmationBindingGeneration = 2;
      await world.controller.enroll(registrationToken: _deviceToken);
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      failGate.complete();
      await _until(() => world.controller.state.cleanupUncertain);
      successGate.complete();
      await _until(() => world.backend.deactivateCalls == 2);
      await pumpEventQueue();
      expect(world.controller.state.cleanupUncertain, isTrue);
      expect(world.backend.deactivateGenerations, <int>[1, 2]);
      expect(
        world.controller.state.unresolvedOperations
            .map((operation) => operation.bindingGeneration)
            .toList(),
        <int?>[1],
      );
    },
  );

  test(
    'regression: an earlier cleanup success does not hide a later failure',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 1;
      await world.controller.enroll(registrationToken: _deviceToken);
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      final failGate = Completer<void>();
      final successGate = Completer<void>();
      world.backend.deactivateSteps.add(
        FakeDeactivateStep(
          gate: failGate,
          error: const EnrollmentBackendException('conflict', statusCode: 409),
        ),
      );
      world.backend.deactivateSteps.add(FakeDeactivateStep(gate: successGate));
      world.backend.confirmationBindingGeneration = 2;
      await world.controller.enroll(registrationToken: _deviceToken);
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      successGate.complete();
      await pumpEventQueue();
      failGate.complete();
      await _until(() => world.backend.deactivateCalls == 2);
      await pumpEventQueue();
      expect(world.controller.state.cleanupUncertain, isTrue);
      expect(world.controller.state.registration, isNull);
      expect(
        world.controller.state.unresolvedOperations
            .map((operation) => operation.bindingGeneration)
            .toList(),
        <int?>[1],
      );
    },
  );

  test('regression: a new enrollment does not hide a failed cleanup', () async {
    final world = await _start();
    worlds.add(world);
    world.backend.confirmationBindingGeneration = 3;
    world.backend.deactivateError = const EnrollmentBackendException(
      'conflict',
      statusCode: 409,
    );
    await world.controller.enroll(registrationToken: _deviceToken);
    final gate = Completer<void>();
    world.backend.confirmGate = gate;
    world.controller.receiveChallenge(
      _challenge(
        requestId: world.controller.state.enrollmentRequestId!,
        fingerprint: world.controller.state.tokenFingerprint!,
      ),
    );
    await _until(
      () =>
          world.controller.state.phase ==
          ProofOfReceiptEnrollmentPhase.confirming,
    );
    world.credentials.currentUid = null;
    await world.auth.signOut();
    await _settle();
    gate.complete();
    await _until(() => world.controller.state.cleanupUncertain);
    world.backend.deactivateError = null;
    world.backend.confirmationBindingGeneration = 8;
    world.credentials.currentUid = 'care_1';
    world.auth.restoreIdentity(_id('care_1'));
    await _settle();
    await world.controller.enroll(registrationToken: _deviceToken);
    world.controller.receiveChallenge(
      _challenge(
        requestId: world.controller.state.enrollmentRequestId!,
        fingerprint: world.controller.state.tokenFingerprint!,
      ),
    );
    await _until(() => world.controller.state.isRegistered);
    expect(world.controller.state.cleanupUncertain, isTrue);
    expect(world.backend.beginCalls, 2);
  });

  test(
    'regression: mismatched confirmation does not deactivate another binding',
    () async {
      final world = await _start();
      worlds.add(world);
      await world.controller.enroll(registrationToken: _deviceToken);
      final gate = Completer<void>();
      world.backend.confirmGate = gate;
      world.backend.confirmOverride = const EnrollmentConfirmation(
        registrationDocId: 'reg_9',
        ownerUid: 'care_1',
        projectId: 'demo-efrps-accounts',
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: 'inst_other',
        bindingGeneration: 9,
        active: true,
        enrollmentRequestId: 'enroll_other_binding',
        duplicate: false,
      );
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(
        () =>
            world.controller.state.phase ==
            ProofOfReceiptEnrollmentPhase.confirming,
      );
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      gate.complete();
      await pumpEventQueue();
      await pumpEventQueue();
      expect(world.backend.deactivateCalls, 0);
      expect(world.backend.deactivateGenerations, isEmpty);
      expect(world.controller.state.isRegistered, isFalse);
    },
  );

  test(
    'regression: lost confirmation after a server mutation stays unresolved',
    () async {
      final world = await _start();
      worlds.add(world);
      await world.controller.enroll(registrationToken: _deviceToken);
      final requestId = world.controller.state.enrollmentRequestId!;
      final credential = world.credentials.issued['care_1']!;
      world.backend.beginStatus = kEnrollmentStatusConfirmed;
      world.backend.confirmTransportError = StateError('lost response');
      world.controller.receiveChallenge(
        _challenge(
          requestId: requestId,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await pumpEventQueue();
      await pumpEventQueue();
      expect(world.backend.confirmCommitted, isTrue);
      expect(world.backend.beginCalls, 1);
      expect(world.controller.state.enrollmentRequestId, requestId);
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.backend.deactivateCalls, 0);
      expect(world.backend.statusCalls, 1);
      expect(await credential.bearerToken(), isNotNull);
      expect(world.controller.state.cleanupUncertain, isTrue);
      expect(world.controller.state.unresolvedOperations, hasLength(1));
      expect(
        world.controller.state.unresolvedOperations.single.bindingGeneration,
        isNull,
      );
      expect(
        world.controller.state.unresolvedOperations.single.reason,
        'confirmation_unresolved',
      );
      expect(
        world.controller.state.unresolvedOperations.single.enrollmentRequestId,
        requestId,
      );
      _expectNoSecrets(world.controller.state);
      expect('${world.controller.state}', isNot(contains('rolled back')));
    },
  );

  test('regression: definite proof rejection is not an unresolved binding', () async {
    final world = await _start();
    worlds.add(world);
    await world.controller.enroll(registrationToken: _deviceToken);
    final credential = world.credentials.issued['care_1']!;
    world.backend.confirmError = const EnrollmentBackendException(
      'invalid_proof',
      statusCode: 403,
    );
    world.controller.receiveChallenge(
      _challenge(
        requestId: world.controller.state.enrollmentRequestId!,
        fingerprint: world.controller.state.tokenFingerprint!,
      ),
    );
    await pumpEventQueue();
    expect(
      world.controller.state.phase,
      ProofOfReceiptEnrollmentPhase.failed,
    );
    expect(world.controller.state.cleanupUncertain, isFalse);
    expect(world.backend.deactivateCalls, 0);
    expect(world.backend.beginCalls, 1);
    expect(await credential.bearerToken(), isNull);
  });

  test(
    'explicit same-proof retry recovers the original generation',
    () async {
      final world = await _start();
      worlds.add(world);
      final requestId = await _loseConfirmation(world, generation: 4);
      final credential = world.credentials.issued['care_1']!;
      _expectNoSecrets(world.controller.state);
      _expectNoSecrets(world.controller);
      expect(world.controller.debugRetainedRecoveryCount, 1);
      world.backend.confirmTransportError = null;
      await world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await pumpEventQueue();
      expect(world.backend.beginCalls, 1);
      expect(world.backend.confirmCalls, 2);
      expect(world.backend.confirmRequestIds, <String>[requestId, requestId]);
      expect(world.controller.state.isRegistered, isTrue);
      expect(world.controller.state.registration!.bindingGeneration, 4);
      expect(world.controller.state.registration!.duplicate, isTrue);
      expect(world.controller.state.enrollmentRequestId, requestId);
      expect(world.controller.debugRetainedRecoveryCount, 0);
      expect(world.controller.state.cleanupUncertain, isFalse);
      _expectNoSecrets(world.controller.state);
      expect(await credential.bearerToken(), isNotNull);
      await world.auth.signOut();
      await _settle();
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[4]);
      expect(world.credentials.requestedUids, <String>['care_1']);
      expect(await credential.bearerToken(), isNull);
    },
  );

  test('retry does nothing while the original confirmation is running', () async {
    final world = await _start();
    worlds.add(world);
    await world.controller.enroll(registrationToken: _deviceToken);
    final requestId = world.controller.state.enrollmentRequestId!;
    final gate = Completer<void>();
    world.backend.confirmGate = gate;
    world.controller.receiveChallenge(
      _challenge(
        requestId: requestId,
        fingerprint: world.controller.state.tokenFingerprint!,
      ),
    );
    await _until(
      () =>
          world.controller.state.phase ==
          ProofOfReceiptEnrollmentPhase.confirming,
    );
    await world.controller.retryUnresolvedConfirmation(
      enrollmentRequestId: requestId,
    );
    expect(world.backend.confirmCalls, 1);
    expect(world.backend.beginCalls, 1);
    world.backend.confirmTransportError = StateError('lost response');
    world.backend.beginStatus = kEnrollmentStatusConfirmed;
    gate.complete();
    await _until(() => world.controller.debugRetainedRecoveryCount == 1);
    expect(world.backend.confirmCalls, 1);
  });

  test('repeated retry clicks share one confirmation', () async {
    final world = await _start();
    worlds.add(world);
    final requestId = await _loseConfirmation(world, generation: 3);
    final gate = Completer<void>();
    world.backend.confirmGate = gate;
    world.backend.confirmTransportError = null;
    final first = world.controller.retryUnresolvedConfirmation(
      enrollmentRequestId: requestId,
    );
    final second = world.controller.retryUnresolvedConfirmation(
      enrollmentRequestId: requestId,
    );
    await pumpEventQueue();
    expect(world.backend.confirmCalls, 2);
    expect(world.backend.beginCalls, 1);
    gate.complete();
    await first;
    await second;
    await pumpEventQueue();
    expect(world.backend.confirmCalls, 2);
    expect(world.controller.state.registration!.bindingGeneration, 3);
    expect(world.controller.state.registration!.duplicate, isTrue);
  });

  test('retry timeout keeps the unresolved confirmation', () async {
    final world = await _start(
      operationTimeout: const Duration(milliseconds: 200),
    );
    worlds.add(world);
    final requestId = await _loseConfirmation(world, generation: 5);
    final gate = Completer<void>();
    world.backend.confirmGate = gate;
    world.backend.confirmTransportError = null;
    final retry = world.controller.retryUnresolvedConfirmation(
      enrollmentRequestId: requestId,
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await retry;
    expect(world.controller.state.isRegistered, isFalse);
    expect(world.controller.state.cleanupUncertain, isTrue);
    expect(world.controller.debugRetainedRecoveryCount, 1);
    expect(world.backend.beginCalls, 1);
    expect(world.backend.deactivateCalls, 0);
    expect(
      world.controller.state.unresolvedOperations.single.bindingGeneration,
      isNull,
    );
    _expectNoSecrets(world.controller.state);
  });

  test('retry transport failure keeps the unresolved confirmation', () async {
    final world = await _start();
    worlds.add(world);
    final requestId = await _loseConfirmation(world, generation: 5);
    await world.controller.retryUnresolvedConfirmation(
      enrollmentRequestId: requestId,
    );
    await pumpEventQueue();
    expect(world.backend.confirmCalls, 2);
    expect(world.backend.beginCalls, 1);
    expect(world.controller.state.isRegistered, isFalse);
    expect(world.controller.state.cleanupUncertain, isTrue);
    expect(world.controller.debugRetainedRecoveryCount, 1);
    expect(world.backend.deactivateCalls, 0);
    expect(world.controller.state.enrollmentRequestId, requestId);
  });

  test(
    'same-UID re-login before recovery cleans up with the initiating credential',
    () async {
      final world = await _start();
      worlds.add(world);
      final requestId = await _loseConfirmation(world, generation: 6);
      final credential = world.credentials.issued['care_1']!;
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      world.credentials.currentUid = 'care_1';
      world.auth.restoreIdentity(_id('care_1'));
      await _settle();
      world.backend.confirmTransportError = null;
      await world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.backend.beginCalls, 1);
      expect(world.backend.confirmCredentialUids, <String>['care_1', 'care_1']);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[6]);
      expect(world.credentials.requestedUids, <String>['care_1']);
      expect(world.controller.debugRetainedRecoveryCount, 0);
      expect(await credential.bearerToken(), isNull);
      _expectNoSecrets(world.controller.state);
    },
  );

  test(
    'account switch during recovery does not attach the registration',
    () async {
      final world = await _start();
      worlds.add(world);
      final requestId = await _loseConfirmation(world, generation: 8);
      final gate = Completer<void>();
      world.backend.confirmGate = gate;
      world.backend.confirmTransportError = null;
      final retry = world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await _until(() => world.backend.confirmCalls == 2);
      world.credentials.currentUid = 'care_b';
      world.profiles.profiles['care_b'] = _profile('care_b');
      world.auth.restoreIdentity(_id('care_b'));
      await _settle();
      gate.complete();
      await retry;
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.backend.confirmCredentialUids, <String>['care_1', 'care_1']);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[8]);
      expect(world.credentials.requestedUids, <String>['care_1']);
    },
  );

  test(
    'same-UID re-login during recovery does not restore registration',
    () async {
      final world = await _start();
      worlds.add(world);
      final requestId = await _loseConfirmation(world, generation: 8);
      final gate = Completer<void>();
      world.backend.confirmGate = gate;
      world.backend.confirmTransportError = null;
      final retry = world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await _until(() => world.backend.confirmCalls == 2);
      world.credentials.currentUid = null;
      await world.auth.signOut();
      await _settle();
      world.credentials.currentUid = 'care_1';
      world.auth.restoreIdentity(_id('care_1'));
      await _settle();
      gate.complete();
      await retry;
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[8]);
      expect(world.backend.beginCalls, 1);
    },
  );

  test(
    'confirmed replay still works after challenge expiry',
    () async {
      var now = DateTime.utc(2026, 10, 18, 12);
      final world = await _start(
        clock: () => now,
        pendingLifetime: const Duration(hours: 1),
      );
      worlds.add(world);
      world.backend.beginLifetime = const Duration(seconds: 30);
      world.backend.enforceConfirmExpiry = true;
      final requestId = await _loseConfirmation(world, generation: 2);
      now = now.add(const Duration(seconds: 31));
      world.backend.confirmTransportError = null;
      await world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await pumpEventQueue();
      expect(world.controller.state.isRegistered, isTrue);
      expect(world.controller.state.registration!.bindingGeneration, 2);
      expect(world.controller.state.registration!.duplicate, isTrue);
      expect(world.backend.beginCalls, 1);
    },
  );

  test(
    'expired retry without a generation stays unresolved',
    () async {
      var now = DateTime.utc(2026, 10, 18, 12);
      final world = await _start(
        clock: () => now,
        pendingLifetime: const Duration(hours: 1),
      );
      worlds.add(world);
      world.backend.beginLifetime = const Duration(seconds: 30);
      world.backend.enforceConfirmExpiry = true;
      world.backend.commitLostConfirmation = false;
      final requestId = await _loseConfirmation(world, generation: 2);
      now = now.add(const Duration(seconds: 31));
      world.backend.confirmTransportError = null;
      await world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await pumpEventQueue();
      expect(world.backend.beginCalls, 1);
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.controller.state.cleanupUncertain, isTrue);
      expect(world.controller.debugRetainedRecoveryCount, 1);
      expect(world.backend.deactivateCalls, 0);
      expect(
        world.controller.state.unresolvedOperations.single.bindingGeneration,
        isNull,
      );
      expect(world.backend.confirmCommitted, isFalse);
    },
  );

  test('deactivated replay does not clear the unresolved confirmation', () async {
    final world = await _start();
    worlds.add(world);
    final requestId = await _loseConfirmation(world, generation: 4);
    world.backend.bindingReplaced = true;
    world.backend.confirmTransportError = null;
    await world.controller.retryUnresolvedConfirmation(
      enrollmentRequestId: requestId,
    );
    await pumpEventQueue();
    expect(world.controller.state.isRegistered, isFalse);
    expect(world.controller.state.cleanupUncertain, isTrue);
    expect(world.controller.debugRetainedRecoveryCount, 1);
    expect(world.backend.deactivateCalls, 0);
    expect(world.backend.beginCalls, 1);
  });

  test('mismatched retry does not deactivate another binding', () async {
    final world = await _start();
    worlds.add(world);
    final requestId = await _loseConfirmation(world, generation: 4);
    world.backend.confirmTransportError = null;
    world.backend.confirmOverride = const EnrollmentConfirmation(
      registrationDocId: 'reg_9',
      ownerUid: 'care_1',
      projectId: 'demo-efrps-accounts',
      androidAppId: kEmergencyAlertPushAndroidAppId,
      installationId: 'inst_other',
      bindingGeneration: 9,
      active: true,
      enrollmentRequestId: 'enroll_other_binding',
      duplicate: true,
    );
    await world.controller.retryUnresolvedConfirmation(
      enrollmentRequestId: requestId,
    );
    await pumpEventQueue();
    expect(world.backend.deactivateCalls, 0);
    expect(world.backend.deactivateGenerations, isEmpty);
    expect(world.controller.state.isRegistered, isFalse);
    expect(world.controller.debugRetainedRecoveryCount, 1);
    expect(world.controller.state.cleanupUncertain, isTrue);
  });

  test(
    'recovering one confirmation does not clear another obligation',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 1;
      await world.controller.enroll(registrationToken: _deviceToken);
      world.controller.receiveChallenge(
        _challenge(
          requestId: world.controller.state.enrollmentRequestId!,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.state.isRegistered);
      world.backend.deactivateError = const EnrollmentBackendException(
        'conflict',
        statusCode: 409,
      );
      world.backend.confirmationBindingGeneration = 2;
      await world.controller.enroll(registrationToken: _deviceToken);
      final requestId = world.controller.state.enrollmentRequestId!;
      world.backend.beginStatus = kEnrollmentStatusConfirmed;
      world.backend.confirmTransportError = StateError('lost response');
      world.controller.receiveChallenge(
        _challenge(
          requestId: requestId,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.debugRetainedRecoveryCount == 1);
      expect(world.controller.state.cleanupUncertain, isTrue);
      world.backend.confirmTransportError = null;
      world.backend.deactivateError = null;
      await world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await pumpEventQueue();
      expect(world.controller.state.isRegistered, isTrue);
      expect(world.controller.state.registration!.bindingGeneration, 2);
      expect(world.backend.beginCalls, 2);
      expect(
        world.controller.state.unresolvedOperations
            .map((operation) => operation.bindingGeneration)
            .toList(),
        <int?>[1],
      );
    },
  );

  test('dispose releases a retained recovery credential', () async {
    final world = await _start();
    worlds.add(world);
    await _loseConfirmation(world, generation: 4);
    final credential = world.credentials.issued['care_1']!;
    _expectNoSecrets(world.controller.state);
    _expectNoSecrets(world.controller);
    expect(await credential.bearerToken(), isNotNull);
    world.controller.dispose();
    expect(world.controller.debugRetainedRecoveryCount, 0);
    expect(await credential.bearerToken(), isNull);
  });

  test(
    'pending status after transport loss does not prove non-activation',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 4;
      world.backend.commitLostConfirmation = false;
      world.backend.deferLostConfirmation = true;
      world.backend.beginStatus = kEnrollmentStatusPending;
      await world.controller.enroll(registrationToken: _deviceToken);
      final requestId = world.controller.state.enrollmentRequestId!;
      final credential = world.credentials.issued['care_1']!;
      world.backend.confirmTransportError = StateError('lost response');
      world.controller.receiveChallenge(
        _challenge(
          requestId: requestId,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await pumpEventQueue();
      await pumpEventQueue();
      expect(world.backend.serverConfirmEntered, isTrue);
      expect(world.backend.confirmCommitted, isFalse);
      expect(world.backend.statusCalls, 1);
      expect(world.backend.beginStatus, kEnrollmentStatusPending);
      expect(world.controller.state.lastError, isNot('confirmation_not_activated'));
      expect(world.controller.state.phase, isNot(ProofOfReceiptEnrollmentPhase.failed));
      expect(world.controller.debugRetainedRecoveryCount, 1);
      expect(world.controller.state.cleanupUncertain, isTrue);
      expect(await credential.bearerToken(), isNotNull);
      _expectNoSecrets(world.controller.state);
      world.backend.completeDeferredConfirmation();
      world.backend.confirmTransportError = null;
      await world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await pumpEventQueue();
      expect(world.backend.beginCalls, 1);
      expect(world.backend.confirmCalls, 2);
      expect(world.controller.state.isRegistered, isTrue);
      expect(world.controller.state.registration!.bindingGeneration, 4);
      expect(world.controller.state.registration!.duplicate, isTrue);
      expect(world.controller.state.enrollmentRequestId, requestId);
      expect(world.controller.debugRetainedRecoveryCount, 0);
      await world.auth.signOut();
      await _settle();
      await _until(() => world.backend.deactivateCalls == 1);
      expect(world.backend.deactivateCredentialUids, <String>['care_1']);
      expect(world.backend.deactivateGenerations, <int>[4]);
      expect(world.credentials.requestedUids, <String>['care_1']);
      expect(await credential.bearerToken(), isNull);
    },
  );

  test(
    'pending status followed by an ambiguous retry stays unresolved',
    () async {
      final world = await _start();
      worlds.add(world);
      world.backend.confirmationBindingGeneration = 5;
      world.backend.commitLostConfirmation = false;
      world.backend.deferLostConfirmation = true;
      world.backend.beginStatus = kEnrollmentStatusPending;
      await world.controller.enroll(registrationToken: _deviceToken);
      final requestId = world.controller.state.enrollmentRequestId!;
      final credential = world.credentials.issued['care_1']!;
      world.backend.confirmTransportError = StateError('lost response');
      world.controller.receiveChallenge(
        _challenge(
          requestId: requestId,
          fingerprint: world.controller.state.tokenFingerprint!,
        ),
      );
      await _until(() => world.controller.debugRetainedRecoveryCount == 1);
      await world.controller.retryUnresolvedConfirmation(
        enrollmentRequestId: requestId,
      );
      await pumpEventQueue();
      expect(world.backend.beginCalls, 1);
      expect(world.backend.confirmCalls, 2);
      expect(world.backend.confirmCommitted, isFalse);
      expect(world.backend.beginStatus, kEnrollmentStatusPending);
      expect(world.controller.state.isRegistered, isFalse);
      expect(world.controller.state.cleanupUncertain, isTrue);
      expect(world.controller.debugRetainedRecoveryCount, 1);
      expect(world.controller.state.lastError, isNot('confirmation_not_activated'));
      expect(world.controller.state.phase, isNot(ProofOfReceiptEnrollmentPhase.failed));
      expect(world.backend.deactivateCalls, 0);
      expect(await credential.bearerToken(), isNotNull);
      _expectNoSecrets(world.controller.state);
    },
  );
}

Future<String> _loseConfirmation(
  _World world, {
  required int generation,
}) async {
  world.backend.confirmationBindingGeneration = generation;
  await world.controller.enroll(registrationToken: _deviceToken);
  final requestId = world.controller.state.enrollmentRequestId!;
  final fingerprint = world.controller.state.tokenFingerprint!;
  world.backend.beginStatus = kEnrollmentStatusConfirmed;
  world.backend.confirmTransportError = StateError('lost response');
  world.controller.receiveChallenge(
    _challenge(requestId: requestId, fingerprint: fingerprint),
  );
  await _until(() => world.controller.debugRetainedRecoveryCount == 1);
  return requestId;
}

Future<
  ({AuthSessionController authSession, AccountSessionController accountSession})
>
_readyCaretakerSession() async {
  final auth = FakeAuthService(deferInitialEvent: true);
  final profiles = FakeAccountProfileService();
  profiles.profiles['care_1'] = _profile('care_1');
  final authSession = AuthSessionController(authService: auth);
  final accountSession = AccountSessionController(
    authSession: authSession,
    profileService: profiles,
  );
  auth.emitInitial(_id('care_1'));
  await _settle();
  return (authSession: authSession, accountSession: accountSession);
}
