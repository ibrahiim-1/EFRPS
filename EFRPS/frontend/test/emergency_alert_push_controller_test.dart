import 'dart:async';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_state.dart';
import 'package:efrps_mobile/core/push/push_installation_store.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_notification_payload.dart';
import 'package:efrps_mobile/core/push/push_registration_backend.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';

AuthenticatedIdentity _id(String uid) =>
    AuthenticatedIdentity(uid: uid, email: '$uid@example.com');

AccountProfile _caretakerProfile(String uid) => AccountProfile(
  uid: uid,
  email: '$uid@example.com',
  displayName: 'Care $uid',
  role: AccountRole.caretaker,
  status: AccountStatus.active,
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

void _enablePushTestEnv({String env = 'demo-efrps-accounts'}) {
  debugEmergencyAlertPushEnabledOverride = true;
  debugEmergencyAlertPushEnvironmentOverride = env;
  debugEmergencyAlertPushForceAndroidOverride = true;
}

void _clearPushTestEnv() {
  debugEmergencyAlertPushEnabledOverride = null;
  debugEmergencyAlertPushEnvironmentOverride = null;
  debugEmergencyAlertPushForceAndroidOverride = null;
}

Future<
  ({
    AuthSessionController authSession,
    AccountSessionController accountSession,
    FakeAuthService auth,
    FakeAccountProfileService profiles,
  })
>
_readyCaretakerSession(String uid) async {
  final auth = FakeAuthService(deferInitialEvent: true);
  final profiles = FakeAccountProfileService();
  profiles.profiles[uid] = _caretakerProfile(uid);
  final authSession = AuthSessionController(authService: auth);
  final accountSession = AccountSessionController(
    authSession: authSession,
    profileService: profiles,
  );
  auth.emitInitial(_id(uid));
  // Allow auth + profile observation microtasks to settle to Ready.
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

void main() {
  tearDown(_clearPushTestEnv);

  test('flag-off leaves inactive with zero messaging side effects', () async {
    debugEmergencyAlertPushEnabledOverride = false;
    debugEmergencyAlertPushForceAndroidOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'demo-efrps-accounts';
    final session = await _readyCaretakerSession('care_1');
    final messaging = FakePushMessagingAdapter();
    final backend = FakePushRegistrationBackend();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    await controller.enableNotifications();
    await pumpEventQueue();
    expect(controller.state.phase, EmergencyAlertPushPhase.inactive);
    expect(messaging.setAutoInitCalls, 0);
    expect(messaging.requestPermissionCalls, 0);
    expect(messaging.getTokenCalls, 0);
    expect(backend.upsertCalls, 0);
    controller.dispose();
    await pumpEventQueue();
    expect(messaging.setAutoInitCalls, 0);
    await messaging.dispose();
    session.accountSession.dispose();
    session.authSession.dispose();
  });

  test('non-android platform stays inactive even when flag-on', () async {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'demo-efrps-accounts';
    debugEmergencyAlertPushForceAndroidOverride = false;
    final session = await _readyCaretakerSession('care_1');
    final messaging = FakePushMessagingAdapter();
    final backend = FakePushRegistrationBackend();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
    );
    await controller.enableNotifications();
    await pumpEventQueue();
    expect(controller.state.phase, EmergencyAlertPushPhase.inactive);
    expect(messaging.setAutoInitCalls, 0);
    expect(messaging.requestPermissionCalls, 0);
    expect(messaging.getTokenCalls, 0);
    expect(backend.upsertCalls, 0);
    controller.dispose();
    await pumpEventQueue();
    expect(messaging.setAutoInitCalls, 0);
    await messaging.dispose();
  });

  test('unsupported environment stays inactive with zero messaging', () async {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushForceAndroidOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'some-other-project';
    final session = await _readyCaretakerSession('care_1');
    final messaging = FakePushMessagingAdapter()..token = 'tok';
    final backend = FakePushRegistrationBackend();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    await controller.enableNotifications();
    await pumpEventQueue();
    expect(controller.state.phase, EmergencyAlertPushPhase.inactive);
    expect(messaging.setAutoInitCalls, 0);
    expect(messaging.requestPermissionCalls, 0);
    expect(messaging.getTokenCalls, 0);
    expect(backend.upsertCalls, 0);
    controller.dispose();
    await pumpEventQueue();
    expect(messaging.setAutoInitCalls, 0);
    await messaging.dispose();
  });

  test('missing backend fails closed before auto-init or token', () async {
    _enablePushTestEnv();
    final session = await _readyCaretakerSession('care_1');
    final messaging = FakePushMessagingAdapter()..token = 'tok';
    final backend = const UnavailablePushRegistrationBackend();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    await controller.enableNotifications();
    expect(controller.state.phase, EmergencyAlertPushPhase.backendUnavailable);
    expect(messaging.setAutoInitCalls, 0);
    expect(messaging.requestPermissionCalls, 0);
    expect(messaging.getTokenCalls, 0);
    controller.dispose();
    await messaging.dispose();
  });

  test('permission denial does not register', () async {
    _enablePushTestEnv();
    final session = await _readyCaretakerSession('care_1');
    final messaging = FakePushMessagingAdapter()
      ..requestResult = PushPermissionStatus.denied
      ..token = 'tok';
    final backend = FakePushRegistrationBackend();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    await controller.enableNotifications();
    expect(controller.state.phase, EmergencyAlertPushPhase.permissionDenied);
    expect(messaging.autoInitEnabled, isFalse);
    expect(messaging.getTokenCalls, 0);
    expect(backend.upsertCalls, 0);
    controller.dispose();
    await messaging.dispose();
  });

  test('registration lifecycle upserts and listens', () async {
    _enablePushTestEnv();
    final session = await _readyCaretakerSession('care_1');
    final messaging = FakePushMessagingAdapter()..token = 'tok-1';
    final backend = FakePushRegistrationBackend();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    await controller.enableNotifications();
    expect(controller.state.phase, EmergencyAlertPushPhase.registered);
    expect(controller.state.registration?.bindingGeneration, 1);
    expect(messaging.autoInitEnabled, isTrue);
    expect(backend.upsertCalls, 1);

    messaging.tokenRefreshController.add('tok-2');
    await Future<void>.delayed(Duration.zero);
    expect(backend.upsertCalls, 2);
    expect(controller.state.registration?.bindingGeneration, 2);

    controller.dispose();
    await messaging.dispose();
  });

  test('sign-out clears local state and best-effort deactivates', () async {
    _enablePushTestEnv();
    final session = await _readyCaretakerSession('care_1');
    final messaging = FakePushMessagingAdapter()..token = 'tok-1';
    final backend = FakePushRegistrationBackend();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    await controller.enableNotifications();
    expect(controller.state.isRegistered, isTrue);

    await session.auth.signOut();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.phase, EmergencyAlertPushPhase.idle);
    expect(controller.state.registration, isNull);
    expect(controller.state.pendingNavigation, isNull);
    expect(messaging.autoInitEnabled, isFalse);
    expect(backend.deactivateCalls, 1);
    expect(backend.deactivateLog.single['bindingGeneration'], 1);
    controller.dispose();
    await messaging.dispose();
  });

  test('stale token refresh after switch does not register for new account', () async {
    _enablePushTestEnv();
    final session = await _readyCaretakerSession('care_a');
    final messaging = FakePushMessagingAdapter()..token = 'tok-a';
    final backend = FakePushRegistrationBackend();
    final store = MemoryPushInstallationStore(seedId: 'phone_1');
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: store,
    );
    await controller.enableNotifications();
    final genAtRegister = controller.generation;

    session.profiles.profiles['care_b'] = _caretakerProfile('care_b');
    session.auth.restoreIdentity(_id('care_b'));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(controller.generation, greaterThan(genAtRegister));
    expect(controller.state.registration, isNull);

    final upsertsBefore = backend.upsertCalls;
    messaging.tokenRefreshController.add('tok-stale');
    await Future<void>.delayed(Duration.zero);
    // No new upsert for care_a after switch.
    expect(
      backend.upsertLog.where((e) => e['ownerUid'] == 'care_a').length,
      1,
    );
    expect(backend.upsertCalls, upsertsBefore);
    controller.dispose();
    await messaging.dispose();
  });

  test('in-flight registration after account switch is rolled back', () async {
    _enablePushTestEnv();
    final session = await _readyCaretakerSession('care_a');
    final messaging = FakePushMessagingAdapter()..token = 'tok-a';
    final backend = FakePushRegistrationBackend();
    final gate = Completer<void>();
    backend.upsertGate = gate.future;
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    final enabling = controller.enableNotifications();
    await pumpEventQueue();
    expect(backend.upsertCalls, 1);
    expect(controller.state.registration, isNull);

    session.profiles.profiles['care_b'] = _caretakerProfile('care_b');
    session.auth.restoreIdentity(_id('care_b'));
    await pumpEventQueue();
    expect(controller.generation, greaterThan(0));
    expect(controller.state.registration, isNull);

    backend.upsertGate = null;
    gate.complete();
    await enabling;
    await pumpEventQueue();

    expect(controller.state.phase, EmergencyAlertPushPhase.idle);
    expect(controller.state.registration, isNull);
    expect(backend.upsertLog.where((entry) => entry['ownerUid'] == 'care_b'), isEmpty);
    expect(backend.byInstallKey['care_a|inst_1']?.record.active, isFalse);
    expect(messaging.autoInitEnabled, isFalse);
    expect(
      backend.deactivateLog.where(
        (entry) =>
            entry['ownerUid'] == 'care_a' && entry['bindingGeneration'] == 1,
      ),
      isNotEmpty,
    );
    controller.dispose();
    await messaging.dispose();
  });

  test('foreground banner and open dedupe', () async {
    _enablePushTestEnv();
    final session = await _readyCaretakerSession('care_1');
    final messaging = FakePushMessagingAdapter()..token = 'tok';
    final backend = FakePushRegistrationBackend();
    final controller = EmergencyAlertPushController(
      accountSession: session.accountSession,
      messaging: messaging,
      registrationBackend: backend,
      installationStore: MemoryPushInstallationStore(seedId: 'inst_1'),
    );
    await controller.enableNotifications();

    final payload = {
      'pushDispatchId': 'a' * 64,
      'linkId': 'rel_1',
      'fallDocumentId': 'fall_1',
    };
    messaging.foregroundController.add(
      PushRemoteMessage(messageId: 'm1', data: payload),
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.foregroundBanner?.linkId, 'rel_1');

    messaging.openedController.add(
      PushRemoteMessage(messageId: 'm1', data: payload),
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.pendingNavigation?.fallDocumentId, 'fall_1');

    messaging.openedController.add(
      PushRemoteMessage(messageId: 'm1', data: payload),
    );
    await Future<void>.delayed(Duration.zero);
    controller.markNavigationHandled(controller.state.pendingNavigation!);
    messaging.openedController.add(
      PushRemoteMessage(messageId: 'm1', data: payload),
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.state.pendingNavigation, isNull);

    controller.dispose();
    await messaging.dispose();
  });

  test('malformed payloads are rejected', () {
    expect(
      parseEmergencyAlertPushPayload({
        'pushDispatchId': 'bad/id',
        'linkId': 'rel_1',
        'fallDocumentId': 'fall_1',
      }),
      isNull,
    );
    expect(
      parseEmergencyAlertPushPayload({
        'pushDispatchId': 'a' * 64,
        'linkId': 'rel_1',
        'fallDocumentId': 'fall_1',
        'url': 'https://evil.example',
      }),
      isNull,
    );
    expect(
      parseEmergencyAlertPushPayload({
        'pushDispatchId': 'a' * 64,
        'linkId': 'rel_1',
        'fallDocumentId': 'fall_1',
      }),
      isNotNull,
    );
  });
}
