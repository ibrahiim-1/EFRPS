import 'dart:async';
import 'dart:convert';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/presentation_accounts.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/hospital_access/authenticated_hospital_client.dart';
import 'package:efrps_mobile/core/push/fcm_token_probe.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_registration_credentials.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_config.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import 'package:efrps_mobile/features/admin/presentation/confirm_account_deletion.dart';
import 'package:efrps_mobile/features/hospital/presentation/authenticated_hospital_admin_page.dart';
import 'package:efrps_mobile/features/patient/presentation/authenticated_patient_monitoring_page.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_monitoring_session.dart';
import 'package:efrps_mobile/features/patient/presentation/account_links_page.dart';
import 'package:efrps_mobile/features/authenticated_enrollment_demo/demo_account_session.dart';
import 'package:efrps_mobile/features/presentation_demo/presentation_demo_app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  bool discovery = false;
  Completer<HospitalAccessReply>? casesPending;
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    calls.add(body);
    if (deny) throw const HospitalAccessFailure(403);
    if (pending != null) return pending!.future;
    if (body['action'] == 'cases' && casesPending != null) {
      return casesPending!.future;
    }
    final context = HospitalAccessContext(
      uid: uid,
      role: role,
      hospitalId: role == AccountRole.hospital ? _hospital : null,
      hospitalName: role == AccountRole.hospital ? 'Bound City Hospital' : null,
    );
    final selectedRun = body['runId'] as String? ?? _run;
    final result = body['action'] == 'session'
        ? {
            'hospitalName': context.hospitalName,
            if (discovery) 'caseDiscovery': true,
          }
        : body['action'] == 'cases'
        ? {
            'limit': 20,
            'cases': [
              for (final run in [_run, 'c' * 32])
                {
                  'runId': run,
                  'incidentId': run == _run ? 'b' * 64 : 'c' * 64,
                  'assignedHospital': _hospital,
                  'acknowledgedAt': null,
                  'preparingAt': null,
                  'dispatchedAt': null,
                },
            ],
          }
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
            'runId': selectedRun,
            'incidentId': selectedRun == _run ? 'b' * 64 : 'c' * 64,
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

class _ReadableHospitalClient extends _Client {
  _ReadableHospitalClient(super.role) {
    discovery = true;
  }
  final stages = <String, int>{};
  Completer<void>? responsePending;
  bool directoryFail = false;
  final registrations = <Map<String, dynamic>>[
    {
      'id': 'hreg-active',
      'name': 'Already Approved',
      'address': 'Active street',
      'latitude': 33.71,
      'longitude': 73.04,
      'status': 'approved',
      'active': true,
    },
    {
      'id': 'hreg-pending',
      'name': 'Needs Approval',
      'address': 'Pending street',
      'latitude': 33.7,
      'longitude': 73.05,
      'status': 'pending',
      'active': false,
    },
  ];

  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    final reply = await super.request(uid: uid, body: body, expected: expected);
    final action = body['action'];
    final run = body['runId'] as String? ?? _run;
    if (const {'registrations', 'review', 'availability'}.contains(action)) {
      if (directoryFail) throw const HospitalAccessFailure(503);
      if (action == 'review' || action == 'availability') {
        final row = registrations.singleWhere(
          (row) => row['id'] == body['hospital'],
        );
        if (action == 'review') {
          row['status'] = body['value'];
          row['active'] = body['value'] == 'approved';
        } else {
          row['active'] = body['value'] == 'active';
        }
      }
      return HospitalAccessReply(
        context: reply.context,
        result: {
          'registrations': registrations
              .map((row) => Map<String, dynamic>.from(row))
              .toList(),
        },
      );
    }
    if (const {
      'acknowledge',
      'prepare',
      'ambulance_dispatched',
    }.contains(action)) {
      if (responsePending != null) await responsePending!.future;
      stages[run] = action == 'acknowledge'
          ? 1
          : action == 'prepare'
          ? 2
          : 3;
    }
    Map<String, Object?> times(String key) => {
      'acknowledgedAt': (stages[key] ?? 0) >= 1 ? '2026-11-12T10:00:00Z' : null,
      'preparingAt': (stages[key] ?? 0) >= 2 ? '2026-11-12T10:01:00Z' : null,
      'dispatchedAt': (stages[key] ?? 0) >= 3 ? '2026-11-12T10:02:00Z' : null,
    };
    if (action == 'session') return reply;
    if (action == 'cases') {
      return HospitalAccessReply(
        context: reply.context,
        result: {
          'limit': 20,
          'cases': [
            for (final row in reply.result['cases'] as List)
              {
                ...row as Map<String, dynamic>,
                ...times(row['runId'] as String),
              },
          ],
        },
      );
    }
    return HospitalAccessReply(
      context: reply.context,
      result: {
        ...reply.result,
        ...times(run),
        'locationStatus': 'captured',
        'patientLocation': {
          'status': 'captured',
          'latitude': 33.71,
          'longitude': 73.05,
          'accuracyM': 15,
        },
        'locationReceivedAt': '2026-11-12T10:00:00Z',
      },
    );
  }
}

class _Harness {
  _Harness(
    AccountRole role, {
    bool signedIn = true,
    bool enableProfileTools = false,
  }) {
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
      enableProfileTools: enableProfileTools,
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

class _AccessTransport<T extends HospitalAccessClient>
    implements PushBridgeTransport {
  _AccessTransport(this.client);
  final T client;

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    final body = jsonDecode(utf8.decode(request.body)) as Map<String, dynamic>;
    final HospitalAccessReply reply;
    try {
      reply = await client.request(uid: _uid, body: body);
    } on HospitalAccessFailure catch (error) {
      return PushBridgeResponse(
        statusCode: error.status,
        redirected: false,
        bodyBytes: const [],
      );
    }
    return PushBridgeResponse(
      statusCode: 200,
      redirected: false,
      bodyBytes: utf8.encode(
        jsonEncode({
          'schemaVersion': 1,
          'projectId': 'efrps-development-35b58',
          'ownerUid': reply.context.uid,
          'role': reply.context.role.name,
          'hospitalId': reply.context.hospitalId,
          'result': reply.result,
        }),
      ),
    );
  }
}

class _PatientClient implements HospitalAccessClient {
  final calls = <Map<String, Object?>>[];
  bool deny = false;
  Completer<HospitalAccessReply>? pending;
  HospitalAccessReply reply({bool session = true}) {
    final incident = <String, dynamic>{
      'runId': _run,
      'incidentId': 'b' * 64,
      'emergencyReason': 'EMERGENCY_USER_REQUESTED',
      'assignedHospital': null,
      'acknowledgedAt': null,
      'preparingAt': null,
      'dispatchedAt': null,
      'locationStatus': 'pending',
      'monitoringStatus': 'waiting',
      'hospitalOptions': [],
    };
    return HospitalAccessReply(
      context: const HospitalAccessContext(
        uid: _uid,
        role: AccountRole.patient,
      ),
      result: session
          ? {
              'patientId': _uid,
              'caretakerUid': 'linked-caretaker',
              'caretakerName': 'Linked Caretaker',
              'linkId': 'rel-existing-link',
              'runId': _run,
              'incident': incident,
            }
          : incident,
    );
  }

  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    calls.add(body);
    if (deny) throw const HospitalAccessFailure(403);
    if (pending != null) return pending!.future;
    return reply(session: body['action'] == 'session');
  }
}

class _PreparationClient extends _PatientClient {
  bool workerReady = false, refuse = false;
  Completer<HospitalAccessReply>? preparationPending;
  HospitalAccessReply preparationReply() => HospitalAccessReply(
    context: const HospitalAccessContext(uid: _uid, role: AccountRole.patient),
    result: {
      'patientId': _uid,
      'caretakerUid': 'linked-caretaker',
      'linkId': 'rel-existing-link',
      'runId': _run,
      'preparationStatus': workerReady ? 'ready' : 'queued',
      'workerReady': workerReady,
      'deliveryMode': workerReady ? 'fake' : null,
    },
  );
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    calls.add(body);
    if (refuse) throw const HospitalAccessFailure(403);
    if (body['action'] == 'prepare_session' ||
        body['action'] == 'preparation_status') {
      if (preparationPending != null) return preparationPending!.future;
      return preparationReply();
    }
    if (!workerReady) throw const HospitalAccessFailure(409);
    if (body['action'] == 'session') {
      final session = reply();
      return HospitalAccessReply(
        context: session.context,
        result: {...session.result, 'workerDelivery': 'fake'},
      );
    }
    return reply(session: body['action'] == 'session');
  }
}

class _DashboardClient extends _PreparationClient {
  _DashboardClient() {
    workerReady = true;
  }
  String monitoring = 'ready';
  bool locationAvailable = true;
  bool expired = false;
  bool exhausted = false;
  bool unlocated = false;
  bool possibleFall = false;
  Map<String, Object?>? sensorRisk;
  String response = 'dispatched';
  Completer<HospitalAccessReply>? viewPending;
  @override
  HospitalAccessReply reply({bool session = true}) {
    final original = super.reply(session: session);
    final incident = <String, dynamic>{
      ...super.reply(session: false).result,
      'monitoringStatus': monitoring,
      if (possibleFall) ...{
        'emergencyReason': 'AWAITING_SENSOR_EVENT',
        'fallConfirmation': {'id': 'f' * 32, 'remainingMs': 20000},
      },
      'monitoringLocationStatus': locationAvailable
          ? 'available'
          : 'unavailable',
      'monitoringSessionExpired': expired,
      'locationStatus': monitoring == 'triggered' ? 'captured' : 'pending',
      'assignedHospital': monitoring == 'triggered' ? _hospital : null,
      'acknowledgedAt': monitoring == 'triggered'
          ? '2026-11-11T12:00:00Z'
          : null,
      'preparingAt': monitoring == 'triggered' ? '2026-11-11T12:01:00Z' : null,
      'dispatchedAt': monitoring == 'triggered' && response == 'dispatched'
          ? '2026-11-11T12:02:00Z'
          : null,
      'hospitalOptions': [
        {'id': _hospital, 'name': 'City Hospital', 'eligible': true},
      ],
      if (exhausted) ...{
        'dispatchStatus': 'no_hospital_accepted',
        'assignedHospital': null,
        'acknowledgedAt': null,
        'preparingAt': null,
        'dispatchedAt': null,
      },
      if (unlocated) ...{
        'locationStatus': 'unavailable',
        'monitoringLocationSource': 'timeout',
        'dispatchStatus': 'waiting_for_location',
        'assignedHospital': null,
        'acknowledgedAt': null,
        'preparingAt': null,
        'dispatchedAt': null,
      },
    };
    return HospitalAccessReply(
      context: original.context,
      result: session ? {...original.result, 'incident': incident} : incident,
    );
  }

  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    if (body['action'] == 'activity_risk' && sensorRisk != null) {
      calls.add(body);
      return HospitalAccessReply(
        context: const HospitalAccessContext(
          uid: _uid,
          role: AccountRole.patient,
        ),
        result: {...sensorRisk!},
      );
    }
    if (body['action'] == 'respond_to_fall') {
      calls.add(body);
      possibleFall = false;
      return reply(session: false);
    }
    if (body['action'] == 'view' && viewPending != null) {
      calls.add(body);
      return viewPending!.future;
    }
    if (body['action'] == 'prepare_next_session') {
      calls.add(body);
      workerReady = false;
      return preparationReply();
    }
    return super.request(uid: uid, body: body, expected: expected);
  }
}

