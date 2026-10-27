import 'dart:async';
import 'dart:io';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/push/authenticated_enrollment_controller.dart';
import 'package:efrps_mobile/core/push/emergency_alert_push_feature.dart';
import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_backend.dart';
import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_controller.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/core/push/token_fingerprint.dart';
import 'package:efrps_mobile/core/session/app_session_scope.dart';
import 'package:efrps_mobile/features/caretaker/presentation/authenticated_enrollment_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/test_efrps_app.dart';

const _uid = 'caretaker-alpha';
const _otherUid = 'caretaker-beta';
const _token = 'synthetic-device-token-SECRET';
const _idToken = 'synthetic-account-id-token-SECRET';
const _proof = 'synthetic-proof-value-SECRET';

AccountProfile _profile(
  String uid, {
  AccountRole role = AccountRole.caretaker,
}) => AccountProfile(
  uid: uid,
  email: '$uid@example.com',
  displayName: 'Test caretaker',
  role: role,
  status: AccountStatus.active,
);

class _PushUser implements PushAuthUser {
  _PushUser(this.uid);
  @override
  final String uid;
  String? token = _idToken;
  @override
  Future<String?> idToken() async => token;
}

class _PushSession implements PushAuthSession {
  @override
  _PushUser? currentUser = _PushUser(_uid);
}

class _Tokens implements FcmTokenSource {
  final events = <String>[];
  String? blockedStep;
  String? failedStep;
  Completer<void>? gate;
  String? token = _token;
  PushPermissionStatus permission = PushPermissionStatus.granted;

  Future<void> _step(String name) async {
    events.add(name);
    if (failedStep == name) throw StateError('$_token $_idToken $_proof');
    if (blockedStep == name) await gate!.future;
  }

  @override
  Future<void> setAutoInitEnabled(bool enabled) async {
    expect(enabled, isFalse);
    await _step('auto-init');
  }

  @override
  Future<PushPermissionStatus> requestPermission() async {
    await _step('permission');
    return permission;
  }

  @override
  Future<String?> getToken() async {
    await _step('token');
    return token;
  }

  @override
  Future<PushPermissionStatus> currentPermission() async => permission;
  @override
  bool? readPersistedAutoInit() => false;
  @override
  Stream<FcmObservedMessage> get onForegroundMessage => const Stream.empty();
  @override
  Stream<FcmObservedMessage> get onMessageOpenedApp => const Stream.empty();
  @override
  Future<FcmObservedMessage?> getInitialMessage() async => null;
}

class _Backend implements ProofOfReceiptEnrollmentBackend {
  final beginUids = <String>[];
  final bearerTokens = <String?>[];
  final deactivations = <(String, int, String?)>[];
  String? requestId;
  String? installationId;
  String? fingerprint;
  int confirms = 0;
  final receivedProofs = <String>[];
  Completer<EnrollmentConfirmation>? confirmGate;
  bool failCleanup = false;

  EnrollmentChallengeView _view(String uid) => EnrollmentChallengeView(
    enrollmentRequestId: requestId!,
    status: kEnrollmentStatusPending,
    projectId: 'efrps-development-35b58',
    androidAppId: kEmergencyAlertPushAndroidAppId,
    ownerUid: uid,
    installationId: installationId!,
    tokenFingerprint: fingerprint!,
    challengeDigest: 'ab' * 32,
    expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 5)),
    attemptCount: 1,
    deliveryAccepted: true,
    policyName: 'proposed_default',
  );

  @override
  Future<EnrollmentChallengeView> begin({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
  }) async {
    beginUids.add(credential.uid);
    bearerTokens.add(await credential.bearerToken());
    requestId = enrollmentRequestId;
    this.installationId = installationId;
    fingerprint = tokenFingerprint(registrationToken);
    return _view(credential.uid);
  }

  @override
  Future<EnrollmentChallengeView> status({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String enrollmentRequestId,
  }) async => _view(credential.uid);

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
    confirms++;
    receivedProofs.add(proof);
    if (confirmGate != null) return confirmGate!.future;
    return EnrollmentConfirmation(
      registrationDocId: 'reg-authenticated',
      ownerUid: credential.uid,
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      bindingGeneration: 7,
      active: true,
      enrollmentRequestId: enrollmentRequestId,
      duplicate: false,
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
    deactivations.add((
      credential.uid,
      bindingGeneration,
      await credential.bearerToken(),
    ));
    if (failCleanup) throw StateError('$_token $_proof');
    return EnrollmentDeactivateResult(
      deactivated: true,
      outcome: 'deactivated',
      bindingGeneration: bindingGeneration,
    );
  }

  Map<String, String> challenge({String uid = _uid, String? request}) => {
    'type': kEnrollmentChallengeMessageType,
    'projectId': 'efrps-development-35b58',
    'androidAppId': kEmergencyAlertPushAndroidAppId,
    'ownerUid': uid,
    'installationId': installationId ?? 'inst-unsolicited',
    'enrollmentRequestId': request ?? requestId ?? 'enroll-unsolicited',
    'tokenFingerprint': fingerprint ?? 'ab' * 32,
    'proof': _proof,
  };
}

