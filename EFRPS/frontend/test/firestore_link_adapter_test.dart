/// SDK-double tests for production Firestore link/directory/account adapters.
///
/// Uses [FakeFirebaseFirestore] (dev dependency). These are **not** Firestore
/// emulator integration tests and do not execute against a live project.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/firestore_account_profile_service.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_parsing.dart';
import 'package:efrps_mobile/core/links/authenticated_link_schema.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_schema.dart';
import 'package:efrps_mobile/core/links/firestore_caretaker_directory_service.dart';
import 'package:efrps_mobile/core/links/firestore_caretaker_link_service.dart';
import 'package:efrps_mobile/core/links/link_models.dart';
import 'package:efrps_mobile/core/links/link_service.dart';

const patient = AuthenticatedIdentity(
  uid: 'uid-patient',
  email: 'patient@example.com',
  emailVerified: true,
);

const caretaker = AuthenticatedIdentity(
  uid: 'uid-caretaker',
  email: 'caretaker@example.com',
  emailVerified: true,
);

const caretakerB = AuthenticatedIdentity(
  uid: 'uid-caretaker-b',
  email: 'caretakerb@example.com',
  emailVerified: true,
);

Future<void> seedDirectory(
  FakeFirebaseFirestore db, {
  required String uid,
  required String displayName,
}) async {
  await db.collection(CaretakerDirectoryFields.collection).doc(uid).set({
    CaretakerDirectoryFields.caretakerId: uid,
    CaretakerDirectoryFields.displayName: displayName,
    CaretakerDirectoryFields.nameKey: caretakerNameKey(displayName),
    CaretakerDirectoryFields.disambiguator: caretakerDisambiguator(uid),
    CaretakerDirectoryFields.status: CaretakerDirectoryFields.activeStatus,
    CaretakerDirectoryFields.createdAt: Timestamp.fromDate(
      DateTime.utc(2026, 1, 1),
    ),
    CaretakerDirectoryFields.updatedAt: Timestamp.fromDate(
      DateTime.utc(2026, 1, 1),
    ),
  });
}