class _RecordedSessionClient extends _PreparationClient {
  bool wrongDelivery = false;
  String source = 'recorded_sisfall';
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    final value = await super.request(uid: uid, body: body, expected: expected);
    if (body['action'] != 'session') return value;
    return HospitalAccessReply(
      context: value.context,
      result: {
        ...value.result,
        'eventSource': source,
        'workerDelivery': wrongDelivery ? 'live' : 'fake',
      },
    );
  }
}

class _ReconnectClient extends _PreparationClient {
  int? failStatus;
  bool losePreparationReply = false;
  Completer<HospitalAccessReply>? recoveryPending;
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    if (failStatus != null) {
      calls.add(body);
      throw HospitalAccessFailure(failStatus!);
    }
    if (losePreparationReply && body['action'] == 'prepare_session') {
      calls.add(body);
      losePreparationReply = false;
      workerReady = true; // Server prepared it; the response was lost.
      throw const HospitalAccessFailure(503);
    }
    if (body['action'] == 'session' && recoveryPending != null) {
      calls.add(body);
      return recoveryPending!.future;
    }
    return super.request(uid: uid, body: body, expected: expected);
  }
}

class _InactivePreparationClient extends _RecordedSessionClient {
  bool inactive = true, rejectNext = false;
  String currentRun = _run;
  Completer<HospitalAccessReply>? nextPending;

  @override
  HospitalAccessReply preparationReply() {
    final original = super.preparationReply();
    return HospitalAccessReply(
      context: original.context,
      result: {
        ...original.result,
        'runId': currentRun,
        if (inactive) ...{
          'preparationStatus': 'ready',
          'workerReady': false,
          'deliveryMode': 'fake',
        },
      },
    );
  }

  @override
  HospitalAccessReply reply({bool session = true}) {
    final original = super.reply(session: session);
    return HospitalAccessReply(
      context: original.context,
      result: {
        ...original.result,
        'runId': currentRun,
        if (session)
          'incident': {
            ...original.result['incident'] as Map<String, dynamic>,
            'runId': currentRun,
          },
      },
    );
  }

  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    if (body['action'] == 'prepare_next_session') {
      calls.add(body);
      if (rejectNext) throw const HospitalAccessFailure(409);
      inactive = false;
      currentRun = 'd' * 32;
      source = 'ble_sensor';
      if (nextPending != null) return nextPending!.future;
      return preparationReply();
    }
    return super.request(uid: uid, body: body, expected: expected);
  }
}

class _AccountLinkClient implements HospitalAccessClient {
  _AccountLinkClient(this.role);
  final AccountRole role;
  final calls = <Map<String, Object?>>[];
  Completer<HospitalAccessReply>? pending;
  bool accepted = false, foreign = false;
  String phase = 'free';
  static final requestId = 'applink_${'a' * 32}';
  HospitalAccessReply reply() => HospitalAccessReply(
    context: HospitalAccessContext(uid: _uid, role: role),
    result: {
      'unlinkRequests': [],
      'linkedPatients': [],
      'patientState': role == AccountRole.patient
          ? {
              'phase': phase,
              'caretakerUid': phase == 'free' ? null : 'caretaker-target',
              'caretakerName': phase == 'free' ? null : 'Target caretaker',
              'requestId': phase == 'pending_link' ? requestId : null,
              'linkId': phase == 'linked' ? 'rel_$requestId' : null,
            }
          : null,
      'requests': role == AccountRole.caretaker && !accepted
          ? [
              {
                'requestId': requestId,
                'patientUid': 'patient-target',
                'patientName': 'Request Patient',
                'caretakerUid': foreign ? 'other-caretaker' : _uid,
                'caretakerName': 'Fixture',
              },
            ]
          : [],
    },
  );
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    calls.add(body);
    if (pending != null) return pending!.future;
    if (body['action'] == 'search_caretakers') {
      return HospitalAccessReply(
        context: HospitalAccessContext(uid: _uid, role: role),
        result: {
          'query': (body['query'] as String).trim().toLowerCase(),
          'limit': 20,
          'items': [
            {
              'caretakerUid': 'caretaker-target',
              'displayName': 'Target caretaker',
              'email': 'target@example.invalid',
              'revision': 'directory-version',
            },
          ],
        },
      );
    }
    if (body['action'] == 'request') phase = 'pending_link';
    if (body['action'] == 'accept' || body['action'] == 'reject') {
      accepted = true;
    }
    return reply();
  }
}

class _UnlinkClient extends _AccountLinkClient {
  _UnlinkClient(super.role) {
    phase = 'linked';
    accepted = true;
  }
  bool unlinkPending = false, foreignUnlink = false;
  static final unlinkId = 'appunlink_${'b' * 32}';
  @override
  HospitalAccessReply reply() {
    final data = super.reply().result;
    if (role == AccountRole.patient && phase == 'pending_unlink') {
      data['patientState'] = {
        ...data['patientState'] as Map<String, dynamic>,
        'requestId': unlinkId,
        'linkId': 'rel_${_AccountLinkClient.requestId}',
      };
    }
    data['unlinkRequests'] = role == AccountRole.caretaker && unlinkPending
        ? [
            {
              'requestId': unlinkId,
              'linkId': 'rel_${_AccountLinkClient.requestId}',
              'patientUid': 'patient-target',
              'patientName': 'Unlink Patient',
              'caretakerUid': foreignUnlink ? 'other-caretaker' : _uid,
              'caretakerName': 'Fixture',
            },
          ]
        : [];
    return HospitalAccessReply(
      context: HospitalAccessContext(uid: _uid, role: role),
      result: data,
    );
  }

  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    calls.add(body);
    if (pending != null) return pending!.future;
    if (body['action'] == 'request_unlink') phase = 'pending_unlink';
    if (body['action'] == 'approve_unlink' ||
        body['action'] == 'reject_unlink') {
      unlinkPending = false;
    }
    return reply();
  }
}

class _LinkedPatientsClient extends _UnlinkClient {
  _LinkedPatientsClient() : super(AccountRole.caretaker);
  bool visible = true, foreignLinked = false;
  String linkedPhase = 'linked';
  @override
  HospitalAccessReply reply() {
    final previous = super.reply();
    return HospitalAccessReply(
      context: previous.context,
      result: {
        ...previous.result,
        'linkedPatients': visible
            ? [
                {
                  'patientUid': 'patient-target',
                  'patientName': 'Current Patient',
                  'caretakerUid': foreignLinked ? 'another-caretaker' : _uid,
                  'linkId': 'rel_${_AccountLinkClient.requestId}',
                  'phase': linkedPhase,
                },
              ]
            : [],
      },
    );
  }

  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    if (pending == null) {
      if (body['action'] == 'accept') {
        visible = true;
        accepted = true;
      }
      if (body['action'] == 'approve_unlink') visible = false;
    }
    return super.request(uid: uid, body: body, expected: expected);
  }
}

class _LinkedHistoryClient extends _LinkedPatientsClient {
  Completer<HospitalAccessReply>? historyPending;
  bool wrongHistoryLink = false;
  String? lastHistoryUid;
  static final historyFall = 'c' * 64;
  HospitalAccessReply historyReply({bool detail = false}) =>
      HospitalAccessReply(
        context: const HospitalAccessContext(
          uid: _uid,
          role: AccountRole.caretaker,
        ),
        result: {
          'patientId': 'patient-target',
          'linkId': wrongHistoryLink
              ? 'rel-stale'
              : 'rel_${_AccountLinkClient.requestId}',
          'history': detail
              ? {
                  'patientId': 'patient-target',
                  'fallDocumentId': historyFall,
                  'reason': 'EMERGENCY_USER_REQUESTED',
                  'startedAt': '2026-03-02T10:00:00.995000',
                  'resolvedAt': '2026-03-02T10:00:01.040000',
                  'publishedAt': '2026-11-10T16:00:00.000000Z',
                  'hospital': {
                    'patientId': 'patient-target',
                    'incidentId': historyFall,
                    'assignedHospital': {
                      'id': _hospital,
                      'name': 'Selected History Hospital',
                    },
                    'routingStatus': 'ambulance_dispatched',
                    'dispatchedAt': '2026-11-10T16:00:03.000000Z',
                    'latestResponse': {
                      'hospitalId': _hospital,
                      'hospitalName': 'Selected History Hospital',
                      'status': 'ambulance_dispatched',
                      'recordedAt': '2026-11-10T16:00:03.000000Z',
                    },
                  },
                }
              : {
                  'limit': 20,
                  'items': [
                    {
                      'fallDocumentId': historyFall,
                      'reason': 'EMERGENCY_USER_REQUESTED',
                      'resolvedAt': '2026-03-02T10:00:01.040000',
                      'publishedAt': '2026-11-10T16:00:00.000000Z',
                    },
                  ],
                },
        },
      );
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    if (body['action'] == 'patient_activity_risk') {
      calls.add(body);
      return HospitalAccessReply(
        context: const HospitalAccessContext(
          uid: _uid,
          role: AccountRole.caretaker,
        ),
        result: {
          'patientId': 'patient-target',
          'linkId': 'rel_${_AccountLinkClient.requestId}',
          'windowDays': 7,
          'coverage': 'ble_activity_history',
          'history': [
            {
              'day': '2026-11-20',
              'seconds': {'SITTING': 22},
              'score': 80,
            },
          ],
          'lastActivity': 'SITTING',
          'observedAt': '2026-11-20T12:00:00',
          'dismissed24h': 0,
          'validBaselineDays': 0,
          'historyLimited': false,
          'verifiedFalls': 2,
          'score': 80,
          'level': 'HIGH',
        },
      );
    }
    if (body['action'] == 'patient_recent' ||
        body['action'] == 'patient_history') {
      calls.add(body);
      lastHistoryUid = uid;
      if (historyPending != null) return historyPending!.future;
      return historyReply(detail: body['action'] == 'patient_history');
    }
    return super.request(uid: uid, body: body, expected: expected);
  }
}

