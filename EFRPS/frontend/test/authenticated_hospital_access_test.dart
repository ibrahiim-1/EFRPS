import 'dart:async';
import 'dart:convert';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/hospital_access/authenticated_hospital_client.dart';
import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_config.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import 'package:efrps_mobile/features/hospital/presentation/authenticated_hospital_admin_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';

const _uid = 'hospital-login-fixture';
const _hospital = 'hreg-bound-city';
final _run = 'a' * 32;

class _Credential implements PushAccountCredential {
  bool released = false;
  @override
  String get uid => _uid;
  @override
  Future<String?> bearerToken() async => 'synthetic-token';
  @override
  void release() {
    released = true;
  }
}

class _Credentials implements PushRegistrationCredentialProvider {
  @override
  String? currentUid = _uid;
  final credential = _Credential();
  Completer<PushAccountCredential?>? pending;
  @override
  Future<PushAccountCredential?> credentialFor(String uid) async =>
      pending == null ? credential : pending!.future;
}

class _Tokens extends Fake implements FcmTokenSource {}

class _Transport implements PushBridgeTransport {
  final requests = <PushBridgeRequest>[];
  Map<String, dynamic> response = {
    'schemaVersion': 1,
    'projectId': 'efrps-development-35b58',
    'ownerUid': _uid,
    'role': 'hospital',
    'hospitalId': _hospital,
    'result': {'hospitalName': 'Bound City Hospital'},
  };
  bool redirected = false;
  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    requests.add(request);
    return PushBridgeResponse(
      statusCode: 200,
      bodyBytes: utf8.encode(jsonEncode(response)),
      redirected: redirected,
    );
  }
}

class _Client implements HospitalAccessClient {
  _Client(this.role);
  final AccountRole role;
  final calls = <Map<String, Object?>>[];
  Completer<HospitalAccessReply>? pending;
  bool deny = false;
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    calls.add(body);
    if (deny) throw const HospitalAccessFailure(403);
    if (pending != null) return pending!.future;
    final context = HospitalAccessContext(
      uid: uid,
      role: role,
      hospitalId: role == AccountRole.hospital ? _hospital : null,
      hospitalName: role == AccountRole.hospital ? 'Bound City Hospital' : null,
    );
    final result = body['action'] == 'session'
        ? {'hospitalName': context.hospitalName}
        : body['action'] == 'registrations' || body['action'] == 'review'
        ? {
            'registrations': [
              {
                'id': 'hreg-pending',
                'name': 'Pending Hospital',
                'address': 'Synthetic street',
                'latitude': 33.7,
                'longitude': 73.05,
                'status': body['action'] == 'review' ? 'approved' : 'pending',
                'active': body['action'] == 'review',
              },
            ],
          }
        : <String, dynamic>{
            'runId': _run,
            'incidentId': 'b' * 64,
            'emergencyReason': 'EMERGENCY_USER_REQUESTED',
            'assignedHospital': _hospital,
            'acknowledgedAt': null,
            'preparingAt': null,
            'dispatchedAt': null,
            'hospitalOptions': [
              {
                'id': _hospital,
                'name': 'Bound City Hospital',
                'eligible': true,
              },
            ],
          };
    return HospitalAccessReply(
      context: context,
      result: Map<String, dynamic>.from(result),
    );
  }
}

class _Harness {
  _Harness(AccountRole role, {bool signedIn = true}) {
    auth = FakeAuthService(
      initialIdentity: signedIn ? const AuthenticatedIdentity(uid: _uid) : null,
    );
    profiles.profiles[_uid] = AccountProfile(
      uid: _uid,
      email: 'fixture@example.invalid',
      displayName: 'Fixture',
      role: role,
      status: AccountStatus.active,
    );
    scope = AuthenticatedEnrollmentDemoScope.inject(
      config: AuthenticatedEnrollmentDemoConfig.parse(
        debugBuild: true,
        android: true,
        pushEnabled: true,
        environment: 'efrps-development-35b58',
        base: 'http://127.0.0.1:18272',
        installationId: 'auth-enroll-fixture',
        policy: 'proposed_default',
      ),
      authService: auth,
      profileService: profiles,
      credentials: _Credentials(),
      tokens: _Tokens(),
      messages: const Stream.empty(),
      transport: _Transport(),
    );
    client = _Client(role);
  }
  late final FakeAuthService auth;
  final profiles = FakeAccountProfileService();
  late final AuthenticatedEnrollmentDemoScope scope;
  late final _Client client;
  Future<void> dispose() async {
    scope.dispose();
    await profiles.dispose();
    await auth.dispose();
  }
}

