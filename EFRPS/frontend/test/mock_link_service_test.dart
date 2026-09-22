import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/links/link_models.dart';
import 'package:efrps_mobile/core/links/link_service.dart';
import 'package:efrps_mobile/core/links/mock_link_service.dart';

void main() {
  group('MockLinkService', () {
    late DateTime now;
    late int idCounter;
    late MockLinkService service;

    MockLinkService buildService({
      Iterable<String> patients = const ['patient-a', 'patient-b'],
      Iterable<String> caretakers = const ['caretaker-1', 'caretaker-2'],
    }) {
      idCounter = 0;
      return MockLinkService(
        clock: () => now,
        idGenerator: (prefix) {
          idCounter += 1;
          return '$prefix-$idCounter';
        },
        knownPatientIds: patients,
        knownCaretakerIds: caretakers,
      );
    }

    Matcher throwsCode(LinkServiceErrorCode code) {
      return throwsA(
        isA<LinkServiceException>().having((e) => e.code, 'code', code),
      );
    }

    setUp(() {
      now = DateTime.utc(2026, 9, 22, 12);
      service = buildService();
      addTearDown(service.dispose);
    });

    test('complete link and unlink lifecycle', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      expect(request.status, LinkRequestStatus.pending);
      expect(
        service.pendingLinkRequestForPatient('patient-a')?.requestId,
        request.requestId,
      );

      now = now.add(const Duration(minutes: 1));
      final relationship = service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      expect(relationship.patientId, 'patient-a');
      expect(relationship.caretakerId, 'caretaker-1');
      expect(relationship.sourceLinkRequestId, request.requestId);
      expect(service.activeRelationshipForPatient('patient-a'), relationship);
      expect(service.activeRelationshipsForCaretaker('caretaker-1'), [
        relationship,
      ]);
      expect(service.pendingLinkRequestForPatient('patient-a'), isNull);
      expect(
        service.linkRequestHistoryForPatient('patient-a').single.status,
        LinkRequestStatus.accepted,
      );

      now = now.add(const Duration(minutes: 1));
      final unlink = service.requestUnlink(actorPatientId: 'patient-a');
      expect(unlink.status, UnlinkRequestStatus.pending);
      expect(unlink.linkId, relationship.linkId);
      // Relationship remains active while unlink is pending.
      expect(service.activeRelationshipForPatient('patient-a'), relationship);
      expect(
        service.pendingUnlinkForPatient('patient-a')?.requestId,
        unlink.requestId,
      );

      now = now.add(const Duration(minutes: 1));
      final approved = service.approveUnlink(
        actorCaretakerId: 'caretaker-1',
        requestId: unlink.requestId,
      );
      expect(approved.status, UnlinkRequestStatus.approved);
      expect(service.activeRelationshipForPatient('patient-a'), isNull);
      expect(service.pendingUnlinkForPatient('patient-a'), isNull);

      // After unlink approval, a new caretaker request is allowed.
      final next = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-2',
      );
      expect(next.status, LinkRequestStatus.pending);
      expect(next.caretakerId, 'caretaker-2');
    });

    test('reject link leaves no relationship and allows a later request', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      final rejected = service.rejectLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      expect(rejected.status, LinkRequestStatus.rejected);
      expect(service.activeRelationshipForPatient('patient-a'), isNull);

      final next = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-2',
      );
      expect(next.status, LinkRequestStatus.pending);
      expect(service.linkRequestHistoryForPatient('patient-a'), hasLength(2));
    });

    test('reject unlink retains the relationship', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      final relationship = service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      final unlink = service.requestUnlink(actorPatientId: 'patient-a');
      final rejected = service.rejectUnlink(
        actorCaretakerId: 'caretaker-1',
        requestId: unlink.requestId,
      );

      expect(rejected.status, UnlinkRequestStatus.rejected);
      expect(service.activeRelationshipForPatient('patient-a'), relationship);
      expect(service.pendingUnlinkForPatient('patient-a'), isNull);

      // A later unlink request is allowed after rejection.
      final nextUnlink = service.requestUnlink(actorPatientId: 'patient-a');
      expect(nextUnlink.status, UnlinkRequestStatus.pending);
      expect(nextUnlink.requestId, isNot(unlink.requestId));
    });

    test('multiple patients may share one caretaker', () {
      final first = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      final second = service.sendLinkRequest(
        actorPatientId: 'patient-b',
        caretakerId: 'caretaker-1',
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: first.requestId,
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: second.requestId,
      );

      expect(
        service.activeRelationshipsForCaretaker('caretaker-1'),
        hasLength(2),
      );
      expect(
        service.linkRequestsForCaretaker('caretaker-1').map((r) => r.requestId),
        containsAll([first.requestId, second.requestId]),
      );
    });

    test('patient cannot send a second request while pending or linked', () {
      service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      expect(
        () => service.sendLinkRequest(
          actorPatientId: 'patient-a',
          caretakerId: 'caretaker-2',
        ),
        throwsCode(LinkServiceErrorCode.patientAlreadyPendingOrLinked),
      );

      final pending = service.pendingLinkRequestForPatient('patient-a')!;
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: pending.requestId,
      );
      expect(
        () => service.sendLinkRequest(
          actorPatientId: 'patient-a',
          caretakerId: 'caretaker-2',
        ),
        throwsCode(LinkServiceErrorCode.patientAlreadyPendingOrLinked),
      );
    });

    test('replacement request is blocked while unlink is pending', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      service.requestUnlink(actorPatientId: 'patient-a');

      expect(
        () => service.sendLinkRequest(
          actorPatientId: 'patient-a',
          caretakerId: 'caretaker-2',
        ),
        throwsCode(LinkServiceErrorCode.patientAlreadyPendingOrLinked),
      );
      expect(service.activeRelationshipForPatient('patient-a'), isNotNull);
    });

    test('duplicate accept and reject are idempotent', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      final first = service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      final second = service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      expect(second, first);
      expect(service.activeRelationshipsForCaretaker('caretaker-1'), [first]);

      final other = service.sendLinkRequest(
        actorPatientId: 'patient-b',
        caretakerId: 'caretaker-1',
      );
      final rejected = service.rejectLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: other.requestId,
      );
      final rejectedAgain = service.rejectLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: other.requestId,
      );
      expect(rejectedAgain, rejected);
      expect(service.activeRelationshipForPatient('patient-b'), isNull);
    });

    test('conflicting link decisions are rejected', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      expect(
        () => service.rejectLinkRequest(
          actorCaretakerId: 'caretaker-1',
          requestId: request.requestId,
        ),
        throwsCode(LinkServiceErrorCode.conflictingDecision),
      );

      final other = service.sendLinkRequest(
        actorPatientId: 'patient-b',
        caretakerId: 'caretaker-1',
      );
      service.rejectLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: other.requestId,
      );
      expect(
        () => service.acceptLinkRequest(
          actorCaretakerId: 'caretaker-1',
          requestId: other.requestId,
        ),
        throwsCode(LinkServiceErrorCode.conflictingDecision),
      );
    });

    test('duplicate unlink request returns the pending request', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      final first = service.requestUnlink(actorPatientId: 'patient-a');
      final second = service.requestUnlink(actorPatientId: 'patient-a');
      expect(second, first);
      expect(service.unlinkRequestHistoryForPatient('patient-a'), hasLength(1));
    });

    test('duplicate and conflicting unlink decisions', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      final unlink = service.requestUnlink(actorPatientId: 'patient-a');

      final approved = service.approveUnlink(
        actorCaretakerId: 'caretaker-1',
        requestId: unlink.requestId,
      );
      final approvedAgain = service.approveUnlink(
        actorCaretakerId: 'caretaker-1',
        requestId: unlink.requestId,
      );
      expect(approvedAgain, approved);
      expect(
        () => service.rejectUnlink(
          actorCaretakerId: 'caretaker-1',
          requestId: unlink.requestId,
        ),
        throwsCode(LinkServiceErrorCode.conflictingDecision),
      );

      // Fresh relationship for the reject-then-approve conflict path.
      final next = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: next.requestId,
      );
      final unlink2 = service.requestUnlink(actorPatientId: 'patient-a');
      final rejected = service.rejectUnlink(
        actorCaretakerId: 'caretaker-1',
        requestId: unlink2.requestId,
      );
      expect(
        service.rejectUnlink(
          actorCaretakerId: 'caretaker-1',
          requestId: unlink2.requestId,
        ),
        rejected,
      );
      expect(
        () => service.approveUnlink(
          actorCaretakerId: 'caretaker-1',
          requestId: unlink2.requestId,
        ),
        throwsCode(LinkServiceErrorCode.conflictingDecision),
      );
    });

    test('only the addressed caretaker may decide a link request', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      expect(
        () => service.acceptLinkRequest(
          actorCaretakerId: 'caretaker-2',
          requestId: request.requestId,
        ),
        throwsCode(LinkServiceErrorCode.actorMismatch),
      );
      expect(
        () => service.rejectLinkRequest(
          actorCaretakerId: 'caretaker-2',
          requestId: request.requestId,
        ),
        throwsCode(LinkServiceErrorCode.actorMismatch),
      );
    });

    test('only the linked caretaker may decide an unlink request', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      final unlink = service.requestUnlink(actorPatientId: 'patient-a');
      expect(
        () => service.approveUnlink(
          actorCaretakerId: 'caretaker-2',
          requestId: unlink.requestId,
        ),
        throwsCode(LinkServiceErrorCode.actorMismatch),
      );
      expect(
        () => service.rejectUnlink(
          actorCaretakerId: 'caretaker-2',
          requestId: unlink.requestId,
        ),
        throwsCode(LinkServiceErrorCode.actorMismatch),
      );
    });

    test('unknown accounts and request ids fail closed', () {
      expect(
        () => service.sendLinkRequest(
          actorPatientId: 'missing-patient',
          caretakerId: 'caretaker-1',
        ),
        throwsCode(LinkServiceErrorCode.unknownPatient),
      );
      expect(
        () => service.sendLinkRequest(
          actorPatientId: 'patient-a',
          caretakerId: 'missing-caretaker',
        ),
        throwsCode(LinkServiceErrorCode.unknownCaretaker),
      );
      expect(
        () => service.acceptLinkRequest(
          actorCaretakerId: 'caretaker-1',
          requestId: 'missing-request',
        ),
        throwsCode(LinkServiceErrorCode.unknownRequest),
      );
      expect(
        () => service.approveUnlink(
          actorCaretakerId: 'caretaker-1',
          requestId: 'missing-unlink',
        ),
        throwsCode(LinkServiceErrorCode.unknownRequest),
      );
      expect(
        () => service.requestUnlink(actorPatientId: 'patient-a'),
        throwsCode(LinkServiceErrorCode.noActiveRelationship),
      );
    });

    test('returned collections are immutable views', () {
      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );

      expect(
        () => service
            .activeRelationshipsForCaretaker('caretaker-1')
            .add(
              CaretakerRelationship(
                linkId: 'x',
                patientId: 'patient-a',
                caretakerId: 'caretaker-1',
                establishedAt: now,
                sourceLinkRequestId: request.requestId,
              ),
            ),
        throwsUnsupportedError,
      );
      expect(
        () => service.linkRequestsForCaretaker('caretaker-1').clear(),
        throwsUnsupportedError,
      );
    });

    test('listeners are notified on state changes', () {
      var notifications = 0;
      service.addListener(() => notifications += 1);

      final request = service.sendLinkRequest(
        actorPatientId: 'patient-a',
        caretakerId: 'caretaker-1',
      );
      expect(notifications, 1);
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      expect(notifications, 2);
      // Idempotent accept does not mutate further, but may still notify or not.
      // Current implementation returns early before notify — assert that.
      final before = notifications;
      service.acceptLinkRequest(
        actorCaretakerId: 'caretaker-1',
        requestId: request.requestId,
      );
      expect(notifications, before);
    });

    test('does not seed independent sample fixture identities', () {
      expect(service.isKnownPatient('sample-patient-01'), isFalse);
      expect(service.isKnownPatient('sample-patient-linked-01'), isFalse);
      expect(service.isKnownCaretaker('sample-caretaker-01'), isFalse);
      expect(
        service.activeRelationshipsForCaretaker('sample-caretaker-01'),
        isEmpty,
      );
    });
  });
}