Future<void> _openLinkedHistory(
  WidgetTester tester,
  _Harness h,
  _LinkedHistoryClient client, {
  bool detail = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AccountLinksPage(
        scope: DemoAccountSession.borrow(h.scope),
        client: client,
        onClose: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Open Patient emergencies'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open Patient emergencies'));
  await tester.pumpAndSettle();
  if (!detail) return;
  await tester.ensureVisible(find.text('Open saved emergency'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open saved emergency'));
  await tester.pumpAndSettle();
}

class _NameSearchClient extends _AccountLinkClient {
  _NameSearchClient() : super(AccountRole.patient);
  Completer<HospitalAccessReply>? searchPending;
  bool staleRequest = false;
  HospitalAccessReply searchReply(String query) => HospitalAccessReply(
    context: const HospitalAccessContext(uid: _uid, role: AccountRole.patient),
    result: {
      'query': query.trim().toLowerCase(),
      'limit': 20,
      'items': [
        {
          'caretakerUid': 'first-care',
          'displayName': 'Same Name',
          'email': 'first@example.invalid',
          'revision': 'first-v1',
        },
        {
          'caretakerUid': 'second-care',
          'displayName': 'Same Name',
          'email': 'second@example.invalid',
          'revision': 'second-v1',
        },
      ],
    },
  );
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    if (body['action'] == 'search_caretakers') {
      calls.add(body);
      return searchPending?.future ?? searchReply(body['query'] as String);
    }
    if (body['action'] == 'request' && staleRequest) {
      calls.add(body);
      throw const HospitalAccessFailure(409);
    }
    return super.request(uid: uid, body: body, expected: expected);
  }
}

Future<void> _searchByName(
  WidgetTester tester,
  _Harness h,
  _NameSearchClient client,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AccountLinksPage(
        scope: DemoAccountSession.borrow(h.scope),
        client: client,
        onClose: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), 'Same');
  await tester.ensureVisible(find.text('Search Caretakers'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Search Caretakers'));
  await tester.pumpAndSettle();
}

Future<void> _selectSearchEmail(WidgetTester tester, String email) async {
  final card = find.ancestor(of: find.text(email), matching: find.byType(Card));
  final select = find.descendant(
    of: card,
    matching: find.widgetWithText(TextButton, 'Select'),
  );
  await tester.ensureVisible(select);
  await tester.pumpAndSettle();
  await tester.tap(select);
  await tester.pumpAndSettle();
}

class _FamilyClient extends _PatientClient {
  Map<String, dynamic> saved = {
    'email': null,
    'enabled': false,
    'revision': null,
  };
  Completer<HospitalAccessReply>? savePending;
  bool conflict = false;
  bool invalidEmail = false;
  HospitalAccessReply contactReply() => HospitalAccessReply(
    context: const HospitalAccessContext(uid: _uid, role: AccountRole.patient),
    result: Map.of(saved),
  );
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    if (body['action'] == 'session') throw const HospitalAccessFailure(403);
    if (body['action'] == 'family_contact' ||
        body['action'] == 'save_family_contact') {
      calls.add(body);
      if (body['action'] == 'save_family_contact') {
        if (invalidEmail) throw const HospitalAccessFailure(400);
        if (conflict) throw const HospitalAccessFailure(409);
        if (savePending != null) return savePending!.future;
        saved = {
          'email': body['email'],
          'enabled': body['enabled'],
          'revision': 'saved-version',
        };
      }
      return contactReply();
    }
    return super.request(uid: uid, body: body, expected: expected);
  }
}

Future<void> _openFamily(
  WidgetTester tester,
  _Harness h,
  _FamilyClient client,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AuthenticatedPatientMonitoringPage(
        scope: PatientMonitoringSession.borrow(h.scope),
        client: client,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Family email contact'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Family email contact'));
  await tester.pumpAndSettle();
}

class _HistoryClient extends _PatientClient {
  bool wrongHistoryOwner = false;
  Completer<HospitalAccessReply>? historyPending;
  HospitalAccessReply historyReply({bool detail = false}) =>
      HospitalAccessReply(
        context: const HospitalAccessContext(
          uid: _uid,
          role: AccountRole.patient,
        ),
        result: detail
            ? {
                'patientId': wrongHistoryOwner ? 'other-patient' : _uid,
                'fallDocumentId': 'b' * 64,
                'reason': 'EMERGENCY_USER_REQUESTED',
                'startedAt': '2026-03-02T10:00:00.995000',
                'resolvedAt': '2026-03-02T10:00:01.040000',
                'publishedAt': '2026-11-10T12:00:00.000000Z',
                'hospital': {
                  'patientId': _uid,
                  'incidentId': 'b' * 64,
                  'assignedHospital': {
                    'id': _hospital,
                    'name': 'Saved History Hospital',
                  },
                  'routingStatus': 'ambulance_dispatched',
                  'dispatchedAt': '2026-11-10T12:00:03.000000Z',
                  'latestResponse': {
                    'hospitalId': _hospital,
                    'hospitalName': 'Saved History Hospital',
                    'status': 'ambulance_dispatched',
                    'recordedAt': '2026-11-10T12:00:03.000000Z',
                  },
                },
              }
            : {
                'limit': 20,
                'items': [
                  {
                    'fallDocumentId': 'b' * 64,
                    'reason': 'EMERGENCY_USER_REQUESTED',
                    'resolvedAt': '2026-03-02T10:00:01.040000',
                    'publishedAt': '2026-11-10T12:00:00.000000Z',
                  },
                ],
              },
      );
  @override
  Future<HospitalAccessReply> request({
    required String uid,
    required Map<String, Object?> body,
    HospitalAccessContext? expected,
  }) async {
    if (body['action'] == 'session') {
      calls.add(body);
      throw const HospitalAccessFailure(403);
    }
    if (body['action'] == 'recent' || body['action'] == 'read_history') {
      calls.add(body);
      if (historyPending != null) return historyPending!.future;
      return historyReply(detail: body['action'] == 'read_history');
    }
    return super.request(uid: uid, body: body, expected: expected);
  }
}

