import 'dart:async';

import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_controller.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_errors.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_feature.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_models.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_observation.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_service.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/patient_records/records_access_models.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAlertService implements EmergencyAlertService {
  final _controller =
      StreamController<EmergencyAlertListObservation>.broadcast();
  int watchCount = 0;
  String? lastLinkId;

  void emit(EmergencyAlertListObservation obs) => _controller.add(obs);

  void emitError(Object error) => _controller.addError(error);

  Future<void> closeStream() async {
    await _controller.close();
  }

  @override
  Stream<EmergencyAlertListObservation> watchLatestAlerts({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String caretakerId,
    required String linkId,
    int limit = 20,
  }) {
    watchCount += 1;
    lastLinkId = linkId;
    return _controller.stream;
  }

  @override
  Future<EmergencyAlertDocumentObservation?> fetchAlertForCaretaker({
    required AuthenticatedIdentity identity,
    required String linkId,
    required String fallDocumentId,
  }) async {
    return null;
  }

  Future<void> dispose() async {
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}

AuthenticatedIdentity _identity(String uid) =>
    AuthenticatedIdentity(uid: uid, email: '$uid@example.com');

AuthenticatedRelationship _rel({
  String linkId = 'rel_1',
  String patientId = 'patient_1',
  String caretakerId = 'care_1',
}) {
  return AuthenticatedRelationship(
    linkId: linkId,
    patientId: patientId,
    caretakerId: caretakerId,
    status: RelationshipStatus.active,
    patientDisplayName: 'Patient',
    caretakerDisplayName: 'Care',
    sourceLinkRequestId: 'lr_1',
    establishedAt: DateTime.utc(2026, 1, 1),
    endedAt: null,
  );
}

RecordsAccessAuthorized _caretakerGrant({
  String uid = 'care_1',
  String patientId = 'patient_1',
  String linkId = 'rel_1',
}) {
  final identity = _identity(uid);
  return RecordsAccessAuthorized(
    RecordsAccessGrant(
      identity: identity,
      viewerRole: AccountRole.caretaker,
      patientId: patientId,
      patientDisplayName: 'Patient',
      relationship: _rel(
        linkId: linkId,
        patientId: patientId,
        caretakerId: uid,
      ),
    ),
  );
}

RecordsAccessAuthorized _patientSelfGrant() {
  final identity = _identity('patient_1');
  return RecordsAccessAuthorized(
    RecordsAccessGrant(
      identity: identity,
      viewerRole: AccountRole.patient,
      patientId: 'patient_1',
      patientDisplayName: 'Patient',
    ),
  );
}

EmergencyAlert _alert({String id = 'fall_1', String linkId = 'rel_1'}) {
  return EmergencyAlert(
    alertId: id,
    fallDocumentId: id,
    patientId: 'patient_1',
    caretakerId: 'care_1',
    linkId: linkId,
    resolutionStatus: FallConfirmationStatus.emergencyUserRequested,
    resolutionAction: FallConfirmationAction.callForHelp,
    clinicalResolvedAt: DateTime(2026, 3, 2, 10, 0, 5, 995),
    clinicalResolvedAtText: '2026-03-02T10:00:05.995000',
    createdAt: DateTime.utc(2026, 10, 15, 16),
    createdAtText: '2026-10-15T16:00:00.000000Z',
  );
}

EmergencyAlertListObservation _confirmed([EmergencyAlert? alert]) {
  return EmergencyAlertListObservation(
    alerts: alert == null ? const [] : [alert],
    isFromCache: false,
    hasPendingWrites: false,
  );
}

void main() {
  setUp(() {
    debugEmergencyAlertInboxEnabledOverride = true;
  });
  tearDown(() {
    debugEmergencyAlertInboxEnabledOverride = null;
  });

  test('feature-off bind creates no watches', () async {
    debugEmergencyAlertInboxEnabledOverride = false;
    final service = _FakeAlertService();
    addTearDown(service.dispose);
    final controller = EmergencyAlertController(service: service);
    addTearDown(controller.dispose);

    controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
    expect(service.watchCount, 0);
    expect(controller.confirmedAlerts, isEmpty);
  });

  test('cache after confirmed hides content and open actions', () async {
    final service = _FakeAlertService();
    addTearDown(service.dispose);
    final controller = EmergencyAlertController(service: service);
    addTearDown(controller.dispose);

    controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
    service.emit(_confirmed(_alert()));
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, EmergencyAlertViewPhase.populated);
    expect(controller.canOpenAlertDetail, isTrue);

    service.emit(
      EmergencyAlertListObservation(
        alerts: [_alert()],
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, EmergencyAlertViewPhase.loading);
    expect(controller.confirmedAlerts, isEmpty);
    expect(controller.canOpenAlertDetail, isFalse);
  });

  test(
    'confirmed content then access loading: late callbacks cannot restore',
    () async {
      final service = _FakeAlertService();
      addTearDown(service.dispose);
      final controller = EmergencyAlertController(service: service);
      addTearDown(controller.dispose);

      controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
      final token = controller.debugSubscriptionToken;
      service.emit(_confirmed(_alert()));
      await Future<void>.delayed(Duration.zero);
      expect(controller.confirmedAlerts, hasLength(1));

      controller.bind(
        accessGeneration: 1,
        accessState: const RecordsAccessLoading(),
      );
      expect(controller.phase, EmergencyAlertViewPhase.loading);
      expect(controller.confirmedAlerts, isEmpty);
      expect(controller.hasActiveSubscription, isFalse);

      // Controlled late callback (not a live Firestore delivery).
      controller.debugDeliverObservation(token, _confirmed(_alert()));
      expect(controller.confirmedAlerts, isEmpty);
      expect(controller.phase, EmergencyAlertViewPhase.loading);
    },
  );

  test(
    'confirmed content then access denied: late callbacks cannot restore',
    () async {
      final service = _FakeAlertService();
      addTearDown(service.dispose);
      final controller = EmergencyAlertController(service: service);
      addTearDown(controller.dispose);

      controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
      final token = controller.debugSubscriptionToken;
      service.emit(_confirmed(_alert()));
      await Future<void>.delayed(Duration.zero);

      controller.bind(
        accessGeneration: 2,
        accessState: const RecordsAccessDenied(
          RecordsAccessDenialReason.accessRevoked,
        ),
      );
      expect(controller.phase, EmergencyAlertViewPhase.denied);
      expect(controller.confirmedAlerts, isEmpty);
      expect(controller.hasActiveSubscription, isFalse);

      controller.debugDeliverObservation(token, _confirmed(_alert()));
      expect(controller.phase, EmergencyAlertViewPhase.denied);
      expect(controller.confirmedAlerts, isEmpty);
    },
  );

  test(
    'same-scope access recovery creates a fresh watch after subscription loss',
    () async {
      final service = _FakeAlertService();
      addTearDown(service.dispose);
      final controller = EmergencyAlertController(service: service);
      addTearDown(controller.dispose);

      controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
      expect(service.watchCount, 1);
      service.emit(_confirmed(_alert()));
      await Future<void>.delayed(Duration.zero);

      controller.bind(
        accessGeneration: 1,
        accessState: const RecordsAccessLoading(),
      );
      expect(controller.hasActiveSubscription, isFalse);

      // Same generation + scope after revalidated access → new subscription.
      controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
      expect(service.watchCount, 2);
      expect(controller.hasActiveSubscription, isTrue);
      expect(controller.phase, EmergencyAlertViewPhase.loading);
      expect(controller.confirmedAlerts, isEmpty);
    },
  );

  test(
    'terminal error leaves no active subscription; permission not cleared by late data',
    () async {
      final service = _FakeAlertService();
      addTearDown(service.dispose);
      final controller = EmergencyAlertController(service: service);
      addTearDown(controller.dispose);

      controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
      final token = controller.debugSubscriptionToken;
      service.emit(_confirmed(_alert()));
      await Future<void>.delayed(Duration.zero);

      controller.debugDeliverError(
        token,
        const EmergencyAlertException(
          EmergencyAlertFailureCode.permissionDenied,
          'denied',
        ),
      );
      expect(controller.phase, EmergencyAlertViewPhase.denied);
      expect(controller.hasActiveSubscription, isFalse);
      expect(controller.confirmedAlerts, isEmpty);

      // Late data from the rejected subscription must not clear denial.
      controller.debugDeliverObservation(token, _confirmed(_alert()));
      expect(controller.phase, EmergencyAlertViewPhase.denied);
      expect(controller.confirmedAlerts, isEmpty);

      // sameScope must not skip rebind while subscription is inactive.
      controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
      expect(service.watchCount, 2);
      expect(controller.hasActiveSubscription, isTrue);
    },
  );

  test('stream close leaves no falsely active subscription', () async {
    final service = _FakeAlertService();
    addTearDown(service.dispose);
    final controller = EmergencyAlertController(service: service);
    addTearDown(controller.dispose);

    controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
    final token = controller.debugSubscriptionToken;
    service.emit(_confirmed(_alert()));
    await Future<void>.delayed(Duration.zero);
    expect(controller.hasActiveSubscription, isTrue);

    controller.debugDeliverDone(token);
    expect(controller.hasActiveSubscription, isFalse);
    expect(controller.phase, EmergencyAlertViewPhase.failed);
    expect(controller.confirmedAlerts, isEmpty);

    // Intentional retry creates a fresh watch (no auto-loop).
    final watchesBeforeRetry = service.watchCount;
    controller.retry();
    expect(service.watchCount, watchesBeforeRetry + 1);
    expect(controller.hasActiveSubscription, isTrue);
    expect(controller.phase, EmergencyAlertViewPhase.loading);
  });

  test('patient self-access is denied; malformed and denied phases', () async {
    final service = _FakeAlertService();
    addTearDown(service.dispose);
    final controller = EmergencyAlertController(service: service);
    addTearDown(controller.dispose);

    controller.bind(accessGeneration: 1, accessState: _patientSelfGrant());
    expect(controller.phase, EmergencyAlertViewPhase.denied);
    expect(service.watchCount, 0);

    controller.bind(accessGeneration: 2, accessState: _caretakerGrant());
    service.emit(
      EmergencyAlertListObservation(
        alerts: const [],
        isFromCache: false,
        hasPendingWrites: false,
        parseError: const EmergencyAlertException(
          EmergencyAlertFailureCode.malformedAlert,
          'bad',
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, EmergencyAlertViewPhase.malformed);
    expect(controller.confirmedAlerts, isEmpty);
  });

  test(
    'relink to new linkId clears and does not reuse old subscription',
    () async {
      final service = _FakeAlertService();
      addTearDown(service.dispose);
      final controller = EmergencyAlertController(service: service);
      addTearDown(controller.dispose);

      controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
      service.emit(_confirmed(_alert()));
      await Future<void>.delayed(Duration.zero);
      expect(controller.confirmedAlerts, hasLength(1));

      controller.bind(
        accessGeneration: 2,
        accessState: _caretakerGrant(linkId: 'rel_2'),
      );
      expect(service.lastLinkId, 'rel_2');
      expect(controller.phase, EmergencyAlertViewPhase.loading);
      expect(controller.confirmedAlerts, isEmpty);
      expect(controller.boundLinkId, 'rel_2');
    },
  );

  test('stale generation callbacks are ignored after clear', () async {
    final service = _FakeAlertService();
    addTearDown(service.dispose);
    final controller = EmergencyAlertController(service: service);
    addTearDown(controller.dispose);

    controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
    final token = controller.debugSubscriptionToken;
    controller.clear();
    controller.debugDeliverObservation(token, _confirmed(_alert()));
    expect(controller.confirmedAlerts, isEmpty);
  });

  test('confirmed empty is distinct from malformed', () async {
    final service = _FakeAlertService();
    addTearDown(service.dispose);
    final controller = EmergencyAlertController(service: service);
    addTearDown(controller.dispose);

    controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
    service.emit(_confirmed());
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, EmergencyAlertViewPhase.confirmedEmpty);
  });

  test('retry does not run for permission denial', () async {
    final service = _FakeAlertService();
    addTearDown(service.dispose);
    final controller = EmergencyAlertController(service: service);
    addTearDown(controller.dispose);

    controller.bind(accessGeneration: 1, accessState: _caretakerGrant());
    final token = controller.debugSubscriptionToken;
    controller.debugDeliverError(
      token,
      const EmergencyAlertException(
        EmergencyAlertFailureCode.permissionDenied,
        'denied',
      ),
    );
    final watches = service.watchCount;
    controller.retry();
    expect(service.watchCount, watches);
    expect(controller.phase, EmergencyAlertViewPhase.denied);
  });
}