class _Harness {
  _Harness({bool signedIn = true, AccountRole role = AccountRole.caretaker}) {
    app = TestEfrpsHarness(
      enableDevelopmentPreviews: false,
      auth: FakeAuthService(
        initialIdentity: signedIn
            ? const AuthenticatedIdentity(uid: _uid, email: 'care@example.com')
            : null,
      ),
      profiles: FakeAccountProfileService()
        ..profiles[_uid] = _profile(_uid, role: role),
    );
    if (!signedIn) pushSession.currentUser = null;
    controller = AuthenticatedEnrollmentController(
      accountSession: app.accountSession,
      backend: backend,
      credentials: SessionPushCredentialProvider(pushSession),
      tokens: tokens,
      messages: messages.stream,
      pendingLifetime: kProposedEnrollmentPendingLifetime,
      operationTimeout: const Duration(seconds: 2),
      tokenStepTimeout: const Duration(seconds: 1),
    );
  }
  late final TestEfrpsHarness app;
  late final AuthenticatedEnrollmentController controller;
  final tokens = _Tokens();
  final backend = _Backend();
  final pushSession = _PushSession();
  final messages = StreamController<Map<String, String>>.broadcast();
  bool controllerDisposed = false;

  void disposeController() {
    if (!controllerDisposed) {
      controllerDisposed = true;
      controller.dispose();
    }
  }

  EfrpsApp widget({
    AuthenticatedEnrollmentController? injected,
    bool inject = true,
  }) => EfrpsApp(
    authSession: app.authSession,
    accountSession: app.accountSession,
    profileService: app.profiles,
    emergencyContactService: app.contacts,
    caretakerDirectoryService: app.directory,
    caretakerLinkService: app.links,
    patientRecordService: app.records,
    caretakerEnrollmentController: inject ? (injected ?? controller) : null,
  );

  Future<void> switchTo(String uid) async {
    app.profiles.profiles[uid] = _profile(uid);
    pushSession.currentUser = _PushUser(uid);
    app.auth.restoreIdentity(
      AuthenticatedIdentity(uid: uid, email: '$uid@example.com'),
    );
  }

  Future<void> signOut() async {
    pushSession.currentUser = null;
    await app.auth.signOut();
  }

  Future<void> dispose() async {
    disposeController();
    await messages.close();
    await app.dispose();
  }
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  setUp(() {
    debugEmergencyAlertPushEnabledOverride = true;
    debugEmergencyAlertPushEnvironmentOverride = 'efrps-development-35b58';
    debugEmergencyAlertPushForceAndroidOverride = true;
  });
  tearDown(() {
    debugEmergencyAlertPushEnabledOverride = null;
    debugEmergencyAlertPushEnvironmentOverride = null;
    debugEmergencyAlertPushForceAndroidOverride = null;
  });