void main() {
  group('SDK-double: FirestoreCaretakerLinkService', () {
    late FakeFirebaseFirestore db;
    late FirestoreCaretakerLinkService links;

    setUp(() {
      db = FakeFirebaseFirestore();
      links = FirestoreCaretakerLinkService(firestore: db);
    });

    test('send writes request + state on canonical paths', () async {
      await seedDirectory(
        db,
        uid: caretaker.uid,
        displayName: 'Casey Caretaker',
      );

      final request = await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'req-1',
      );

      expect(request.requestId, 'req-1');
      expect(request.status, LinkRequestStatus.pending);

      final requestSnap = await db
          .collection(AuthenticatedLinkPaths.linkRequests)
          .doc('req-1')
          .get();
      expect(requestSnap.exists, isTrue);
      expect(requestSnap.data()![LinkRequestFields.patientId], patient.uid);
      expect(requestSnap.data()![LinkRequestFields.caretakerId], caretaker.uid);
      expect(requestSnap.data()![LinkRequestFields.status], 'pending');

      final stateSnap = await db
          .collection(AuthenticatedLinkPaths.patientLinkState)
          .doc(patient.uid)
          .get();
      expect(stateSnap.data()![PatientLinkStateFields.phase], 'pending_link');
      expect(
        stateSnap.data()![PatientLinkStateFields.pendingLinkRequestId],
        'req-1',
      );
    });

    test('matching send retry is idempotent; conflicting id fails', () async {
      await seedDirectory(
        db,
        uid: caretaker.uid,
        displayName: 'Casey Caretaker',
      );
      await seedDirectory(
        db,
        uid: caretakerB.uid,
        displayName: 'Blake Caretaker',
      );
      await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'req-idem',
      );

      final again = await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'req-idem',
      );
      expect(again.requestId, 'req-idem');
      expect(again.status, LinkRequestStatus.pending);

      await expectLater(
        links.sendLinkRequest(
          identity: patient,
          caretakerId: caretakerB.uid,
          patientDisplayName: 'Alex Patient',
          caretakerDisplayName: 'Blake Caretaker',
          requestId: 'req-idem',
        ),
        throwsA(
          isA<CaretakerLinkException>().having(
            (e) => e.code,
            'code',
            LinkServiceErrorCode.patientAlreadyPendingOrLinked,
          ),
        ),
      );
    });

    test('accept/reject/unlink lifecycle retains history', () async {
      await seedDirectory(
        db,
        uid: caretaker.uid,
        displayName: 'Casey Caretaker',
      );
      await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'req-life',
      );

      final relationship = await links.acceptLinkRequest(
        identity: caretaker,
        requestId: 'req-life',
      );
      expect(relationship.linkId, 'rel_req-life');
      expect(relationship.status, RelationshipStatus.active);

      final acceptedAgain = await links.acceptLinkRequest(
        identity: caretaker,
        requestId: 'req-life',
      );
      expect(acceptedAgain.linkId, relationship.linkId);

      await links.requestUnlink(
        identity: patient,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'unlink-1',
      );
      final statePending = await db
          .collection(AuthenticatedLinkPaths.patientLinkState)
          .doc(patient.uid)
          .get();
      expect(
        statePending.data()![PatientLinkStateFields.phase],
        'pending_unlink',
      );
      expect(
        statePending.data()![PatientLinkStateFields.activeLinkId],
        'rel_req-life',
      );

      await links.rejectUnlink(identity: caretaker, requestId: 'unlink-1');
      final stateLinked = await db
          .collection(AuthenticatedLinkPaths.patientLinkState)
          .doc(patient.uid)
          .get();
      expect(stateLinked.data()![PatientLinkStateFields.phase], 'linked');

      await links.requestUnlink(
        identity: patient,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'unlink-2',
      );
      await links.approveUnlink(identity: caretaker, requestId: 'unlink-2');

      final endedRel = await db
          .collection(AuthenticatedLinkPaths.relationships)
          .doc('rel_req-life')
          .get();
      expect(endedRel.data()![RelationshipFields.status], 'ended');

      final freeState = await db
          .collection(AuthenticatedLinkPaths.patientLinkState)
          .doc(patient.uid)
          .get();
      expect(freeState.data()![PatientLinkStateFields.phase], 'free');

      final history = await db
          .collection(AuthenticatedLinkPaths.linkRequests)
          .doc('req-life')
          .get();
      expect(history.data()![LinkRequestFields.status], 'accepted');
    });

    test('old accept cannot resurrect ended relationship', () async {
      await seedDirectory(
        db,
        uid: caretaker.uid,
        displayName: 'Casey Caretaker',
      );
      await seedDirectory(
        db,
        uid: caretakerB.uid,
        displayName: 'Blake Caretaker',
      );
      await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'req-old',
      );
      await links.acceptLinkRequest(identity: caretaker, requestId: 'req-old');
      await links.requestUnlink(
        identity: patient,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'unlink-old',
      );
      await links.approveUnlink(identity: caretaker, requestId: 'unlink-old');

      await expectLater(
        links.acceptLinkRequest(identity: caretaker, requestId: 'req-old'),
        throwsA(
          isA<CaretakerLinkException>().having(
            (e) => e.code,
            'code',
            LinkServiceErrorCode.relationshipEnded,
          ),
        ),
      );

      await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretakerB.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Blake Caretaker',
        requestId: 'req-new',
      );
      await links.acceptLinkRequest(identity: caretakerB, requestId: 'req-new');

      // Idempotent re-approve of the old unlink must not disturb the replacement.
      final oldApproval = await links.approveUnlink(
        identity: caretaker,
        requestId: 'unlink-old',
      );
      expect(oldApproval.status, UnlinkRequestStatus.approved);

      final state = await db
          .collection(AuthenticatedLinkPaths.patientLinkState)
          .doc(patient.uid)
          .get();
      expect(state.data()![PatientLinkStateFields.phase], 'linked');
      expect(state.data()![PatientLinkStateFields.activeLinkId], 'rel_req-new');
      final newRel = await db
          .collection(AuthenticatedLinkPaths.relationships)
          .doc('rel_req-new')
          .get();
      expect(newRel.data()![RelationshipFields.status], 'active');
    });

    test('wrong actor and missing directory are denied', () async {
      await seedDirectory(
        db,
        uid: caretaker.uid,
        displayName: 'Casey Caretaker',
      );
      await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'req-actor',
      );

      await expectLater(
        links.acceptLinkRequest(identity: caretakerB, requestId: 'req-actor'),
        throwsA(
          isA<CaretakerLinkException>().having(
            (e) => e.code,
            'code',
            LinkServiceErrorCode.actorMismatch,
          ),
        ),
      );

      await expectLater(
        links.sendLinkRequest(
          identity: patient,
          caretakerId: 'missing-caretaker',
          patientDisplayName: 'Alex Patient',
          caretakerDisplayName: 'Nobody',
          requestId: 'req-nodir',
        ),
        throwsA(
          isA<CaretakerLinkException>().having(
            (e) => e.code,
            'code',
            LinkServiceErrorCode.unknownCaretaker,
          ),
        ),
      );
    });

    test(
      'watch surfaces malformed state as parseError, not empty success',
      () async {
        await db
            .collection(AuthenticatedLinkPaths.patientLinkState)
            .doc(patient.uid)
            .set({
              PatientLinkStateFields.patientId: patient.uid,
              PatientLinkStateFields.phase: 'not-a-phase',
              PatientLinkStateFields.updatedAt: Timestamp.now(),
            });

        final observation = await links
            .watchPatientLinkState(identity: patient)
            .first;
        expect(observation.parseError, isNotNull);
        expect(observation.value, isNull);
      },
    );

    test('FirebaseException maps to explicit link failure codes', () {
      final denied = mapFirestoreLinkError(
        FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
          message: 'denied',
        ),
      );
      expect(denied.code, LinkServiceErrorCode.permissionDenied);
      expect(denied.message, contains('security rules'));

      final actor = mapFirestoreLinkError(
        const CaretakerLinkException(
          LinkServiceErrorCode.actorMismatch,
          'Only the linked caretaker may approve this unlink request.',
        ),
      );
      expect(actor.code, LinkServiceErrorCode.actorMismatch);

      final missing = mapFirestoreLinkError(
        FirebaseException(
          plugin: 'cloud_firestore',
          code: 'not-found',
          message: 'missing',
        ),
      );
      expect(missing.code, LinkServiceErrorCode.unknownRequest);

      expect(
        () => links.sendLinkRequest(
          identity: const AuthenticatedIdentity(
            uid: ' ',
            email: 'x@example.com',
            emailVerified: true,
          ),
          caretakerId: caretaker.uid,
          patientDisplayName: 'A',
          caretakerDisplayName: 'B',
        ),
        throwsA(isA<CaretakerLinkException>()),
      );
    });
  });

  group('SDK-double: FirestoreCaretakerDirectoryService', () {
    late FakeFirebaseFirestore db;
    late FirestoreCaretakerDirectoryService directory;

    setUp(() {
      db = FakeFirebaseFirestore();
      directory = FirestoreCaretakerDirectoryService(firestore: db);
    });

    test('ensureOwnDirectoryEntry creates matching payload', () async {
      final entry = await directory.ensureOwnDirectoryEntry(
        identity: caretaker,
        displayName: '  Casey Caretaker  ',
      );
      expect(entry.displayName, 'Casey Caretaker');
      expect(entry.nameKey, 'casey caretaker');
      expect(entry.disambiguator, caretakerDisambiguator(caretaker.uid));

      final snap = await db
          .collection(CaretakerDirectoryFields.collection)
          .doc(caretaker.uid)
          .get();
      expect(snap.exists, isTrue);
      expect(snap.data()![CaretakerDirectoryFields.nameKey], 'casey caretaker');
      final createdAt = snap.data()![CaretakerDirectoryFields.createdAt];

      final again = await directory.ensureOwnDirectoryEntry(
        identity: caretaker,
        displayName: 'Casey Caretaker',
      );
      expect(again.displayName, 'Casey Caretaker');
      final snap2 = await db
          .collection(CaretakerDirectoryFields.collection)
          .doc(caretaker.uid)
          .get();
      expect(snap2.data()![CaretakerDirectoryFields.createdAt], createdAt);
    });

    test('search uses active status, nameKey prefix, and limit 20', () async {
      for (var i = 0; i < 25; i++) {
        final uid = 'uid-c-$i';
        final name = 'Casey Search $i';
        await seedDirectory(db, uid: uid, displayName: name);
      }
      await seedDirectory(db, uid: 'uid-other', displayName: 'Zed Other');

      final results = await directory.searchCaretakers(
        identity: patient,
        query: 'ca',
      );
      expect(results.length, CaretakerDirectoryFields.maxSearchResults);
      expect(results.every((e) => e.nameKey.startsWith('ca')), isTrue);
      expect(results.any((e) => e.caretakerId == 'uid-other'), isFalse);
    });
  });

  group('SDK-double: FirestoreAccountProfileService directory dual-write', () {
    late FakeFirebaseFirestore db;
    late FirestoreAccountProfileService profiles;

    setUp(() {
      db = FakeFirebaseFirestore();
      profiles = FirestoreAccountProfileService(firestore: db);
    });

    test('caretaker create writes users + directory atomically', () async {
      final profile = await profiles.createInitialProfile(
        identity: caretaker,
        displayName: '  Casey Caretaker  ',
        role: AccountRole.caretaker,
      );
      expect(profile.displayName, 'Casey Caretaker');
      expect(profile.role, AccountRole.caretaker);

      final userSnap = await db.collection('users').doc(caretaker.uid).get();
      expect(userSnap.exists, isTrue);
      expect(userSnap.data()![AccountProfileFields.email], caretaker.email);

      final dirSnap = await db
          .collection(CaretakerDirectoryFields.collection)
          .doc(caretaker.uid)
          .get();
      expect(dirSnap.exists, isTrue);
      expect(
        dirSnap.data()![CaretakerDirectoryFields.displayName],
        'Casey Caretaker',
      );
      expect(
        dirSnap.data()![CaretakerDirectoryFields.nameKey],
        'casey caretaker',
      );
    });

    test('patient create does not write directory', () async {
      await profiles.createInitialProfile(
        identity: patient,
        displayName: 'Alex Patient',
        role: AccountRole.patient,
      );
      final dirSnap = await db
          .collection(CaretakerDirectoryFields.collection)
          .doc(patient.uid)
          .get();
      expect(dirSnap.exists, isFalse);
    });

    test(
      'caretaker rename updates directory and preserves immutable fields',
      () async {
        await profiles.createInitialProfile(
          identity: caretaker,
          displayName: 'Casey Caretaker',
          role: AccountRole.caretaker,
        );
        final before = await db.collection('users').doc(caretaker.uid).get();
        final createdAt = before.data()![AccountProfileFields.createdAt];
        final email = before.data()![AccountProfileFields.email];
        final role = before.data()![AccountProfileFields.role];

        final updated = await profiles.updateDisplayName(
          identity: caretaker,
          displayName: '  Casey Renamed  ',
        );
        expect(updated.displayName, 'Casey Renamed');

        final after = await db.collection('users').doc(caretaker.uid).get();
        expect(after.data()![AccountProfileFields.createdAt], createdAt);
        expect(after.data()![AccountProfileFields.email], email);
        expect(after.data()![AccountProfileFields.role], role);

        final dir = await db
            .collection(CaretakerDirectoryFields.collection)
            .doc(caretaker.uid)
            .get();
        expect(
          dir.data()![CaretakerDirectoryFields.displayName],
          'Casey Renamed',
        );
        expect(dir.data()![CaretakerDirectoryFields.nameKey], 'casey renamed');
      },
    );

    test('matching create retry returns existing profile', () async {
      final first = await profiles.createInitialProfile(
        identity: caretaker,
        displayName: 'Casey Caretaker',
        role: AccountRole.caretaker,
      );
      final second = await profiles.createInitialProfile(
        identity: caretaker,
        displayName: 'Casey Caretaker',
        role: AccountRole.caretaker,
      );
      expect(second.uid, first.uid);
      expect(second.displayName, first.displayName);
    });
  });
}
