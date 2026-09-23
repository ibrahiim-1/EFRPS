import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/hospital_registration/hospital_registration_models.dart';
import 'package:efrps_mobile/core/hospital_registration/mock_hospital_registration_service.dart';
import 'package:efrps_mobile/core/incidents/demo_hospital_incidents.dart';
import 'package:efrps_mobile/core/incidents/mock_incident_service.dart';

void main() {
  group('MockHospitalRegistrationService', () {
    late DateTime now;
    late int idCounter;
    late MockHospitalRegistrationService service;

    const adminId = 'demo-admin-sara';
    const otherAdminId = 'demo-admin-imran';

    MockHospitalRegistrationService buildService({
      Iterable<String> admins = const [adminId, otherAdminId],
    }) {
      idCounter = 0;
      return MockHospitalRegistrationService(
        clock: () => now,
        idGenerator: (prefix) {
          idCounter += 1;
          return '$prefix-$idCounter';
        },
        knownAdminIds: admins,
      );
    }

    Matcher throwsCode(HospitalRegistrationServiceErrorCode code) {
      return throwsA(
        isA<HospitalRegistrationServiceException>().having(
          (error) => error.code,
          'code',
          code,
        ),
      );
    }

    HospitalRegistrationRequest submit({
      String operationId = 'submit-1',
      String hospitalName = 'City General Hospital',
      String email = 'registration@citygeneral.example',
      String contact = '+92 300 1234567',
      String address = '14 Demo Road, Lahore',
    }) {
      return service.submitRegistrationRequest(
        operationId: operationId,
        hospitalName: hospitalName,
        officialEmail: email,
        contactNumber: contact,
        address: address,
      );
    }

    setUp(() {
      now = DateTime.utc(2026, 9, 23, 11, 0);
      service = buildService();
      addTearDown(service.dispose);
    });

    test('submission preserves original fields and starts pending', () {
      final request = submit();

      expect(request.requestId, 'hreq-1-1');
      expect(request.submissionOperationId, 'submit-1');
      expect(request.status, HospitalRegistrationStatus.pending);
      expect(request.submittedAt, now);
      expect(request.details.hospitalName, 'City General Hospital');
      expect(request.details.officialEmail, 'registration@citygeneral.example');
      expect(request.details.contactNumber, '+92 300 1234567');
      expect(request.details.address, '14 Demo Road, Lahore');
      expect(request.decision, isNull);
      expect(request.decidingAdminId, isNull);
      expect(request.decidedAt, isNull);
      expect(request.reviewNote, isNull);
    });

    test(
      'pending, approved, and rejected filters return matching requests',
      () {
        final pending = submit(operationId: 'submit-pending');
        final approved = submit(
          operationId: 'submit-approved',
          hospitalName: 'Approved Clinic',
          email: 'approved@clinic.example',
        );
        final rejected = submit(
          operationId: 'submit-rejected',
          hospitalName: 'Rejected Clinic',
          email: 'rejected@clinic.example',
        );

        service.approveRequest(
          actorAdminId: adminId,
          requestId: approved.requestId,
          operationId: 'decide-approved',
          reviewNote: 'Checks complete.',
        );
        service.rejectRequest(
          actorAdminId: adminId,
          requestId: rejected.requestId,
          operationId: 'decide-rejected',
          reviewNote: 'Incomplete documentation.',
        );

        final pendingList = service.requestsForAdmin(
          actorAdminId: adminId,
          status: HospitalRegistrationStatus.pending,
        );
        final approvedList = service.requestsForAdmin(
          actorAdminId: adminId,
          status: HospitalRegistrationStatus.approved,
        );
        final rejectedList = service.requestsForAdmin(
          actorAdminId: adminId,
          status: HospitalRegistrationStatus.rejected,
        );

        expect(pendingList.map((item) => item.requestId), [pending.requestId]);
        expect(approvedList.map((item) => item.requestId), [
          approved.requestId,
        ]);
        expect(rejectedList.map((item) => item.requestId), [
          rejected.requestId,
        ]);
        expect(approvedList.single.status, HospitalRegistrationStatus.approved);
        expect(rejectedList.single.status, HospitalRegistrationStatus.rejected);
      },
    );

    test('unknown or non-admin actors cannot list, inspect, or decide', () {
      final request = submit();

      expect(
        () => service.requestsForAdmin(actorAdminId: 'not-an-admin'),
        throwsCode(HospitalRegistrationServiceErrorCode.unknownAdmin),
      );
      expect(
        () => service.requestDetails(
          actorAdminId: 'not-an-admin',
          requestId: request.requestId,
        ),
        throwsCode(HospitalRegistrationServiceErrorCode.unknownAdmin),
      );
      expect(
        () => service.approveRequest(
          actorAdminId: 'not-an-admin',
          requestId: request.requestId,
          operationId: 'decide-1',
        ),
        throwsCode(HospitalRegistrationServiceErrorCode.unknownAdmin),
      );
      expect(
        () => service.rejectRequest(
          actorAdminId: '',
          requestId: request.requestId,
          operationId: 'decide-2',
        ),
        throwsCode(HospitalRegistrationServiceErrorCode.unknownAdmin),
      );
      expect(service.isKnownAdmin(adminId), isTrue);
      expect(service.isKnownAdmin('not-an-admin'), isFalse);
    });

    test('approval and rejection record actor, time, and note', () {
      final toApprove = submit(operationId: 'submit-a');
      now = DateTime.utc(2026, 9, 23, 11, 30);
      final approved = service.approveRequest(
        actorAdminId: adminId,
        requestId: toApprove.requestId,
        operationId: 'decide-a',
        reviewNote: '  Licence verified.  ',
      );

      expect(approved.status, HospitalRegistrationStatus.approved);
      expect(approved.decidingAdminId, adminId);
      expect(approved.decidedAt, DateTime.utc(2026, 9, 23, 11, 30));
      expect(approved.reviewNote, 'Licence verified.');
      expect(approved.details, toApprove.details);
      expect(approved.submittedAt, toApprove.submittedAt);

      final toReject = submit(
        operationId: 'submit-b',
        hospitalName: 'Other Hospital',
        email: 'other@hospital.example',
      );
      now = DateTime.utc(2026, 9, 23, 12, 0);
      final rejected = service.rejectRequest(
        actorAdminId: otherAdminId,
        requestId: toReject.requestId,
        operationId: 'decide-b',
        reviewNote: 'Unable to verify contact.',
      );

      expect(rejected.status, HospitalRegistrationStatus.rejected);
      expect(rejected.decidingAdminId, otherAdminId);
      expect(rejected.decidedAt, DateTime.utc(2026, 9, 23, 12, 0));
      expect(rejected.reviewNote, 'Unable to verify contact.');

      final details = service.requestDetails(
        actorAdminId: adminId,
        requestId: approved.requestId,
      );
      expect(details.status, HospitalRegistrationStatus.approved);
      expect(details.reviewNote, 'Licence verified.');
    });

    test('identical submission and decision retries are idempotent', () {
      final first = submit();
      final retry = submit();
      expect(identical(first, retry), isFalse);
      expect(retry.requestId, first.requestId);
      expect(retry.submittedAt, first.submittedAt);

      final approved = service.approveRequest(
        actorAdminId: adminId,
        requestId: first.requestId,
        operationId: 'decide-same',
        reviewNote: 'Approved after review.',
      );
      final decidedAt = approved.decidedAt!;
      now = DateTime.utc(2026, 9, 23, 15, 0);

      final approveRetry = service.approveRequest(
        actorAdminId: adminId,
        requestId: first.requestId,
        operationId: 'decide-same',
        reviewNote: 'Approved after review.',
      );
      expect(approveRetry.status, HospitalRegistrationStatus.approved);
      expect(approveRetry.decidingAdminId, adminId);
      expect(approveRetry.decidedAt, decidedAt);
      expect(approveRetry.reviewNote, 'Approved after review.');
      expect(identical(approveRetry.decision, approved.decision), isTrue);
    });

    test('conflicting submission and opposite decisions are rejected', () {
      submit();
      expect(
        () => submit(hospitalName: 'Different Name'),
        throwsCode(HospitalRegistrationServiceErrorCode.conflictingOperation),
      );

      final request = submit(
        operationId: 'submit-conflict',
        hospitalName: 'Conflict Hospital',
        email: 'conflict@hospital.example',
      );
      service.approveRequest(
        actorAdminId: adminId,
        requestId: request.requestId,
        operationId: 'decide-ok',
        reviewNote: 'OK',
      );

      expect(
        () => service.rejectRequest(
          actorAdminId: adminId,
          requestId: request.requestId,
          operationId: 'decide-flip',
          reviewNote: 'Changed mind',
        ),
        throwsCode(HospitalRegistrationServiceErrorCode.conflictingDecision),
      );
      expect(
        () => service.approveRequest(
          actorAdminId: adminId,
          requestId: request.requestId,
          operationId: 'decide-ok',
          reviewNote: 'Different note',
        ),
        throwsCode(HospitalRegistrationServiceErrorCode.conflictingOperation),
      );
      expect(
        () => service.approveRequest(
          actorAdminId: otherAdminId,
          requestId: request.requestId,
          operationId: 'decide-other-admin',
          reviewNote: 'OK',
        ),
        throwsCode(HospitalRegistrationServiceErrorCode.conflictingDecision),
      );
    });

    test('returned lists and requests are immutable snapshots', () {
      final request = submit();
      final listed = service.requestsForAdmin(actorAdminId: adminId);

      expect(() => listed.add(request), throwsUnsupportedError);

      service.approveRequest(
        actorAdminId: adminId,
        requestId: request.requestId,
        operationId: 'decide-immutable',
      );
      expect(request.status, HospitalRegistrationStatus.pending);
      expect(
        service
            .requestDetails(actorAdminId: adminId, requestId: request.requestId)
            .status,
        HospitalRegistrationStatus.approved,
      );
    });

    test(
      'form validation rules reject incomplete or malformed submissions',
      () {
        expect(
          () => submit(hospitalName: '  '),
          throwsCode(HospitalRegistrationServiceErrorCode.validationFailed),
        );
        expect(
          () => submit(email: 'not-an-email'),
          throwsCode(HospitalRegistrationServiceErrorCode.validationFailed),
        );
        expect(
          () => submit(contact: '12'),
          throwsCode(HospitalRegistrationServiceErrorCode.validationFailed),
        );
        expect(
          () => submit(address: ''),
          throwsCode(HospitalRegistrationServiceErrorCode.validationFailed),
        );
        expect(
          () => submit(operationId: '   '),
          throwsCode(HospitalRegistrationServiceErrorCode.validationFailed),
        );
      },
    );

    test('registration decisions do not create incident hospital accounts '
        'or change Riverside incident state', () {
      final incidents = MockIncidentService(
        hospitals: const [kDemoIncidentHospital],
        seededIncidents: kDemoSeededIncidents,
      );
      addTearDown(incidents.dispose);

      final before = incidents.incidentsForHospital(
        actorHospitalId: kDemoIncidentHospital.hospitalId,
      );
      expect(before, hasLength(2));
      expect(
        incidents.isKnownHospital(kDemoIncidentHospital.hospitalId),
        isTrue,
      );

      final request = submit(
        operationId: 'submit-riverside-isolation',
        hospitalName: 'New Applicant Hospital',
        email: 'new.applicant@example.com',
      );
      service.approveRequest(
        actorAdminId: adminId,
        requestId: request.requestId,
        operationId: 'decide-riverside-isolation',
        reviewNote: 'Approved in registration mock only.',
      );

      expect(incidents.isKnownHospital(request.requestId), isFalse);
      expect(incidents.isKnownHospital('New Applicant Hospital'), isFalse);
      final after = incidents.incidentsForHospital(
        actorHospitalId: kDemoIncidentHospital.hospitalId,
      );
      expect(after.map((item) => item.incidentId).toList(), [
        for (final item in before) item.incidentId,
      ]);
      expect(
        after.map((item) => item.acknowledgement).toList(),
        before.map((item) => item.acknowledgement).toList(),
      );
      expect(kDemoIncidentHospital.isApproved, isTrue);
    });

    test('starts without seeded sample request fixtures', () {
      expect(service.requestsForAdmin(actorAdminId: adminId), isEmpty);
      expect(
        () => service.requestDetails(
          actorAdminId: adminId,
          requestId: 'HREQ-DEMO-001',
        ),
        throwsCode(HospitalRegistrationServiceErrorCode.unknownRequest),
      );
    });

    test('matching emails may create distinct requests under different '
        'operation ids when the report leaves uniqueness unspecified', () {
      final first = submit(operationId: 'email-a');
      final second = submit(operationId: 'email-b');

      expect(first.requestId, isNot(second.requestId));
      expect(first.details.officialEmail, second.details.officialEmail);
      expect(service.requestsForAdmin(actorAdminId: adminId), hasLength(2));
    });
  });
}
