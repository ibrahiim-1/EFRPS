import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/incidents/incident_models.dart';
import 'package:efrps_mobile/core/incidents/mock_incident_service.dart';
import 'package:efrps_mobile/features/hospital/data/hospital_response_status.dart';

void main() {
  group('MockIncidentService', () {
    late DateTime now;
    late int idCounter;
    late MockIncidentService service;

    const approved = HospitalAccount(
      hospitalId: 'hospital-approved',
      displayName: 'City General',
      isApproved: true,
    );
    const pending = HospitalAccount(
      hospitalId: 'hospital-pending',
      displayName: 'Pending Clinic',
      isApproved: false,
    );
    const otherApproved = HospitalAccount(
      hospitalId: 'hospital-other',
      displayName: 'Other Hospital',
      isApproved: true,
    );

    EmergencyIncident sampleIncident({
      String incidentId = 'incident-1',
      String hospitalId = 'hospital-approved',
      EmergencyIncidentReason reason = EmergencyIncidentReason.userRequested,
      NotificationDeliveryInfo delivery = NotificationDeliveryInfo.notRecorded,
    }) {
      return EmergencyIncident(
        incidentId: incidentId,
        patientId: 'patient-demo-1',
        patientDisplayName: 'Demo Patient',
        emergencyReason: reason,
        assignedHospitalId: hospitalId,
        recordedAt: DateTime.utc(2026, 9, 22, 8, 0),
        delivery: delivery,
        responseHistory: const [],
      );
    }

    MockIncidentService buildService() {
      idCounter = 0;
      return MockIncidentService(
        clock: () => now,
        idGenerator: (prefix) {
          idCounter += 1;
          return '$prefix-$idCounter';
        },
        hospitals: const [approved, pending, otherApproved],
      );
    }

    Matcher throwsCode(IncidentServiceErrorCode code) {
      return throwsA(
        isA<IncidentServiceException>().having((e) => e.code, 'code', code),
      );
    }

    setUp(() {
      now = DateTime.utc(2026, 9, 23, 10, 0);
      service = buildService();
      addTearDown(service.dispose);
    });

    test('approved assigned hospital can list and read incident details', () {
      service.seedAssignedIncident(sampleIncident());
      service.seedAssignedIncident(
        sampleIncident(
          incidentId: 'incident-2',
          hospitalId: 'hospital-other',
          reason: EmergencyIncidentReason.noResponse,
        ),
      );

      final listed = service.incidentsForHospital(
        actorHospitalId: 'hospital-approved',
      );
      expect(listed.map((i) => i.incidentId), ['incident-1']);
      expect(
        () => listed.add(sampleIncident(incidentId: 'x')),
        throwsUnsupportedError,
      );

      final details = service.incidentDetails(
        actorHospitalId: 'hospital-approved',
        incidentId: 'incident-1',
      );
      expect(details.emergencyReason, EmergencyIncidentReason.userRequested);
      expect(details.delivery.state, NotificationDeliveryState.unknown);
      expect(details.acknowledgement, isNull);
    });

    test('rejects unapproved, unassigned, wrong-hospital, and unknown ids', () {
      service.seedAssignedIncident(sampleIncident());

      expect(
        () => service.incidentsForHospital(actorHospitalId: 'hospital-pending'),
        throwsCode(IncidentServiceErrorCode.hospitalNotApproved),
      );
      expect(
        () => service.incidentsForHospital(actorHospitalId: 'missing'),
        throwsCode(IncidentServiceErrorCode.unknownHospital),
      );
      expect(
        () => service.incidentDetails(
          actorHospitalId: 'hospital-other',
          incidentId: 'incident-1',
        ),
        throwsCode(IncidentServiceErrorCode.notAssignedToHospital),
      );
      expect(
        () => service.incidentDetails(
          actorHospitalId: 'hospital-approved',
          incidentId: 'missing-incident',
        ),
        throwsCode(IncidentServiceErrorCode.unknownIncident),
      );
      expect(
        () => service.acknowledgeIncident(
          actorHospitalId: 'hospital-approved',
          actorAccountId: '  ',
          incidentId: 'incident-1',
        ),
        throwsCode(IncidentServiceErrorCode.unknownActor),
      );
    });

    test('acknowledgement is idempotent and keeps original actor/time', () {
      service.seedAssignedIncident(sampleIncident());

      final first = service.acknowledgeIncident(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-a',
        incidentId: 'incident-1',
      );
      expect(first.actorAccountId, 'staff-a');
      expect(first.recordedAt, now);

      now = now.add(const Duration(minutes: 5));
      final second = service.acknowledgeIncident(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-b',
        incidentId: 'incident-1',
      );
      expect(second.actorAccountId, 'staff-a');
      expect(second.recordedAt, DateTime.utc(2026, 9, 23, 10, 0));
      expect(
        identical(
          second,
          service
              .incidentDetails(
                actorHospitalId: 'hospital-approved',
                incidentId: 'incident-1',
              )
              .acknowledgement,
        ),
        isTrue,
      );
    });

    test('acknowledged response status uses acknowledgement operation', () {
      service.seedAssignedIncident(sampleIncident());

      final entry = service.addResponseUpdate(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-a',
        incidentId: 'incident-1',
        status: HospitalResponseStatus.acknowledged,
        operationId: 'op-ack-1',
        note: 'Received for review',
      );
      expect(entry.status, HospitalResponseStatus.acknowledged);

      final details = service.incidentDetails(
        actorHospitalId: 'hospital-approved',
        incidentId: 'incident-1',
      );
      expect(details.acknowledgement?.actorAccountId, 'staff-a');
      expect(details.acknowledgement?.recordedAt, now);
      expect(details.responseHistory, [entry]);

      now = now.add(const Duration(minutes: 2));
      final retry = service.addResponseUpdate(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-a',
        incidentId: 'incident-1',
        status: HospitalResponseStatus.acknowledged,
        operationId: 'op-ack-1',
        note: 'Received for review',
      );
      expect(identical(retry, entry), isTrue);

      final afterRetry = service.incidentDetails(
        actorHospitalId: 'hospital-approved',
        incidentId: 'incident-1',
      );
      expect(
        afterRetry.acknowledgement?.recordedAt,
        DateTime.utc(2026, 9, 23, 10, 0),
      );
      expect(afterRetry.acknowledgement?.actorAccountId, 'staff-a');
      expect(afterRetry.responseHistory.length, 1);
    });

    test('response history preserves actor time and appends new statuses', () {
      service.seedAssignedIncident(sampleIncident());
      service.acknowledgeIncident(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-a',
        incidentId: 'incident-1',
      );

      now = now.add(const Duration(minutes: 1));
      final preparing = service.addResponseUpdate(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-a',
        incidentId: 'incident-1',
        status: HospitalResponseStatus.preparingResponse,
        operationId: 'op-prep-1',
        note: 'Team assembling',
      );

      now = now.add(const Duration(minutes: 1));
      final dispatched = service.addResponseUpdate(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-b',
        incidentId: 'incident-1',
        status: HospitalResponseStatus.ambulanceDispatched,
        operationId: 'op-dispatch-1',
      );

      final history = service
          .incidentDetails(
            actorHospitalId: 'hospital-approved',
            incidentId: 'incident-1',
          )
          .responseHistory;
      expect(history.map((e) => e.status), [
        HospitalResponseStatus.preparingResponse,
        HospitalResponseStatus.ambulanceDispatched,
      ]);
      expect(preparing.recordedAt, DateTime.utc(2026, 9, 23, 10, 1));
      expect(dispatched.actorAccountId, 'staff-b');
      expect(dispatched.note, isNull);
    });

    test(
      'identical operation retry succeeds; conflicting reuse is rejected',
      () {
        service.seedAssignedIncident(sampleIncident());

        final first = service.addResponseUpdate(
          actorHospitalId: 'hospital-approved',
          actorAccountId: 'staff-a',
          incidentId: 'incident-1',
          status: HospitalResponseStatus.unableToRespond,
          operationId: 'op-1',
          note: 'Capacity full',
        );
        final retry = service.addResponseUpdate(
          actorHospitalId: 'hospital-approved',
          actorAccountId: 'staff-a',
          incidentId: 'incident-1',
          status: HospitalResponseStatus.unableToRespond,
          operationId: 'op-1',
          note: 'Capacity full',
        );
        expect(identical(first, retry), isTrue);

        expect(
          () => service.addResponseUpdate(
            actorHospitalId: 'hospital-approved',
            actorAccountId: 'staff-a',
            incidentId: 'incident-1',
            status: HospitalResponseStatus.preparingResponse,
            operationId: 'op-1',
            note: 'Capacity full',
          ),
          throwsCode(IncidentServiceErrorCode.conflictingOperation),
        );
        expect(
          service
              .incidentDetails(
                actorHospitalId: 'hospital-approved',
                incidentId: 'incident-1',
              )
              .responseHistory
              .length,
          1,
        );
      },
    );

    test(
      'emergency reason and delivery stay unchanged by hospital actions',
      () {
        final seeded = sampleIncident(
          delivery: const NotificationDeliveryInfo(
            state: NotificationDeliveryState.submittedUnconfirmed,
            detail: 'Submitted to delivery service',
          ),
        );
        service.seedAssignedIncident(seeded);

        service.acknowledgeIncident(
          actorHospitalId: 'hospital-approved',
          actorAccountId: 'staff-a',
          incidentId: 'incident-1',
        );
        service.addResponseUpdate(
          actorHospitalId: 'hospital-approved',
          actorAccountId: 'staff-a',
          incidentId: 'incident-1',
          status: HospitalResponseStatus.ambulanceDispatched,
          operationId: 'op-d',
          note: 'Unit recorded as dispatched in demo only',
        );

        final details = service.incidentDetails(
          actorHospitalId: 'hospital-approved',
          incidentId: 'incident-1',
        );
        expect(details.emergencyReason, EmergencyIncidentReason.userRequested);
        expect(
          details.delivery.state,
          NotificationDeliveryState.submittedUnconfirmed,
        );
        expect(details.delivery.detail, 'Submitted to delivery service');
      },
    );

    test('no acknowledgement prerequisite for later response statuses', () {
      service.seedAssignedIncident(sampleIncident());

      final entry = service.addResponseUpdate(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-a',
        incidentId: 'incident-1',
        status: HospitalResponseStatus.preparingResponse,
        operationId: 'op-prep-open',
      );
      expect(entry.status, HospitalResponseStatus.preparingResponse);
      expect(
        service
            .incidentDetails(
              actorHospitalId: 'hospital-approved',
              incidentId: 'incident-1',
            )
            .acknowledgement,
        isNull,
      );
    });

    test('query results are immutable snapshots', () {
      service.seedAssignedIncident(sampleIncident());
      final first = service.incidentDetails(
        actorHospitalId: 'hospital-approved',
        incidentId: 'incident-1',
      );
      service.acknowledgeIncident(
        actorHospitalId: 'hospital-approved',
        actorAccountId: 'staff-a',
        incidentId: 'incident-1',
      );
      final second = service.incidentDetails(
        actorHospitalId: 'hospital-approved',
        incidentId: 'incident-1',
      );

      expect(first.acknowledgement, isNull);
      expect(second.acknowledgement, isNotNull);
      expect(identical(first, second), isFalse);
      expect(
        () => second.responseHistory.add(
          HospitalResponseHistoryEntry(
            entryId: 'x',
            operationId: 'y',
            incidentId: 'incident-1',
            hospitalId: 'hospital-approved',
            actorAccountId: 'staff-a',
            status: HospitalResponseStatus.acknowledged,
            recordedAt: now,
          ),
        ),
        throwsUnsupportedError,
      );
    });
  });
}