void main() {
  test(
    'bearer client checks owner/context, releases credentials and never sends actor',
    () async {
      final credentials = _Credentials();
      final transport = _Transport();
      final client = HttpHospitalAccessClient(
        credentials: credentials,
        transport: transport,
      );
      final reply = await client.request(
        uid: _uid,
        body: {'action': 'session'},
      );
      expect(reply.context.hospitalId, _hospital);
      expect(credentials.credential.released, true);
      expect(
        transport.requests.single.url.toString(),
        'http://127.0.0.1:18275/v1/hospital-access',
      );
      expect(jsonDecode(utf8.decode(transport.requests.single.body)), {
        'action': 'session',
      });
      await expectLater(
        client.request(uid: _uid, body: {'action': 'view', 'actor': 'admin'}),
        throwsA(isA<HospitalAccessFailure>()),
      );
      expect(transport.requests.length, 1);
      transport.response['hospitalId'] = 'hreg-other';
      await expectLater(
        client.request(
          uid: _uid,
          body: {'action': 'view'},
          expected: reply.context,
        ),
        throwsA(isA<HospitalAccessFailure>()),
      );
      transport.response['ownerUid'] = 'other-owner';
      await expectLater(
        client.request(uid: _uid, body: {'action': 'session'}),
        throwsA(isA<HospitalAccessFailure>()),
      );
      transport.redirected = true;
      await expectLater(
        client.request(uid: _uid, body: {'action': 'session'}),
        throwsA(isA<HospitalAccessFailure>()),
      );
    },
  );

  test('account switch while obtaining a credential prevents HTTP', () async {
    final credentials = _Credentials()
      ..pending = Completer<PushAccountCredential?>();
    final transport = _Transport();
    final request = HttpHospitalAccessClient(
      credentials: credentials,
      transport: transport,
    ).request(uid: _uid, body: {'action': 'session'});
    credentials.currentUid = 'other-owner';
    credentials.pending!.complete(credentials.credential);
    await expectLater(request, throwsA(isA<HospitalAccessFailure>()));
    expect(credentials.credential.released, true);
    expect(transport.requests, isEmpty);
  });

  testWidgets(
    'hospital account has bound incident actions without actor picker or approval controls',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.hospital);
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: h.scope,
            client: h.client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Signed-in hospital: Bound City Hospital'),
        findsOneWidget,
      );
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('Approve'), findsNothing);
      expect(
        h.client.calls.map((body) => body['action']),
        containsAll(['session', 'view']),
      );
      expect(h.client.calls.every((body) => !body.containsKey('actor')), true);
      h.client.deny = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Signed-in hospital: Bound City Hospital'), findsNothing);
      expect(find.textContaining('Hospital access unavailable.'), findsOneWidget);
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      expect(
        find.text('Signed-in hospital: Bound City Hospital'),
        findsNothing,
      );
      expect(
        find.text('Hospital / Admin login — existing accounts only'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'caretaker cannot enter hospital and late session after signout is discarded',
    (tester) async {
      final h = _Harness(AccountRole.caretaker);
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: h.scope,
            client: h.client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(h.client.calls, isEmpty);
      expect(
        find.textContaining('An existing active Hospital or Admin account'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      final second = _Harness(AccountRole.hospital);
      addTearDown(second.dispose);
      second.client.pending = Completer<HospitalAccessReply>();
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: second.scope,
            client: second.client,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await second.scope.authSession.signOut();
      await tester.pumpAndSettle();
      second.client.pending!.complete(
        const HospitalAccessReply(
          context: HospitalAccessContext(
            uid: _uid,
            role: AccountRole.hospital,
            hospitalId: _hospital,
          ),
          result: {},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Signed-in hospital:'), findsNothing);
    },
  );

  testWidgets(
    'admin directory uses authenticated review and signout clears nested directory',
    (tester) async {
      final h = _Harness(AccountRole.admin);
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: h.scope,
            client: h.client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.text('Manage hospital registrations');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(
        h.client.calls
            .where((body) => body['action'] == 'review')
            .single['hospital'],
        'hreg-pending',
      );
      expect(h.client.calls.every((body) => !body.containsKey('actor')), true);
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      expect(find.text('Pending Hospital'), findsNothing);
    },
  );
}