void main() {
  testWidgets(
    'account removal previews the exact login and waits for confirmation',
    (tester) async {
      final transport = _Transport();
      final accounts = PresentationAccounts(_Credentials(), transport);
      final confirmation = 'a' * 64;
      transport.response['result'] = {
        'displayName': 'Patient A',
        'hasLogin': true,
        'authEmail': 'patient-a@example.invalid',
        'canDelete': false,
        'confirmation': confirmation,
      };
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => confirmAccountDeletion(
                  context,
                  accounts: accounts,
                  adminUid: _uid,
                  role: 'patient',
                  target: 'test-patient-a',
                ),
                child: const Text('Delete account'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(find.text('patient-a@example.invalid'), findsOneWidget);
      expect(find.text('Firebase deletion unavailable'), findsOneWidget);
      expect(find.text('Delete permanently'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(transport.requests, hasLength(1));

      (transport.response['result'] as Map)['canDelete'] = true;
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(find.text('test-patient-a'), findsOneWidget);
      expect(transport.requests, hasLength(2));
      transport.response['result'] = {'status': 'deleted'};
      await tester.tap(find.text('Delete permanently'));
      await tester.pumpAndSettle();
      expect(transport.requests, hasLength(3));
      expect(jsonDecode(utf8.decode(transport.requests.last.body)), {
        'action': 'delete_account',
        'role': 'patient',
        'target': 'test-patient-a',
        'confirmation': confirmation,
      });
    },
  );
  testWidgets(
    'Patient risk card reports limited coverage and never renders missing data as low risk',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _DashboardClient()
        ..sensorRisk = {
          'patientId': _uid,
          'windowDays': 7,
          'coverage': 'ble_activity_history',
          'history': [
            {
              'day': '2026-11-20',
              'seconds': {'SITTING': 22},
              'score': 80,
            },
          ],
          'lastActivity': 'SITTING',
          'observedAt': '2026-11-20T12:00:00',
          'dismissed24h': 0,
          'validBaselineDays': 0,
          'historyLimited': false,
          'verifiedFalls': 2,
          'score': 80,
          'level': 'HIGH',
        };
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.text('Check risk score');
      await tester.scrollUntilVisible(
        button,
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('80/100 · High'), findsOneWidget);
      expect(find.textContaining('Last wearable activity'), findsOneWidget);
      client.sensorRisk!.addAll({
        'score': null,
        'level': null,
        'verifiedFalls': 0,
      });
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(
        find.text('Insufficient observations for a risk score.'),
        findsOneWidget,
      );
      expect(find.text('0/100 · Low'), findsNothing);
    },
  );

  testWidgets(
    'Patient fall prompt submits I am okay for the displayed confirmation',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _DashboardClient()..possibleFall = true;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Possible fall detected'), findsOneWidget);
      expect(find.text('Call for emergency'), findsOneWidget);
      await tester.ensureVisible(find.text('I am okay'));
      await tester.tap(find.text('I am okay'));
      await tester.pumpAndSettle();
      expect(
        client.calls.singleWhere((body) => body['action'] == 'respond_to_fall'),
        containsPair('confirmationId', 'f' * 32),
      );
      expect(
        client.calls.singleWhere((body) => body['action'] == 'respond_to_fall'),
        containsPair('decision', 'IM_OK'),
      );
      expect(find.text('Possible fall detected'), findsNothing);
      expect(find.text('Monitoring ready'), findsOneWidget);
    },
  );

  testWidgets('expired unlocated incident offers explicit recovery only', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final h = _Harness(AccountRole.patient);
    final client = _DashboardClient()
      ..monitoring = 'triggered'
      ..unlocated = true;
    addTearDown(h.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AuthenticatedPatientMonitoringPage(
          scope: PatientMonitoringSession.borrow(h.scope),
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Prepare next demo session'), findsNothing);
    client.expired = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(
      find.text('Session ended without incident location'),
      findsOneWidget,
    );
    expect(
      client.calls.where((body) => body['action'] == 'prepare_next_session'),
      isEmpty,
    );
    await tester.scrollUntilVisible(
      find.text('Prepare next demo session'),
      150,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prepare next demo session'));
    await tester.pumpAndSettle();
    expect(
      client.calls
          .where((body) => body['action'] == 'prepare_next_session')
          .single,
      {'action': 'prepare_next_session', 'runId': _run},
    );
  });

  testWidgets(
    'expired unanswered demo offers explicit next session without closing the old emergency',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _DashboardClient()
            ..monitoring = 'triggered'
            ..exhausted = true;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Prepare next demo session'),
        findsNothing,
      ); // Not expired.
      client.exhausted = false;
      client.expired = true;
      client.response = 'preparing';
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        find.text('Prepare next demo session'),
        findsNothing,
      ); // Assigned/acknowledged remains protected.
      client.exhausted = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        find.text('Session ended without Hospital acceptance'),
        findsOneWidget,
      );
      expect(find.text('Active emergency'), findsOneWidget);
      expect(
        find.text(
          'No hospital has accepted this incident. Hospital response is unconfirmed.',
        ),
        findsOneWidget,
      );
      expect(
        client.calls.where((body) => body['action'] == 'prepare_next_session'),
        isEmpty,
      );
      await tester.scrollUntilVisible(
        find.text('Prepare next demo session'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Prepare next demo session'));
      await tester.pumpAndSettle();
      expect(
        client.calls
            .where((body) => body['action'] == 'prepare_next_session')
            .single,
        {'action': 'prepare_next_session', 'runId': _run},
      );
      expect(find.text('Start monitoring'), findsNothing);
    },
  );

  testWidgets(
    'readable hospital inbox hides references and saves selected response with the same Maps pin',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = _Harness(AccountRole.hospital),
          client = _ReadableHospitalClient(AccountRole.hospital);
      addTearDown(h.dispose);
      const channel = MethodChannel('efrps/demo_patient_location');
      final maps = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        maps.add(call);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hospital dashboard'), findsOneWidget);
      expect(find.text('2 emergencies shown'), findsOneWidget);
      expect(find.textContaining('Incident:'), findsNothing);
      expect(find.text('Manage hospital registrations'), findsNothing);
      await tester.ensureVisible(find.text('Open emergency').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open emergency').last);
      await tester.pumpAndSettle();
      expect(client.calls.last, {'action': 'view_case', 'runId': 'c' * 32});
      await tester.scrollUntilVisible(
        find.text('Acknowledge emergency'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Acknowledge emergency'), findsOneWidget);
      expect(find.textContaining('Incident:'), findsNothing);
      client.responsePending = Completer<void>();
      await tester.ensureVisible(find.text('Acknowledge incident'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Acknowledge incident'));
      await tester.pump();
      expect(
        find.text('Acknowledged'),
        findsNothing,
      ); // No optimistic saved status.
      expect(find.text('Acknowledge incident'), findsNothing);
      client.responsePending!.complete();
      client.responsePending = null;
      await tester.pumpAndSettle();
      expect(find.text('Acknowledged'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Save Preparing Response'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Preparing Response'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Preparing Response'),
        -150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Preparing Response'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Record Ambulance Dispatched'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record Ambulance Dispatched'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Ambulance Dispatched'),
        -150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Ambulance Dispatched'), findsOneWidget);
      expect(find.text('Acknowledge emergency'), findsNothing);
      for (final action in ['acknowledge', 'prepare', 'ambulance_dispatched']) {
        expect(client.calls.where((body) => body['action'] == action).single, {
          'action': action,
          'runId': 'c' * 32,
        });
      }
      await tester.scrollUntilVisible(
        find.text('Open patient location in Maps'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open patient location in Maps'));
      await tester.pumpAndSettle();
      expect(maps.single.method, 'openIncidentLocation');
      expect(maps.single.arguments, {'latitude': 33.71, 'longitude': 73.05});
      await tester.scrollUntilVisible(
        find.text('Case details'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Case details'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Incident: ${'c' * 64}').last);
      expect(
        find.text(
          'Hospital-reported Ambulance Dispatched at 2026-11-12T10:02:00Z',
        ),
        findsOneWidget,
      );
      expect(client.calls.every((body) => !body.containsKey('actor')), true);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Admin registration returns to the filtered requests list', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final h = _Harness(AccountRole.admin);
    final transport = _AccessTransport(
      _ReadableHospitalClient(AccountRole.admin),
    );
    addTearDown(h.dispose);
    await tester.pumpWidget(
      PresentationDemoApp(
        scope: h.scope,
        hospitalSession: DemoAccountSession.borrow(h.scope),
        hospitalTransport: transport,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hospital / Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Registration approvals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approved'));
    await tester.pumpAndSettle();

    for (final useSystemBack in [false, true]) {
      final openForm = find.widgetWithText(FilledButton, 'Register a hospital');
      await tester.ensureVisible(openForm);
      await tester.pumpAndSettle();
      await tester.tap(openForm);
      await tester.pumpAndSettle();
      final back = find.text('‹  Back to hospital directory');
      expect(back, findsOneWidget);
      if (useSystemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(back);
      }
      await tester.pumpAndSettle();
      expect(find.text('Hospital requests'), findsOneWidget);
      expect(find.text('Already Approved'), findsOneWidget);
      expect(back, findsNothing);
    }

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Registration approvals'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Choose a workspace'), findsOneWidget);
    expect(
      transport.client.calls.any((body) => body['action'] == 'register'),
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'readable admin puts pending approvals first and clears stale cards after failed reload',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.admin),
          client = _ReadableHospitalClient(AccountRole.admin);
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Admin dashboard'), findsOneWidget);
      expect(find.text('Registration approvals'), findsOneWidget);
      await tester.tap(find.text('Manage hospital registrations'));
      await tester.pumpAndSettle();
      expect(find.text('Pending (1)'), findsOneWidget);
      expect(find.textContaining('Hospital ID:'), findsNothing);
      expect(find.text('Needs Approval'), findsOneWidget);
      expect(
        find.text('Already Approved'),
        findsNothing,
      ); // Approved row follows the pending group.
      await tester.tap(find.text('Open request'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Approve'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Pending (0)'),
        -150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Pending (0)'), findsOneWidget);
      await tester.tap(find.text('Approved'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Needs Approval'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      final reviewed = find
          .ancestor(
            of: find.text('Needs Approval'),
            matching: find.byType(Card),
          )
          .first;
      expect(
        find.descendant(
          of: reviewed,
          matching: find.text('Approved and active'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: reviewed,
          matching: find.text('Registration details'),
        ),
      );
      await tester.pumpAndSettle();
      final deactivate = find.descendant(
        of: reviewed,
        matching: find.text('Deactivate'),
      );
      await tester.ensureVisible(deactivate);
      await tester.pumpAndSettle();
      await tester.tap(deactivate);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: reviewed,
          matching: find.text('Approved and inactive'),
        ),
        findsOneWidget,
      );
      expect(client.calls.where((body) => body['action'] == 'review').single, {
        'action': 'review',
        'hospital': 'hreg-pending',
        'value': 'approved',
      });
      expect(
        client.calls
            .where((body) => body['action'] == 'availability')
            .single['value'],
        'inactive',
      );
      client.directoryFail = true;
      await tester.scrollUntilVisible(
        find.text('Reload registrations'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reload registrations'));
      await tester.pumpAndSettle();
      expect(find.text('Needs Approval'), findsNothing);
      expect(find.text('Already Approved'), findsNothing);
      expect(
        find.text('Directory request failed. Reload and try again.'),
        findsOneWidget,
      );
      expect(client.calls.every((body) => !body.containsKey('actor')), true);
    },
  );

  testWidgets(
    'caretaker dashboard roster shows names and exact selectors without mutations and removes revoked rows',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _LinkedPatientsClient();
      addTearDown(h.dispose);
      (String, String)? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AccountLinksPage(
                scope: DemoAccountSession.borrow(h.scope),
                client: client,
                dashboard: true,
                onOpenPatient: (patient, link) => selected = (patient, link),
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Linked patients'), findsOneWidget);
      expect(find.text('Current Patient'), findsOneWidget);
      expect(find.text('Patient-approved link'), findsOneWidget);
      expect(find.text('Last wearable activity'), findsNothing);
      expect(find.text('Fall risk estimate'), findsNothing);
      expect(find.text('7-day activity and risk history'), findsNothing);
      expect(find.textContaining('Patient UID:'), findsNothing);
      expect(find.text('Accept link'), findsNothing);
      await tester.tap(find.text('Current Patient'));
      expect(selected, (
        'patient-target',
        'rel_${_AccountLinkClient.requestId}',
      ));
      final pending = Completer<HospitalAccessReply>();
      client.pending = pending;
      await tester.pump(const Duration(seconds: 15));
      expect(find.text('Current Patient'), findsOneWidget);
      client.visible = false;
      pending.complete(client.reply());
      client.pending = null;
      await tester.pumpAndSettle();
      expect(find.text('Current Patient'), findsNothing);
      expect(find.text('No active linked Patients.'), findsOneWidget);
      client.visible = true;
      client.foreignLinked = true;
      await tester.tap(find.text('Refresh linked Patients'));
      await tester.pumpAndSettle();
      expect(find.text('Current Patient'), findsNothing);
      expect(
        find.textContaining('Linked Patients are unavailable.'),
        findsOneWidget,
      );
      expect(client.calls.every((body) => body['action'] == 'overview'), true);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'caretaker opens a scoped summary with activity, risk and emergency history',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (final matching in [true, false]) {
        final h = _Harness(AccountRole.caretaker),
            client = _LinkedHistoryClient();
        await tester.pumpWidget(
          MaterialApp(
            home: AccountLinksPage(
              key: ValueKey(matching),
              scope: DemoAccountSession.borrow(h.scope),
              client: client,
              initialPatientUid: 'patient-target',
              initialLinkId: matching
                  ? 'rel_${_AccountLinkClient.requestId}'
                  : 'rel-stale',
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final reads = client.calls.where(
          (body) => body['action'] == 'patient_recent',
        );
        final riskReads = client.calls.where(
          (body) => body['action'] == 'patient_activity_risk',
        );
        expect(reads, isEmpty);
        if (matching) {
          expect(riskReads.single, {
            'action': 'patient_activity_risk',
            'patientUid': 'patient-target',
            'linkId': 'rel_${_AccountLinkClient.requestId}',
          });
          expect(client.calls.first, {'action': 'overview'});
          expect(find.text('Current Patient'), findsOneWidget);
          expect(find.text('Last wearable activity'), findsOneWidget);
          expect(find.text('80/100 · High'), findsOneWidget);
          final history = find.text('7-day activity and risk history');
          await tester.ensureVisible(history);
          await tester.pumpAndSettle();
          await tester.tap(history);
          await tester.pumpAndSettle();
          expect(find.text('2026-11-20'), findsOneWidget);
          final emergencies = find.text('Recent emergencies');
          await tester.scrollUntilVisible(emergencies, 150);
          await tester.pumpAndSettle();
          await tester.tap(emergencies);
          await tester.pumpAndSettle();
          expect(reads.single, {
            'action': 'patient_recent',
            'patientUid': 'patient-target',
            'linkId': 'rel_${_AccountLinkClient.requestId}',
          });
          await tester.ensureVisible(find.text('Open saved emergency'));
          await tester.tap(find.text('Open saved emergency'));
          await tester.pumpAndSettle();
          expect(
            find.text('Assigned hospital: Selected History Hospital'),
            findsOneWidget,
          );
          await tester.tap(find.byTooltip('Back to recent emergencies'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Close Patient history'));
          await tester.pumpAndSettle();
          expect(find.text('Current Patient'), findsOneWidget);
          expect(find.text('Fall risk estimate'), findsOneWidget);
          expect(
            reads.length,
            2,
          ); // The list refreshes once on Back, then closes.
          client.visible = false;
          await tester.pump(const Duration(seconds: 15));
          await tester.pumpAndSettle();
          expect(find.text('Fall risk estimate'), findsNothing);
          expect(
            find.text('This Patient’s linked details are unavailable.'),
            findsOneWidget,
          );
        } else {
          expect(riskReads, isEmpty);
          expect(find.text('Saved emergency'), findsNothing);
          expect(find.text('Fall risk estimate'), findsNothing);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await h.dispose();
      }
    },
  );

  testWidgets(
    'inactive saved preparation renews exact run and waits for fresh BLE worker',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _InactivePreparationClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Prepare monitoring session'));
      await tester.tap(find.text('Prepare monitoring session'));
      await tester.pumpAndSettle();
      expect(find.text('Previous session worker inactive'), findsOneWidget);
      expect(find.text('Prepare next demo session'), findsOneWidget);
      expect(find.text('Start monitoring'), findsNothing);
      final count = client.calls.length;
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();
      expect(
        client.calls.length,
        count,
      ); // No endless stale-worker polling or auto-renewal.
      client.nextPending = Completer<HospitalAccessReply>();
      await tester.ensureVisible(find.text('Prepare next demo session'));
      await tester.tap(find.text('Prepare next demo session'));
      await tester.pump();
      expect(
        client.calls.where((c) => c['action'] == 'prepare_next_session').single,
        {'action': 'prepare_next_session', 'runId': _run},
      );
      expect(find.text('Prepare next demo session'), findsNothing);
      expect(find.text('Start monitoring'), findsNothing);
      client.nextPending!.complete(client.preparationReply());
      await tester.pumpAndSettle();
      expect(find.text('Waiting for session worker'), findsOneWidget);
      client.workerReady = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Worker delivery: fake'), findsOneWidget);
      expect(find.textContaining('BLE sensor'), findsOneWidget);
      expect(find.text('Start monitoring'), findsOneWidget);
      expect(find.text('Prepare next demo session'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'inactive saved preparation respects renewal refusal and clears on sign out',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _InactivePreparationClient()..rejectNext = true;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Prepare monitoring session'));
      await tester.tap(find.text('Prepare monitoring session'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Prepare next demo session'));
      await tester.tap(find.text('Prepare next demo session'));
      await tester.pumpAndSettle();
      expect(find.text('Start monitoring'), findsNothing);
      final count = client.calls.length;
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(client.calls.length, count);
      await tester.ensureVisible(find.text('Check session preparation'));
      await tester.tap(find.text('Check session preparation'));
      await tester.pumpAndSettle();
      expect(find.text('Prepare next demo session'), findsOneWidget);
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      expect(find.text('Prepare next demo session'), findsNothing);
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'patient dashboard status is prominent and identifiers stay in Details',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final h = _Harness(AccountRole.patient, enableProfileTools: true),
          client = _DashboardClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Patient dashboard'), findsOneWidget);
      expect(find.text('Monitoring ready'), findsOneWidget);
      expect(find.text('Active emergency'), findsNothing);
      final callsBeforeEdit = client.calls.length;
      await tester.tap(find.text('Edit profile'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Updated Patient');
      await tester.tap(find.text('Save profile'));
      await tester.pumpAndSettle();
      expect(find.text('Updated Patient'), findsOneWidget);
      expect(find.text('Monitoring ready'), findsOneWidget);
      expect(client.calls.length, callsBeforeEdit);
      client.locationAvailable = false;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Location unavailable'), findsOneWidget);
      expect(
        find.textContaining('Hospitals wait for a current location'),
        findsOneWidget,
      );
      client.locationAvailable = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.textContaining('Session run:'), findsNothing);
      expect(find.textContaining('Patient UID:'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Details'),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Session run: $_run'),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Patient UID: $_uid'), findsOneWidget);
      expect(find.text('Caretaker UID: linked-caretaker'), findsOneWidget);
      expect(find.text('Session run: $_run'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      expect(find.textContaining('Session run:'), findsNothing);
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'patient dashboard emergency keeps latest response during refresh and clears on denial',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _DashboardClient()..monitoring = 'triggered';
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Active emergency'), findsOneWidget);
      expect(find.text('Assigned hospital: City Hospital'), findsOneWidget);
      expect(
        find.text('Hospital reported: Ambulance Dispatched'),
        findsOneWidget,
      );
      expect(find.textContaining('2026-11-11T12:02:00Z'), findsNothing);
      expect(find.textContaining('Incident:'), findsNothing);
      client.viewPending = Completer<HospitalAccessReply>();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(
        find.text('Hospital reported: Ambulance Dispatched'),
        findsOneWidget,
      );
      client.response = 'preparing';
      client.viewPending!.complete(client.reply(session: false));
      client.viewPending = null;
      await tester.pumpAndSettle();
      expect(
        find.text('Hospital reported: Preparing Response'),
        findsOneWidget,
      );
      client.refuse = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Active emergency'), findsNothing);
      expect(find.text('Details'), findsNothing);
      expect(
        find.textContaining('Patient monitoring unavailable.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'patient dashboard offers next session from fresh expired status with exact run',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient), client = _DashboardClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Prepare next demo session'), findsNothing);
      client.expired = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Session ended'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Prepare next demo session'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Prepare next demo session'));
      await tester.pumpAndSettle();
      expect(
        client.calls
            .where((body) => body['action'] == 'prepare_next_session')
            .single,
        {'action': 'prepare_next_session', 'runId': _run},
      );
      expect(
        find.textContaining('Waiting for the session worker'),
        findsOneWidget,
      );
      expect(find.text('Start monitoring'), findsNothing);
    },
  );

  testWidgets(
    'recorded app session labels replay scripted response and fake delivery',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _RecordedSessionClient()..workerReady = true;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Recorded SisFall replay. Scripted Call for Help; hardware paused.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Worker delivery: fake'), findsOneWidget);
      expect(find.textContaining('Session run: $_run'), findsNothing);
      expect(find.textContaining('Linked caretaker:'), findsOneWidget);
      expect(
        client.calls.where((body) => body['action'] == 'prepare_session'),
        isEmpty,
      );
    },
  );

  testWidgets(
    'recorded app session rejects live or unknown source projection',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (final live in [true, false]) {
        await tester.pumpWidget(const SizedBox.shrink());
        final h = _Harness(AccountRole.patient),
            client = _RecordedSessionClient()
              ..workerReady = true
              ..wrongDelivery = live
              ..source = live ? 'recorded_sisfall' : 'unverified_sensor';
        addTearDown(h.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: AuthenticatedPatientMonitoringPage(
              scope: PatientMonitoringSession.borrow(h.scope),
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Patient monitoring unavailable.'),
          findsOneWidget,
        );
        expect(find.textContaining('Recorded SisFall replay.'), findsNothing);
        expect(find.text('Start monitoring'), findsNothing);
      }
    },
  );

  testWidgets(
    'patient reconnect bounds service retries then manual read restores saved session',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _ReconnectClient()..failStatus = 503;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Monitoring service unavailable.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Patient monitoring unavailable.'),
        findsNothing,
      );
      expect(find.textContaining('Linked caretaker:'), findsNothing);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      }
      expect(
        client.calls.where((body) => body['action'] == 'session').length,
        4,
      );
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();
      expect(
        client.calls.where((body) => body['action'] == 'session').length,
        4,
      );
      expect(
        find.textContaining('Use a status check after restoring'),
        findsOneWidget,
      );
      client.failStatus = null;
      client.workerReady = true;
      await tester.tap(find.text('Check patient monitoring access'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Linked caretaker:'), findsOneWidget);
      expect(
        find.textContaining('Monitoring service unavailable.'),
        findsNothing,
      );
      expect(
        client.calls.where(
          (body) => body['action'].toString().startsWith('prepare_'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'patient reconnect lost prepare response reads status without repeating mutation',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient), client = _ReconnectClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      client.losePreparationReply = true;
      await tester.tap(find.text('Prepare monitoring session'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Monitoring service unavailable.'),
        findsOneWidget,
      );
      expect(find.text('Start monitoring'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.textContaining('Linked caretaker:'), findsOneWidget);
      expect(find.textContaining('Worker delivery: fake'), findsOneWidget);
      expect(
        client.calls
            .where((body) => body['action'] == 'prepare_session')
            .length,
        1,
      );
      expect(
        client.calls
            .where((body) => body['action'] == 'preparation_status')
            .length,
        1,
      );
    },
  );

  testWidgets(
    'patient reconnect late session after signout cannot restore access',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _ReconnectClient()..failStatus = 503;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      client.failStatus = null;
      client.recoveryPending = Completer<HospitalAccessReply>();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await h.scope.authSession.signOut();
      client.recoveryPending!.complete(client.reply());
      await tester.pumpAndSettle();
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
      expect(find.textContaining('Linked caretaker:'), findsNothing);
      final count = client.calls.length;
      await tester.pump(const Duration(seconds: 12));
      expect(client.calls.length, count);
    },
  );

  testWidgets('patient reconnect never retries denied or unready authority', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (final status in [401, 403, 409]) {
      await tester.pumpWidget(const SizedBox.shrink());
      final h = _Harness(AccountRole.patient),
          client = _ReconnectClient()..failStatus = status;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Monitoring service unavailable.'),
        findsNothing,
      );
      if (status == 409) {
        expect(
          find.textContaining('Monitoring session is not ready.'),
          findsOneWidget,
        );
      }
      if (status == 401) {
        expect(
          find.textContaining('Patient sign-in could not be verified.'),
          findsOneWidget,
        );
      }
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();
      expect(
        client.calls.where((body) => body['action'] == 'session').length,
        1,
      );
      expect(find.text('Start monitoring'), findsNothing);
    }
  });

  testWidgets(
    'app session preparation waits for worker and suppresses repeated tap',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient), client = _PreparationClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      client.preparationPending = Completer<HospitalAccessReply>();
      await tester.tap(find.text('Prepare monitoring session'));
      await tester.pump();
      await tester.tap(find.text('Prepare monitoring session'));
      expect(
        client.calls
            .where((body) => body['action'] == 'prepare_session')
            .length,
        1,
      );
      expect(find.text('Start monitoring'), findsNothing);
      client.preparationPending!.complete(client.preparationReply());
      client.preparationPending = null;
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Waiting for the session worker'),
        findsOneWidget,
      );
      expect(find.text('Start monitoring'), findsNothing);
      client.workerReady = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Start monitoring'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Start monitoring'), findsOneWidget);
      expect(find.textContaining('Worker delivery: fake'), findsOneWidget);
      expect(find.textContaining('Monitoring ready.'), findsNothing);
      expect(
        client.calls
            .where((body) => body['action'] == 'prepare_session')
            .single,
        {'action': 'prepare_session'},
      );
      expect(
        client.calls
            .where((body) => body['action'] == 'preparation_status')
            .single,
        {'action': 'preparation_status'},
      );
    },
  );

  testWidgets(
    'app session preparation late reply after signout cannot load session',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient), client = _PreparationClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      client.preparationPending = Completer<HospitalAccessReply>();
      await tester.tap(find.text('Prepare monitoring session'));
      await tester.pump();
      await h.scope.authSession.signOut();
      client.workerReady = true;
      client.preparationPending!.complete(client.preparationReply());
      await tester.pumpAndSettle();
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
      expect(find.text('Start monitoring'), findsNothing);
      expect(
        client.calls.where((body) => body['action'] == 'session').length,
        1,
      );
    },
  );

  testWidgets('app session preparation denial never exposes start monitoring', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final h = _Harness(AccountRole.patient), client = _PreparationClient();
    addTearDown(h.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AuthenticatedPatientMonitoringPage(
          scope: PatientMonitoringSession.borrow(h.scope),
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    client.refuse = true;
    await tester.tap(find.text('Prepare monitoring session'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Preparation unavailable or not confirmed.'),
      findsOneWidget,
    );
    expect(find.text('Start monitoring'), findsNothing);
  });

  testWidgets(
    'caretaker name search shows duplicate names with emails and selects exact account',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient), client = _NameSearchClient();
      addTearDown(h.dispose);
      await _searchByName(tester, h, client);
      expect(find.text('Same Name'), findsNWidgets(2));
      expect(find.text('first@example.invalid'), findsOneWidget);
      expect(find.text('second@example.invalid'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Caretaker UID'), findsNothing);
      await _selectSearchEmail(tester, 'second@example.invalid');
      await tester.ensureVisible(find.text('Send link request'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send link request'));
      await tester.pumpAndSettle();
      expect(client.calls.where((body) => body['action'] == 'request').single, {
        'action': 'request',
        'caretakerUid': 'second-care',
        'directoryRevision': 'second-v1',
      });
      expect(
        find.textContaining('Waiting for this Caretaker to accept.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'caretaker name search changed query and signout discard late results',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (final signout in [false, true]) {
        final h = _Harness(AccountRole.patient), client = _NameSearchClient();
        addTearDown(h.dispose);
        await tester.pumpWidget(const SizedBox.shrink());
        await _searchByName(tester, h, client);
        await _selectSearchEmail(tester, 'first@example.invalid');
        await tester.enterText(find.byType(TextField), 'Other');
        await tester.pump();
        expect(find.text('first@example.invalid'), findsNothing);
        client.searchPending = Completer<HospitalAccessReply>();
        await tester.ensureVisible(find.text('Search Caretakers'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Search Caretakers'));
        await tester.pump();
        if (signout) {
          await h.scope.authSession.signOut();
        } else {
          await tester.enterText(find.byType(TextField), 'Changed');
        }
        client.searchPending!.complete(client.searchReply('Other'));
        await tester.pumpAndSettle();
        expect(find.text('first@example.invalid'), findsNothing);
        expect(find.text('second@example.invalid'), findsNothing);
        expect(
          client.calls.where((body) => body['action'] == 'request'),
          isEmpty,
        );
      }
    },
  );

  testWidgets(
    'caretaker name search stale selected entry requires reload and reselection',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _NameSearchClient()..staleRequest = true;
      addTearDown(h.dispose);
      await _searchByName(tester, h, client);
      await _selectSearchEmail(tester, 'first@example.invalid');
      await tester.ensureVisible(find.text('Send link request'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send link request'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Selected Caretaker:'), findsNothing);
      await tester.tap(find.text('Reload link status'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Send link request'),
            )
            .onPressed,
        null,
      );
      expect(
        client.calls.where((body) => body['action'] == 'request').length,
        1,
      );
    },
  );

  testWidgets(
    'caretaker publishes own name and email and can hide directory entry',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _AccountLinkClient(AccountRole.caretaker);
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AccountLinksPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: client,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publish name and email'));
      await tester.pumpAndSettle();
      expect(
        client.calls
            .where((body) => body['action'] == 'publish_directory')
            .single,
        {
          'action': 'publish_directory',
          'displayName': 'Fixture',
          'email': 'fixture@example.invalid',
        },
      );
      expect(
        find.text('Your name and account email are searchable by Patients.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Hide from Patient search'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden from Patient search.'), findsOneWidget);
    },
  );

  testWidgets(
    'linked Patient history opens selected incident and saved hospital response',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _LinkedHistoryClient();
      addTearDown(h.dispose);
      await _openLinkedHistory(tester, h, client);
      expect(find.text('Saved emergency'), findsOneWidget);
      expect(
        find.text('Assigned hospital: Selected History Hospital'),
        findsOneWidget,
      );
      expect(
        find.text('Dispatch reported (UTC): 2026-11-10T16:00:03.000000Z'),
        findsOneWidget,
      );
      expect(client.lastHistoryUid, _uid);
      expect(
        client.calls
            .where((body) => body['action'] == 'patient_history')
            .single,
        {
          'action': 'patient_history',
          'patientUid': 'patient-target',
          'linkId': 'rel_${_AccountLinkClient.requestId}',
          'fallDocumentId': _LinkedHistoryClient.historyFall,
        },
      );
      await tester.tap(find.byTooltip('Back to recent emergencies'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close Patient history'));
      await tester.pumpAndSettle();
      expect(find.text('Linked Patients'), findsOneWidget);
      expect(h.scope.authSession.currentIdentity?.uid, _uid);
      expect(
        client.calls.every(
          (body) => !body.containsKey('ownerUid') && !body.containsKey('actor'),
        ),
        true,
      );
    },
  );

  testWidgets(
    'linked Patient history refresh keeps details then clears a changed link reply',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker);
      addTearDown(h.dispose);
      for (final detail in [false, true]) {
        final client = _LinkedHistoryClient();
        await tester.pumpWidget(const SizedBox.shrink());
        await _openLinkedHistory(tester, h, client, detail: detail);
        client.historyPending = Completer<HospitalAccessReply>();
        await tester.pump(const Duration(seconds: 5));
        final visible = detail
            ? 'Assigned hospital: Selected History Hospital'
            : 'Open saved emergency';
        expect(find.text(visible), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        client.wrongHistoryLink = true;
        client.historyPending!.complete(client.historyReply(detail: detail));
        await tester.pumpAndSettle();
        expect(find.text(visible), findsNothing);
        expect(find.textContaining('Dispatch reported'), findsNothing);
        expect(
          find.textContaining('Patient history unavailable.'),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets(
    'linked Patient history late reply after signout cannot restore saved details',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _LinkedHistoryClient();
      addTearDown(h.dispose);
      await _openLinkedHistory(tester, h, client);
      client.historyPending = Completer<HospitalAccessReply>();
      await tester.pump(const Duration(seconds: 5));
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      client.historyPending!.complete(client.historyReply(detail: true));
      await tester.pumpAndSettle();
      expect(find.text('Saved emergency'), findsNothing);
      expect(find.textContaining('Dispatch reported'), findsNothing);
      expect(
        find.textContaining('Sign in to your Patient or Caretaker account'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'linked Patients appear on acceptance and disappear after unlink approval and restart',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _LinkedPatientsClient()
            ..visible = false
            ..accepted = false;
      addTearDown(h.dispose);
      Widget page() => MaterialApp(
        home: AccountLinksPage(
          scope: DemoAccountSession.borrow(h.scope),
          client: client,
          onClose: () {},
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.text('No active linked Patients.'), findsOneWidget);
      await tester.ensureVisible(find.text('Accept link'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accept link'));
      await tester.pumpAndSettle();
      expect(find.text('Linked Patient: Current Patient'), findsOneWidget);
      client.unlinkPending = true;
      client.linkedPhase = 'pending_unlink';
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(find.text('Unlink pending'), findsOneWidget);
      await tester.ensureVisible(find.text('Approve unlink'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve unlink'));
      await tester.pumpAndSettle();
      expect(find.text('Linked Patient: Current Patient'), findsNothing);
      expect(find.text('No active linked Patients.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.text('No active linked Patients.'), findsOneWidget);
    },
  );

  testWidgets(
    'linked Patients quiet refresh keeps rows then clears a foreign-owner reply',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _LinkedPatientsClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AccountLinksPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: client,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      client.pending = Completer<HospitalAccessReply>();
      await tester.pump(const Duration(seconds: 15));
      expect(find.text('Linked Patient: Current Patient'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      client.foreignLinked = true;
      client.pending!.complete(client.reply());
      await tester.pumpAndSettle();
      expect(find.text('Linked Patient: Current Patient'), findsNothing);
      expect(find.textContaining('Link action unavailable'), findsOneWidget);
      expect(client.calls.every((body) => body['action'] == 'overview'), true);
    },
  );

  testWidgets(
    'linked Patients late refresh after signout cannot restore the list',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _LinkedPatientsClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AccountLinksPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: client,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      client.pending = Completer<HospitalAccessReply>();
      await tester.pump(const Duration(seconds: 15));
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      client.pending!.complete(client.reply());
      await tester.pumpAndSettle();
      expect(find.text('Linked Patient: Current Patient'), findsNothing);
      expect(
        find.textContaining('Sign in to your Patient or Caretaker account'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'unlink Patient sends exact-link request and can reload free state',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient),
          client = _UnlinkClient(AccountRole.patient);
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AccountLinksPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: client,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request unlink'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Waiting for Caretaker unlink approval.'),
        findsOneWidget,
      );
      expect(find.text('Request unlink'), findsNothing);
      expect(
        client.calls.where((body) => body['action'] == 'request_unlink').single,
        {
          'action': 'request_unlink',
          'linkId': 'rel_${_AccountLinkClient.requestId}',
        },
      );
      client.phase = 'free';
      await tester.tap(find.text('Reload link status'));
      await tester.pumpAndSettle();
      expect(find.text('Link status: free'), findsOneWidget);
      expect(
        find.textContaining('Your saved emergencies remain available'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'unlink Caretaker decides exact addressed request and hides foreign rows',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker);
      addTearDown(h.dispose);
      for (final approve in [true, false]) {
        final client = _UnlinkClient(AccountRole.caretaker)
          ..unlinkPending = true;
        await tester.pumpWidget(
          MaterialApp(
            home: AccountLinksPage(
              key: ValueKey(approve),
              scope: DemoAccountSession.borrow(h.scope),
              client: client,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final label = approve ? 'Approve unlink' : 'Reject unlink';
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(
          client.calls
              .where(
                (body) =>
                    body['action'] ==
                    (approve ? 'approve_unlink' : 'reject_unlink'),
              )
              .single,
          {
            'action': approve ? 'approve_unlink' : 'reject_unlink',
            'requestId': _UnlinkClient.unlinkId,
          },
        );
        expect(find.text('No pending unlink requests.'), findsOneWidget);
        client.unlinkPending = true;
        client.foreignUnlink = true;
        await tester.ensureVisible(find.text('Reload link status'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reload link status'));
        await tester.pumpAndSettle();
        expect(find.text('Patient: Unlink Patient'), findsNothing);
        expect(find.text('Approve unlink'), findsNothing);
      }
    },
  );

  testWidgets(
    'unlink late approval reply after signout cannot restore details',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _UnlinkClient(AccountRole.caretaker)..unlinkPending = true;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AccountLinksPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: client,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      client.pending = Completer<HospitalAccessReply>();
      await tester.ensureVisible(find.text('Approve unlink'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve unlink'));
      await tester.pump();
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      client.pending!.complete(client.reply());
      await tester.pumpAndSettle();
      expect(find.text('Patient: Unlink Patient'), findsNothing);
      expect(find.text('Approve unlink'), findsNothing);
      expect(find.text('Link status saved.'), findsNothing);
    },
  );

  test(
    'link endpoint uses caller credential and rejects a Hospital role',
    () async {
      final credentials = _Credentials();
      final transport = _Transport();
      transport.response = {
        ...transport.response,
        'role': 'caretaker',
        'hospitalId': null,
        'result': {'patientState': null, 'requests': []},
      };
      final client = HttpHospitalAccessClient(
        credentials: credentials,
        transport: transport,
        accountLinks: true,
      );
      final reply = await client.request(
        uid: _uid,
        body: {'action': 'overview'},
      );
      expect(reply.context.role, AccountRole.caretaker);
      expect(transport.requests.single.url.path, '/v1/account-links');
      expect(credentials.credential.released, true);
      transport.response = {
        ...transport.response,
        'role': 'hospital',
        'hospitalId': _hospital,
      };
      await expectLater(
        client.request(uid: _uid, body: {'action': 'overview'}),
        throwsA(isA<HospitalAccessFailure>()),
      );
    },
  );

  testWidgets('account linking Patient requests and reopens accepted state', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final h = _Harness(AccountRole.patient),
        client = _AccountLinkClient(AccountRole.patient);
    addTearDown(h.dispose);
    Widget page() => MaterialApp(
      home: AccountLinksPage(
        scope: DemoAccountSession.borrow(h.scope),
        client: client,
        onClose: () {},
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Target');
    await tester.tap(find.text('Search Caretakers'));
    await tester.pumpAndSettle();
    await _selectSearchEmail(tester, 'target@example.invalid');
    await tester.ensureVisible(find.text('Send link request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send link request'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Waiting for this Caretaker to accept.'),
      findsOneWidget,
    );
    expect(client.calls.where((body) => body['action'] == 'request').single, {
      'action': 'request',
      'caretakerUid': 'caretaker-target',
      'directoryRevision': 'directory-version',
    });
    client.phase = 'linked';
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(
      find.text('Active link: rel_${_AccountLinkClient.requestId}'),
      findsOneWidget,
    );
    expect(find.text('Send link request'), findsNothing);
  });

  testWidgets('account linking Caretaker accepts only addressed rows', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final h = _Harness(AccountRole.caretaker),
        client = _AccountLinkClient(AccountRole.caretaker);
    addTearDown(h.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AccountLinksPage(
          scope: DemoAccountSession.borrow(h.scope),
          client: client,
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Accept link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accept link'));
    await tester.pumpAndSettle();
    expect(find.text('No pending Patient requests.'), findsOneWidget);
    expect(client.calls.where((body) => body['action'] == 'accept').single, {
      'action': 'accept',
      'requestId': _AccountLinkClient.requestId,
    });
    client.accepted = false;
    client.foreign = true;
    await tester.tap(find.text('Reload link status'));
    await tester.pumpAndSettle();
    expect(find.text('Accept link'), findsNothing);
    expect(find.text('Patient: Request Patient'), findsNothing);
    expect(find.textContaining('Link action unavailable'), findsOneWidget);
  });

  testWidgets(
    'account linking late accept after signout cannot restore Patient details',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.caretaker),
          client = _AccountLinkClient(AccountRole.caretaker);
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AccountLinksPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: client,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      client.pending = Completer<HospitalAccessReply>();
      await tester.tap(find.text('Accept link'));
      await tester.pump();
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      client.pending!.complete(client.reply());
      await tester.pumpAndSettle();
      expect(find.text('Patient: Request Patient'), findsNothing);
      expect(find.text('Link status saved.'), findsNothing);
      expect(
        find.textContaining('Sign in to your Patient or Caretaker account'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'patient family contact saves opts out and reopens without a current run',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _FamilyClient();
      addTearDown(h.dispose);
      await _openFamily(tester, h, client);
      await tester.enterText(find.byType(TextField), 'family@example.invalid');
      await tester.tap(find.byType(SwitchListTile));
      await tester.ensureVisible(find.text('Save family email'));
      await tester.tap(find.text('Save family email'));
      await tester.pumpAndSettle();
      expect(find.text('Family email saved. Alerts enabled.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await _openFamily(tester, h, client);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'family@example.invalid',
      );
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        true,
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.ensureVisible(find.text('Save family email'));
      await tester.tap(find.text('Save family email'));
      await tester.pumpAndSettle();
      expect(find.text('Family email saved. Alerts disabled.'), findsOneWidget);
      final saves = client.calls
          .where((body) => body['action'] == 'save_family_contact')
          .toList();
      expect(saves.last['revision'], 'saved-version');
      expect(
        saves.every(
          (body) => !body.containsKey('ownerUid') && !body.containsKey('runId'),
        ),
        true,
      );
      expect(find.text('Start monitoring'), findsNothing);
    },
  );

  testWidgets(
    'patient family contact late save after signout cannot restore email',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _FamilyClient();
      addTearDown(h.dispose);
      await _openFamily(tester, h, client);
      await tester.enterText(find.byType(TextField), 'family@example.invalid');
      client.savePending = Completer<HospitalAccessReply>();
      await tester.ensureVisible(find.text('Save family email'));
      await tester.tap(find.text('Save family email'));
      await tester.pump();
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      client.saved = {
        'email': 'family@example.invalid',
        'enabled': true,
        'revision': 'late-version',
      };
      client.savePending!.complete(client.contactReply());
      await tester.pumpAndSettle();
      expect(find.text('Family email saved. Alerts enabled.'), findsNothing);
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'patient family contact conflict requires reload before another save',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _FamilyClient();
      addTearDown(h.dispose);
      await _openFamily(tester, h, client);
      await tester.enterText(find.byType(TextField), 'family@example.invalid');
      client.invalidEmail = true;
      await tester.ensureVisible(find.text('Save family email'));
      await tester.tap(find.text('Save family email'));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter one valid family email address.'),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'family@example.invalid',
      );
      client.invalidEmail = false;
      client.conflict = true;
      await tester.ensureVisible(find.text('Save family email'));
      await tester.tap(find.text('Save family email'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Save not confirmed. Reload saved contact before trying again.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save family email'),
            )
            .onPressed,
        null,
      );
      client.saved = {
        'email': 'other-editor@example.invalid',
        'enabled': false,
        'revision': 'new-version',
      };
      await tester.ensureVisible(find.text('Reload saved contact'));
      await tester.tap(find.text('Reload saved contact'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'other-editor@example.invalid',
      );
      expect(
        client.calls
            .where((body) => body['action'] == 'save_family_contact')
            .length,
        2,
      );
    },
  );

  testWidgets(
    'Patient notification shade keeps the current page and system Back goes up one level',
    (tester) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _HistoryClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        PresentationDemoApp(
          scope: h.scope,
          patientSession: PatientMonitoringSession.borrow(h.scope),
          hospitalTransport: _AccessTransport(client),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Patient monitoring'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Recent emergencies'));
      await tester.pumpAndSettle();

      int sessionChecks() =>
          client.calls.where((body) => body['action'] == 'session').length;
      expect(sessionChecks(), 1);
      Future<void> toggleNotificationShade() async {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(find.text('Checking monitoring'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(sessionChecks(), 1);
      }

      await toggleNotificationShade();
      await tester.tap(find.text('Recent emergencies'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open saved emergency'));
      await tester.pumpAndSettle();
      await toggleNotificationShade();
      expect(find.text('Saved emergency'), findsOneWidget);

      await binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Open saved emergency'), findsOneWidget);
      await binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Patient dashboard'), findsOneWidget);
      expect(sessionChecks(), 2);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(sessionChecks(), 3);
      await binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Choose a workspace'), findsOneWidget);
    },
  );

  testWidgets(
    'patient history reopens saved dispatch after widget restart without a current run',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _HistoryClient();
      addTearDown(h.dispose);
      const channel = MethodChannel('efrps/demo_patient_location');
      final nativeCalls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        nativeCalls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      for (final restart in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: AuthenticatedPatientMonitoringPage(
              key: ValueKey(restart),
              scope: PatientMonitoringSession.borrow(h.scope),
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Recent emergencies'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Recent emergencies'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open saved emergency'));
        await tester.pumpAndSettle();
        expect(find.text('Saved emergency'), findsOneWidget);
        expect(
          find.text('Assigned hospital: Saved History Hospital'),
          findsOneWidget,
        );
        expect(
          find.text('Dispatch reported (UTC): 2026-11-10T12:00:03.000000Z'),
          findsOneWidget,
        );
        expect(find.text('Start monitoring'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      expect(
        client.calls.where((body) => body['action'] == 'read_history').length,
        2,
      );
      expect(
        client.calls.every(
          (body) => !body.containsKey('actor') && !body.containsKey('ownerUid'),
        ),
        true,
      );
      expect(nativeCalls, isEmpty);
    },
  );

  testWidgets(
    'patient history late response after signout cannot restore clinical details',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _HistoryClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Recent emergencies'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recent emergencies'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open saved emergency'));
      await tester.pumpAndSettle();
      client.historyPending = Completer<HospitalAccessReply>();
      await tester.pump(const Duration(seconds: 5));
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      client.historyPending!.complete(client.historyReply(detail: true));
      await tester.pumpAndSettle();
      expect(find.text('Saved emergency'), findsNothing);
      expect(find.textContaining('Dispatch reported'), findsNothing);
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
    },
  );

  testWidgets('patient history wrong-owner refresh clears the saved response', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final h = _Harness(AccountRole.patient);
    final client = _HistoryClient();
    addTearDown(h.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AuthenticatedPatientMonitoringPage(
          scope: PatientMonitoringSession.borrow(h.scope),
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Recent emergencies'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recent emergencies'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open saved emergency'));
    await tester.pumpAndSettle();
    client.wrongHistoryOwner = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('Patient history unavailable.'), findsOneWidget);
    expect(find.textContaining('Dispatch reported'), findsNothing);
  });
  testWidgets(
    'hospital signout preserves independent caretaker and patient sessions',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final hospital = _Harness(AccountRole.hospital);
      final caretaker = _Harness(AccountRole.caretaker);
      final patient = _Harness(AccountRole.patient);
      addTearDown(hospital.dispose);
      addTearDown(caretaker.dispose);
      addTearDown(patient.dispose);
      hospital.client.discovery = true;
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: DemoAccountSession.borrow(hospital.scope),
            client: hospital.client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Assigned emergencies'), findsOneWidget);
      await tester.tap(find.text('Sign out of Hospital/Admin'));
      await tester.pumpAndSettle();
      expect(hospital.scope.authSession.currentIdentity, null);
      expect(caretaker.scope.authSession.currentIdentity?.uid, _uid);
      expect(patient.scope.authSession.currentIdentity?.uid, _uid);
      expect(find.text('Assigned emergencies'), findsNothing);
      expect(
        find.text('Hospital / Admin login — existing accounts only'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'patient signout leaves the independent caretaker session signed in',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final patient = _Harness(AccountRole.patient);
      final caretaker = _Harness(AccountRole.caretaker);
      addTearDown(patient.dispose);
      addTearDown(caretaker.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(patient.scope),
            client: _PatientClient(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out of Patient'));
      await tester.pumpAndSettle();
      expect(patient.scope.authSession.currentIdentity, null);
      expect(caretaker.scope.authSession.currentIdentity?.uid, _uid);
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
    },
  );
  test(
    'patient bearer transport uses fixed endpoint and refuses a Hospital role',
    () async {
      final credentials = _Credentials();
      final transport = _Transport();
      transport.response['role'] = 'patient';
      transport.response['hospitalId'] = null;
      transport.response['result'] = {'runId': _run};
      final client = HttpHospitalAccessClient(
        credentials: credentials,
        transport: transport,
        patientMonitoring: true,
      );
      expect(
        (await client.request(
          uid: _uid,
          body: {'action': 'session'},
        )).context.role,
        AccountRole.patient,
      );
      expect(
        transport.requests.single.url.toString(),
        'http://127.0.0.1:18275/v1/patient-monitoring',
      );
      expect(credentials.credential.released, true);
      transport.response['role'] = 'hospital';
      transport.response['hospitalId'] = _hospital;
      await expectLater(
        client.request(uid: _uid, body: {'action': 'session'}),
        throwsA(isA<HospitalAccessFailure>()),
      );
    },
  );

  testWidgets(
    'patient sees exact caretaker link and native start is bound to account',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _PatientClient();
      addTearDown(h.dispose);
      const channel = MethodChannel('efrps/demo_patient_location');
      final native = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        native.add(call);
        return call.method == 'currentLocation'
            ? {'status': 'unavailable'}
            : null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Linked caretaker: Linked Caretaker'),
        findsOneWidget,
      );
      expect(
        client.calls.where((body) => body['action'] == 'view').first['runId'],
        _run,
      );
      expect(
        client.calls.every(
          (body) => !body.containsKey('actor') && !body.containsKey('ownerUid'),
        ),
        true,
      );
      final start = find.text('Start monitoring');
      await tester.ensureVisible(start);
      await tester.pumpAndSettle();
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(
        native
            .singleWhere((call) => call.method == 'startMonitoring')
            .arguments,
        {'runId': _run, 'ownerUid': _uid},
      );
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      expect(
        native.singleWhere((call) => call.method == 'stopMonitoring').arguments,
        {'ownerUid': _uid},
      );
      expect(find.textContaining('Linked caretaker:'), findsNothing);
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'revoked patient link clears details and late session cannot restore them',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.patient);
      final client = _PatientClient();
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedPatientMonitoringPage(
            scope: PatientMonitoringSession.borrow(h.scope),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Linked caretaker:'), findsOneWidget);
      client.deny = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Patient monitoring unavailable.'),
        findsOneWidget,
      );
      expect(find.textContaining('Linked caretaker:'), findsNothing);
      client.deny = false;
      client.pending = Completer<HospitalAccessReply>();
      await tester.tap(find.text('Check patient monitoring access'));
      await tester.pump();
      await h.scope.authSession.signOut();
      await tester.pumpAndSettle();
      client.pending!.complete(client.reply());
      await tester.pumpAndSettle();
      expect(find.textContaining('Linked caretaker:'), findsNothing);
      expect(
        find.text('Patient login — existing accounts only'),
        findsOneWidget,
      );
    },
  );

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
      transport.response['result'] = {
        'hospitalName': 'Bound City Hospital',
        'caseDiscovery': true,
      };
      expect(
        (await client.request(
          uid: _uid,
          body: {'action': 'session'},
        )).result['caseDiscovery'],
        true,
      );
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
            scope: DemoAccountSession.borrow(h.scope),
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
      expect(
        find.text('Signed-in hospital: Bound City Hospital'),
        findsNothing,
      );
      expect(
        find.textContaining('Hospital access unavailable.'),
        findsOneWidget,
      );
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
            scope: DemoAccountSession.borrow(h.scope),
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
            scope: DemoAccountSession.borrow(second.scope),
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
            scope: DemoAccountSession.borrow(h.scope),
            client: h.client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.text('Manage hospital registrations');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open request'));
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

  testWidgets(
    'hospital inbox opens selected run and denial removes protected cases',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.hospital);
      h.client.discovery = true;
      addTearDown(h.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: h.client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Assigned emergencies'), findsOneWidget);
      expect(find.text('Open emergency'), findsNWidgets(2));
      final second = find.text('Open emergency').last;
      await tester.ensureVisible(second);
      await tester.pumpAndSettle();
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(h.client.calls.last, {'action': 'view_case', 'runId': 'c' * 32});
      expect(find.textContaining('Incident:'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Case details'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Case details'));
      await tester.pumpAndSettle();
      expect(find.text('Incident: ${'c' * 64}'), findsWidgets);
      h.client.deny = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Hospital access unavailable.'),
        findsOneWidget,
      );
      expect(find.textContaining('Incident:'), findsNothing);
    },
  );

  testWidgets('all-run admin manages directory without any selected case', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final h = _Harness(AccountRole.admin);
    h.client.discovery = true;
    addTearDown(h.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AuthenticatedHospitalAdminPage(
          scope: DemoAccountSession.borrow(h.scope),
          client: h.client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage hospital registrations'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(h.client.calls.where((body) => body['action'] == 'review').single, {
      'action': 'review',
      'hospital': 'hreg-pending',
      'value': 'approved',
    });
    await h.scope.authSession.signOut();
    await tester.pumpAndSettle();
    expect(find.text('Pending Hospital'), findsNothing);
    expect(find.text('Emergency overview'), findsNothing);
  });

  testWidgets(
    'Admin account polls and notification shade keep Manage accounts open until access changes',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final h = _Harness(AccountRole.admin);
      h.client.discovery = true;
      addTearDown(h.dispose);
      final transport = _Transport();
      transport.response['result'] = {'accounts': []};
      await tester.pumpWidget(
        MaterialApp(
          home: AuthenticatedHospitalAdminPage(
            scope: DemoAccountSession.borrow(h.scope),
            client: h.client,
            transport: transport,
            onCreateAccount: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage accounts'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Patient A');
      await tester.pumpAndSettle();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Patient A'), findsOneWidget);

      for (var poll = 0; poll < 2; poll++) {
        await tester.pump(const Duration(seconds: 15));
        h.profiles.emitObservation(
          _uid,
          const AccountProfileObservation.present(
            profile: AccountProfile(
              uid: _uid,
              email: 'fixture@example.invalid',
              displayName: 'Fixture',
              role: AccountRole.admin,
              status: AccountStatus.active,
            ),
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Patient A'), findsOneWidget);
        expect(find.text('Emergency overview'), findsNothing);
      }
      expect(
        h.client.calls.where((body) => body['action'] == 'session'),
        hasLength(1),
      );

      h.profiles.emitObservation(
        _uid,
        const AccountProfileObservation.present(
          profile: AccountProfile(
            uid: _uid,
            email: 'fixture@example.invalid',
            displayName: 'Fixture',
            role: AccountRole.admin,
            status: AccountStatus.inactive,
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Patient A'), findsNothing);
      expect(find.text('Manage accounts'), findsNothing);
      expect(find.text('Account profile is not active.'), findsOneWidget);
    },
  );

  testWidgets('late inbox reply after signout cannot restore incident list', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final h = _Harness(AccountRole.hospital);
    h.client.discovery = true;
    h.client.casesPending = Completer<HospitalAccessReply>();
    addTearDown(h.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AuthenticatedHospitalAdminPage(
          scope: DemoAccountSession.borrow(h.scope),
          client: h.client,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(h.client.calls.any((body) => body['action'] == 'cases'), true);
    await h.scope.authSession.signOut();
    await tester.pumpAndSettle();
    h.client.casesPending!.complete(
      const HospitalAccessReply(
        context: HospitalAccessContext(
          uid: _uid,
          role: AccountRole.hospital,
          hospitalId: _hospital,
        ),
        result: {'limit': 20, 'cases': []},
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Assigned emergencies'), findsNothing);
    expect(
      find.text('Hospital / Admin login — existing accounts only'),
      findsOneWidget,
    );
  });
}