  testWidgets('construction and unsolicited messages do not start enrollment', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    h.messages.add(h.backend.challenge());
    await _pump(tester);
    expect(h.controller.canStart, isTrue);
    expect(h.tokens.events, isEmpty);
    expect(h.backend.beginUids, isEmpty);
    expect(h.backend.confirms, 0);
  });

  for (final guard in [
    'flag-off',
    'emulator-project',
    'non-android',
    'signed-out',
    'patient',
    'missing-profile',
    'cache-profile',
    'wrong-credential',
  ]) {
    testWidgets('$guard never prompts or reads a device token', (tester) async {
      final h = _Harness(
        signedIn: guard != 'signed-out',
        role: guard == 'patient' ? AccountRole.patient : AccountRole.caretaker,
      );
      addTearDown(h.dispose);
      await _pump(tester);
      if (guard == 'flag-off') debugEmergencyAlertPushEnabledOverride = false;
      if (guard == 'emulator-project') {
        debugEmergencyAlertPushEnvironmentOverride = 'demo-efrps-accounts';
      }
      if (guard == 'non-android') {
        debugEmergencyAlertPushForceAndroidOverride = false;
      }
      if (guard == 'wrong-credential') {
        h.pushSession.currentUser = _PushUser(_otherUid);
      }
      if (guard == 'missing-profile') {
        h.app.profiles.emitObservation(
          _uid,
          const AccountProfileObservation.missing(
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );
      }
      if (guard == 'cache-profile') {
        h.app.profiles.emitObservation(
          _uid,
          AccountProfileObservation.present(
            profile: _profile(_uid),
            isFromCache: true,
            hasPendingWrites: false,
          ),
        );
      }
      await _pump(tester);
      await h.controller.startEnrollment();
      expect(h.controller.canStart, isFalse);
      expect(h.tokens.events, isEmpty);
      expect(h.backend.beginUids, isEmpty);
    });
  }

  testWidgets(
    'current caretaker credential confirms only its matching challenge',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      await h.controller.startEnrollment();
      expect(h.tokens.events, ['auto-init', 'permission', 'token']);
      expect(h.backend.beginUids, [_uid]);
      expect(h.backend.bearerTokens, [_idToken]);
      expect(h.controller.isRegistered, isFalse);
      h.messages.add(h.backend.challenge(uid: _otherUid));
      h.messages.add(h.backend.challenge(request: 'wrong-request'));
      await _pump(tester);
      expect(h.backend.confirms, 0);
      h.messages.add(h.backend.challenge());
      h.messages.add(h.backend.challenge());
      await _pump(tester);
      expect(h.backend.confirms, 1);
      expect(h.backend.receivedProofs, [_proof]);
      expect(
        h.controller.isRegistered,
        isTrue,
        reason: h.controller.state.toString(),
      );
      expect(h.controller.canStart, isFalse);
      expect(h.controller.state.registration?.ownerUid, _uid);
      for (final secret in [_token, _idToken, _proof]) {
        expect(h.controller.state.toString(), isNot(contains(secret)));
      }
      await h.signOut();
      await _pump(tester);
      expect(h.backend.deactivations, [(_uid, 7, _idToken)]);
      expect(h.controller.isRegistered, isFalse);
    },
  );

  for (final step in ['auto-init', 'permission', 'token']) {
    testWidgets('account switch during $step cannot enroll the new account', (
      tester,
    ) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      h.tokens.blockedStep = step;
      h.tokens.gate = Completer<void>();
      final oldStart = h.controller.startEnrollment();
      await _pump(tester);
      expect(h.tokens.events.last, step);
      await h.switchTo(_otherUid);
      await _pump(tester);
      h.tokens.gate!.complete();
      await oldStart;
      expect(h.backend.beginUids, isEmpty);
      expect(h.controller.busy, isFalse);
      expect(h.controller.canStart, isTrue);
      h.tokens.blockedStep = null;
      await h.controller.startEnrollment();
      expect(h.backend.beginUids, [_otherUid]);
    });

    testWidgets('$step failure stays sanitized and permits an explicit retry', (
      tester,
    ) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      h.tokens.failedStep = step;
      await h.controller.startEnrollment();
      expect(h.controller.action, AuthenticatedEnrollmentAction.failed);
      expect(h.controller.busy, isFalse);
      expect(h.backend.beginUids, isEmpty);
      expect(tester.takeException(), isNull);
      h.tokens.failedStep = null;
      await h.controller.startEnrollment();
      expect(h.backend.beginUids, [_uid]);
    });
  }

  testWidgets(
    'same uid sign-out and re-login cancels the old token operation',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      h.tokens.blockedStep = 'token';
      h.tokens.gate = Completer<void>();
      final oldStart = h.controller.startEnrollment();
      await _pump(tester);
      await h.signOut();
      await _pump(tester);
      await h.switchTo(_uid);
      await _pump(tester);
      h.tokens.gate!.complete();
      await oldStart;
      expect(h.backend.beginUids, isEmpty);
      expect(h.controller.canStart, isTrue);
    },
  );

  testWidgets('profile losing server confirmation cancels token preparation', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    h.tokens.blockedStep = 'permission';
    h.tokens.gate = Completer<void>();
    final start = h.controller.startEnrollment();
    await _pump(tester);
    h.app.profiles.emitObservation(
      _uid,
      AccountProfileObservation.present(
        profile: _profile(_uid),
        isFromCache: false,
        hasPendingWrites: true,
      ),
    );
    await _pump(tester);
    h.tokens.gate!.complete();
    await start;
    expect(h.tokens.events, ['auto-init', 'permission']);
    expect(h.backend.beginUids, isEmpty);
  });

  testWidgets('late old token does not unlock a newer account operation', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    final oldGate = Completer<void>();
    h.tokens.blockedStep = 'token';
    h.tokens.gate = oldGate;
    final oldStart = h.controller.startEnrollment();
    await _pump(tester);
    await h.switchTo(_otherUid);
    await _pump(tester);
    final newGate = Completer<void>();
    h.tokens.blockedStep = 'permission';
    h.tokens.gate = newGate;
    final newStart = h.controller.startEnrollment();
    await _pump(tester);
    oldGate.complete();
    await oldStart;
    expect(h.controller.busy, isTrue);
    expect(h.backend.beginUids, isEmpty);
    newGate.complete();
    await newStart;
    expect(h.backend.beginUids, [_otherUid]);
  });

  testWidgets(
    'dispose cancels token preparation and borrows the login session',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      h.tokens.blockedStep = 'permission';
      h.tokens.gate = Completer<void>();
      final start = h.controller.startEnrollment();
      await _pump(tester);
      h.disposeController();
      h.tokens.gate!.complete();
      await start;
      expect(h.tokens.events, ['auto-init', 'permission']);
      expect(h.backend.beginUids, isEmpty);
      await h.switchTo(_otherUid);
      await _pump(tester);
      expect(h.app.accountSession.currentIdentity?.uid, _otherUid);
    },
  );

  testWidgets(
    'late confirmation after switch cleans up the initiating account only',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      await h.controller.startEnrollment();
      final oldRequest = h.backend.requestId!;
      final oldInstallation = h.backend.installationId!;
      h.backend.confirmGate = Completer<EnrollmentConfirmation>();
      h.messages.add(h.backend.challenge());
      await _pump(tester);
      await h.switchTo(_otherUid);
      await _pump(tester);
      h.backend.confirmGate!.complete(
        EnrollmentConfirmation(
          registrationDocId: 'old-binding',
          ownerUid: _uid,
          projectId: 'efrps-development-35b58',
          androidAppId: kEmergencyAlertPushAndroidAppId,
          installationId: oldInstallation,
          bindingGeneration: 7,
          active: true,
          enrollmentRequestId: oldRequest,
          duplicate: false,
        ),
      );
      await _pump(tester);
      expect(h.controller.isRegistered, isFalse);
      expect(h.backend.deactivations, [(_uid, 7, _idToken)]);
      expect(h.backend.beginUids, [_uid]);
      expect(h.controller.canStart, isTrue);
    },
  );

  testWidgets(
    'failed old-account cleanup stays uncertain in the next session UI',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      await h.controller.startEnrollment();
      h.messages.add(h.backend.challenge());
      await _pump(tester);
      h.backend.failCleanup = true;
      await h.switchTo(_otherUid);
      await _pump(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AuthenticatedEnrollmentPanel(controller: h.controller),
          ),
        ),
      );
      expect(h.backend.deactivations, [(_uid, 7, _idToken)]);
      expect(h.controller.state.cleanupUncertain, isTrue);
      expect(h.controller.canStart, isFalse);
      expect(find.text(kEnrollmentCleanupUncertainMessage), findsOneWidget);
      expect(find.text('Device enrolled for notifications'), findsNothing);
      await h.controller.startEnrollment();
      expect(h.backend.beginUids, [_uid]);
    },
  );

  testWidgets('timeout releases the button and a late token cannot begin', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    h.tokens.blockedStep = 'token';
    h.tokens.gate = Completer<void>();
    final start = h.controller.startEnrollment();
    await _pump(tester);
    await tester.pump(const Duration(seconds: 1));
    await start;
    expect(h.controller.busy, isFalse);
    expect(h.controller.action, AuthenticatedEnrollmentAction.failed);
    h.tokens.gate!.complete();
    await _pump(tester);
    expect(h.backend.beginUids, isEmpty);
  });

  for (final failure in ['permission', 'empty-token', 'missing-id-token']) {
    testWidgets('$failure cannot call the enrollment backend', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await _pump(tester);
      if (failure == 'permission') {
        h.tokens.permission = PushPermissionStatus.denied;
      }
      if (failure == 'empty-token') h.tokens.token = '';
      if (failure == 'missing-id-token') {
        h.pushSession.currentUser!.token = null;
      }
      await h.controller.startEnrollment();
      expect(h.backend.beginUids, isEmpty);
      expect(h.controller.isRegistered, isFalse);
    });
  }

  testWidgets(
    'existing login and app scope expose the caretaker enrollment panel',
    (tester) async {
      final h = _Harness(signedIn: false);
      addTearDown(h.dispose);
      await tester.pumpWidget(h.widget());
      await _pump(tester);
      h.app.profiles.profiles['uid-signed-in'] = _profile('uid-signed-in');
      h.pushSession.currentUser = _PushUser('uid-signed-in');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter your email address'),
        'care@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter your password'),
        'synthetic-password',
      );
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      final panel = find.byType(AuthenticatedEnrollmentPanel);
      expect(panel, findsOneWidget);
      expect(
        AppSessionScope.of(tester.element(panel)).caretakerEnrollmentController,
        same(h.controller),
      );
      expect(h.tokens.events, isEmpty);
      await tester.ensureVisible(
        find.byKey(const Key('start-caretaker-enrollment')),
      );
      await tester.tap(find.byKey(const Key('start-caretaker-enrollment')));
      await _pump(tester);
      expect(h.backend.beginUids, ['uid-signed-in']);
      expect(
        find.text('Waiting for device confirmation. Keep this app open.'),
        findsOneWidget,
      );
      h.messages.add(h.backend.challenge(uid: 'uid-signed-in'));
      await _pump(tester);
      expect(
        find.text('Device enrolled for notifications'),
        findsOneWidget,
        reason: h.controller.state.toString(),
      );
      for (final secret in [_token, _idToken, _proof]) {
        expect(find.textContaining(secret), findsNothing);
      }
      await h.signOut();
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticatedEnrollmentPanel), findsNothing);
      expect(h.backend.deactivations, [('uid-signed-in', 7, _idToken)]);
    },
  );

  testWidgets(
    'dashboard without an injected controller leaves enrollment absent',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await tester.pumpWidget(h.widget(inject: false));
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticatedEnrollmentPanel), findsNothing);
      expect(h.tokens.events, isEmpty);
    },
  );

  testWidgets(
    'dashboard rejects a controller borrowed from another account scope',
    (tester) async {
      final h = _Harness();
      final other = _Harness();
      addTearDown(h.dispose);
      addTearDown(other.dispose);
      await tester.pumpWidget(h.widget(injected: other.controller));
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticatedEnrollmentPanel), findsNothing);
      expect(find.text('Notification enrollment unavailable.'), findsOneWidget);
      expect(other.tokens.events, isEmpty);
    },
  );

  testWidgets('unresolved confirmation is never rendered as enrolled', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await _pump(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AuthenticatedEnrollmentPanel(controller: h.controller),
        ),
      ),
    );
    await h.controller.startEnrollment();
    h.backend.confirmGate = Completer<EnrollmentConfirmation>();
    h.messages.add(h.backend.challenge());
    await _pump(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(h.controller.state.cleanupUncertain, isTrue);
    expect(find.text(kEnrollmentCleanupUncertainMessage), findsOneWidget);
    expect(find.text('Device enrolled for notifications'), findsNothing);
    expect(h.controller.canStart, isFalse);
  });

  test(
    'normal entrypoints do not select the authenticated enrollment composition',
    () {
      for (final name in [
        'main.dart',
        'main_emulator.dart',
        'main_enrollment_fcm_demo.dart',
      ]) {
        expect(
          File('lib/$name').readAsStringSync(),
          isNot(contains('AuthenticatedEnrollmentController')),
        );
      }
    },
  );
}
