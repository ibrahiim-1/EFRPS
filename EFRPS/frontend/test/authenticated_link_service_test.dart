import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_models.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_schema.dart';
import 'package:efrps_mobile/core/links/link_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_caretaker_directory_service.dart';
import 'support/fake_caretaker_link_service.dart';

void main() {
  const patient = AuthenticatedIdentity(
    uid: 'patient-1',
    email: 'patient@example.com',
    emailVerified: true,
  );
  const caretaker = AuthenticatedIdentity(
    uid: 'caretaker-1',
    email: 'caretaker@example.com',
    emailVerified: true,
  );

  group('FakeCaretakerLinkService locked lifecycle', () {
    late FakeCaretakerLinkService service;

    setUp(() {
      service = FakeCaretakerLinkService();
    });

    test(
      'send → accept → unlink pending keeps relationship → approve frees',
      () async {
        await service.sendLinkRequest(
          identity: patient,
          caretakerId: caretaker.uid,
          patientDisplayName: 'Alex',
          caretakerDisplayName: 'Casey',
        );
        final relationship = await service.acceptLinkRequest(
          identity: caretaker,
          requestId: service.linkRequests.keys.single,
        );
        expect(relationship.isActive, isTrue);

        await service.requestUnlink(
          identity: patient,
          patientDisplayName: 'Alex',
          caretakerDisplayName: 'Casey',
        );
        expect(
          service.states[patient.uid]?.phase,
          PatientLinkPhase.pendingUnlink,
        );
        expect(service.relationships[relationship.linkId]?.isActive, isTrue);

        await service.approveUnlink(
          identity: caretaker,
          requestId: service.unlinkRequests.keys.single,
        );
        expect(service.states[patient.uid]?.phase, PatientLinkPhase.free);
        expect(
          service.relationships[relationship.linkId]?.status,
          RelationshipStatus.ended,
        );
      },
    );

    test('second pending request while linked fails', () async {
      await service.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex',
        caretakerDisplayName: 'Casey',
      );
      await service.acceptLinkRequest(
        identity: caretaker,
        requestId: service.linkRequests.keys.single,
      );

      expect(
        () => service.sendLinkRequest(
          identity: patient,
          caretakerId: 'caretaker-2',
          patientDisplayName: 'Alex',
          caretakerDisplayName: 'Other',
        ),
        throwsA(
          isA<CaretakerLinkException>().having(
            (error) => error.code,
            'code',
            LinkServiceErrorCode.patientAlreadyPendingOrLinked,
          ),
        ),
      );
    });

    test('duplicate accept is idempotent; opposite reject conflicts', () async {
      await service.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex',
        caretakerDisplayName: 'Casey',
      );
      final requestId = service.linkRequests.keys.single;
      final first = await service.acceptLinkRequest(
        identity: caretaker,
        requestId: requestId,
      );
      final second = await service.acceptLinkRequest(
        identity: caretaker,
        requestId: requestId,
      );
      expect(second.linkId, first.linkId);

      expect(
        () => service.rejectLinkRequest(
          identity: caretaker,
          requestId: requestId,
        ),
        throwsA(
          isA<CaretakerLinkException>().having(
            (error) => error.code,
            'code',
            LinkServiceErrorCode.conflictingDecision,
          ),
        ),
      );
    });

    test('wrong caretaker cannot decide', () async {
      await service.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex',
        caretakerDisplayName: 'Casey',
      );
      const other = AuthenticatedIdentity(
        uid: 'caretaker-other',
        email: 'other@example.com',
        emailVerified: true,
      );
      expect(
        () => service.acceptLinkRequest(
          identity: other,
          requestId: service.linkRequests.keys.single,
        ),
        throwsA(
          isA<CaretakerLinkException>().having(
            (error) => error.code,
            'code',
            LinkServiceErrorCode.actorMismatch,
          ),
        ),
      );
    });
  });

  group('FakeCaretakerDirectoryService', () {
    test('prefix search is bounded and ignores short queries', () async {
      final directory = FakeCaretakerDirectoryService()
        ..seed(
          CaretakerDirectoryEntry(
            caretakerId: 'caretaker-1',
            displayName: 'Casey Caretaker',
            nameKey: 'casey caretaker',
            disambiguator: caretakerDisambiguator('caretaker-1'),
            status: CaretakerDirectoryFields.activeStatus,
          ),
        );

      expect(
        await directory.searchCaretakers(identity: patient, query: 'c'),
        isEmpty,
      );
      final hits = await directory.searchCaretakers(
        identity: patient,
        query: 'ca',
      );
      expect(hits, hasLength(1));
      expect(hits.single.selectionLabel, contains('Casey Caretaker'));
    });
  });
}
