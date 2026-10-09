/// SDK-double tests for [FirestorePatientRecordService].
///
/// Uses [FakeFirebaseFirestore]. These are **not** Firestore emulator /
/// Security Rules tests and do not write live project data.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/patient_records/firestore_patient_record_service.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_errors.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_firestore_access.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_observation.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_parsing.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_schema.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

const patient = AuthenticatedIdentity(
  uid: 'uid-patient',
  email: 'patient@example.com',
  emailVerified: true,
);

const otherPatient = AuthenticatedIdentity(
  uid: 'uid-other',
  email: 'other@example.com',
  emailVerified: true,
);

const nsA = 'install_a:epoch_1';
const nsB = 'install_a:epoch_2';

Future<void> seedWindow(
  FakeFirebaseFirestore db, {
  required String patientId,
  String windowId = 'win_1',
  int segmentCount = 2,
  bool finalized = true,
}) async {
  await db
      .collection(PatientRecordPaths.activityWindowsCollection(patientId))
      .doc(windowId)
      .set({
        'schemaVersion': 1,
        'patientId': patientId,
        'windowId': windowId,
        'sourceNamespace': nsA,
        'sourceRecordKey': 'win|$windowId',
        'finalized': finalized,
        'intervalStart': '2026-03-15T10:00:00',
        'intervalEnd': '2026-03-15T10:05:00',
        'segmentCount': segmentCount,
        'source': 'EFRPS_DECISION_LAYER',
      });
}

Future<void> seedSegment(
  FakeFirebaseFirestore db, {
  required String patientId,
  required String segmentId,
  required String start,
  required String end,
  required String activity,
  String windowId = 'win_1',
}) async {
  await db
      .collection(PatientRecordPaths.activitySegmentsCollection(patientId))
      .doc(segmentId)
      .set({
        'schemaVersion': 1,
        'patientId': patientId,
        'segmentId': segmentId,
        'windowId': windowId,
        'sourceNamespace': nsA,
        'sourceRecordKey': '$start|$end|$activity',
        'startTime': start,
        'endTime': end,
        'activity': activity,
        'source': 'EFRPS_DECISION_LAYER',
      });
}

Future<void> seedRisk(
  FakeFirebaseFirestore db, {
  required String patientId,
  String id = 'risk_1',
  String calculatedAt = '2026-03-15T10:05:00',
  bool malformed = false,
}) async {
  await db
      .collection(PatientRecordPaths.riskSnapshotsCollection(patientId))
      .doc(id)
      .set(
        malformed
            ? {
                'schemaVersion': 1,
                'patientId': patientId,
                'sourceNamespace': nsA,
                'sourceRecordKey': 'risk|$calculatedAt',
                'calculatedAt': calculatedAt,
                'risk': 'not-a-map',
              }
            : {
                'schemaVersion': 1,
                'patientId': patientId,
                'snapshotId': id,
                'sourceNamespace': nsA,
                'sourceRecordKey': 'risk|$calculatedAt',
                'calculatedAt': calculatedAt,
                'risk': {
                  'raw_score': 10,
                  'final_score': 10,
                  'risk_level': 'LOW',
                  'components': {
                    'recent_serious_fall_event': {'points': 0, 'maximum': 40},
                    'persistent_shuffling': {
                      'points': 0,
                      'maximum': 25,
                      'available': false,
                      'ratio': null,
                    },
                    'possible_fall_frequency': {'points': 0, 'maximum': 15},
                    'mobility_decline': {
                      'points': 0,
                      'maximum': 20,
                      'available': false,
                      'decline_ratio': null,
                    },
                  },
                  'safety_overrides': <String>[],
                  'reasons': <String>['Synthetic low-risk fixture.'],
                },
                'mobility_inputs': {
                  'baseline_available': false,
                  'valid_baseline_days': 0,
                  'current_day_valid': false,
                  'current_active_ratio': null,
                },
              },
      );
}

Future<void> seedFall(
  FakeFirebaseFirestore db, {
  required String patientId,
  required String documentId,
  required String namespace,
  String runtimeKey = 'PFE_0001',
  String startedAt = '2026-03-15T10:04:12',
  String? resolvedAt,
}) async {
  // resolvedAt must not precede startedAt (enforced by the reader).
  final resolved = resolvedAt ?? '${startedAt.substring(0, 17)}22';
  await db
      .collection(PatientRecordPaths.fallEventsCollection(patientId))
      .doc(documentId)
      .set({
        'schemaVersion': 1,
        'patientId': patientId,
        'eventId': documentId,
        'sourceNamespace': namespace,
        'sourceRecordKey': runtimeKey,
        'runtimeEventId': runtimeKey,
        'startedAt': startedAt,
        'resolvedAt': resolved,
        'status': 'DISMISSED',
        'confirmationResult': 'IM_OK',
      });
}

void main() {
  group('SDK-double: FirestorePatientRecordService', () {
    late FakeFirebaseFirestore db;
    late FirestorePatientRecordService records;

    setUp(() {
      db = FakeFirebaseFirestore();
      records = FirestorePatientRecordService(firestore: db);
    });

    test(
      'discovers windows and assembles a complete populated window',
      () async {
        await seedWindow(db, patientId: patient.uid);
        await seedSegment(
          db,
          patientId: patient.uid,
          segmentId: 'seg_1',
          start: '2026-03-15T10:00:00',
          end: '2026-03-15T10:02:30',
          activity: 'STANDING',
        );
        await seedSegment(
          db,
          patientId: patient.uid,
          segmentId: 'seg_2',
          start: '2026-03-15T10:02:30',
          end: '2026-03-15T10:05:00',
          activity: 'WALKING',
        );

        final windows = await records
            .watchActivityWindows(identity: patient, patientId: patient.uid)
            .first;
        expect(windows.items, hasLength(1));
        expect(windows.isServerConfirmed, isTrue);

        final assembled = await records
            .watchAssembledActivityWindow(
              identity: patient,
              patientId: patient.uid,
              windowId: 'win_1',
            )
            .firstWhere((o) => o.assembly.isComplete || o.error != null);
        expect(assembled.assembly.isComplete, isTrue);
        expect(assembled.assembly.history!.segments, hasLength(2));
      },
    );

    test('empty collections are confirmed empty, not errors', () async {
      final windows = await records
          .watchActivityWindows(identity: patient, patientId: patient.uid)
          .first;
      expect(windows.isConfirmedEmpty, isTrue);

      final risk = await records
          .watchLatestRiskSnapshot(identity: patient, patientId: patient.uid)
          .first;
      expect(risk.isConfirmedMissing, isTrue);

      final falls = await records
          .watchFallEvents(identity: patient, patientId: patient.uid)
          .first;
      expect(falls.isConfirmedEmpty, isTrue);
    });

    test('complete zero-segment window has zero recorded time', () async {
      await seedWindow(db, patientId: patient.uid, segmentCount: 0);
      final assembled = await records
          .watchAssembledActivityWindow(
            identity: patient,
            patientId: patient.uid,
            windowId: 'win_1',
          )
          .firstWhere((o) => o.assembly.isComplete || o.error != null);
      expect(assembled.assembly.isComplete, isTrue);
      expect(assembled.assembly.history!.recordedDuration, Duration.zero);
      expect(assembled.assembly.history!.timeline.single.isGap, isTrue);
    });

    test('incomplete segment set does not produce coverage history', () async {
      await seedWindow(db, patientId: patient.uid, segmentCount: 2);
      await seedSegment(
        db,
        patientId: patient.uid,
        segmentId: 'seg_1',
        start: '2026-03-15T10:00:00',
        end: '2026-03-15T10:02:30',
        activity: 'STANDING',
      );
      final assembled = await records
          .watchAssembledActivityWindow(
            identity: patient,
            patientId: patient.uid,
            windowId: 'win_1',
          )
          .firstWhere(
            (o) =>
                o.assembly.status == ActivityWindowAssemblyStatus.incomplete ||
                o.assembly.isComplete,
          );
      expect(
        assembled.assembly.status,
        ActivityWindowAssemblyStatus.incomplete,
      );
      expect(assembled.assembly.history, isNull);
    });

    test(
      'latest malformed risk is malformed, not replaced by older snapshot',
      () async {
        await seedRisk(
          db,
          patientId: patient.uid,
          id: 'risk_old',
          calculatedAt: '2026-03-14T10:00:00',
        );
        await seedRisk(
          db,
          patientId: patient.uid,
          id: 'risk_new',
          calculatedAt: '2026-03-15T10:00:00',
          malformed: true,
        );

        final observation = await records
            .watchLatestRiskSnapshot(identity: patient, patientId: patient.uid)
            .first;
        expect(observation.isMalformed, isTrue);
        expect(observation.value, isNull);
        expect(observation.parseError, isA<PatientRecordException>());
      },
    );

    test('repeated runtime PFE_0001 across namespaces coexist', () async {
      await seedFall(
        db,
        patientId: patient.uid,
        documentId: 'fall_a',
        namespace: nsA,
        startedAt: '2026-03-15T10:04:12',
      );
      await seedFall(
        db,
        patientId: patient.uid,
        documentId: 'fall_b',
        namespace: nsB,
        startedAt: '2026-03-15T11:00:00',
      );

      final page = await records
          .watchFallEvents(identity: patient, patientId: patient.uid)
          .first;
      expect(page.items, hasLength(2));
      expect(page.items.every((e) => e.runtimeDisplayId == 'PFE_0001'), isTrue);
      expect(page.items.map((e) => e.identity.documentId).toSet(), {
        'fall_a',
        'fall_b',
      });

      final one = await records
          .watchFallEvent(
            identity: patient,
            patientId: patient.uid,
            documentId: 'fall_a',
          )
          .first;
      expect(one.isConfirmedPresent, isTrue);
      expect(one.value!.identity.sourceNamespace, nsA);
    });

    test(
      'pagination cursor cannot be reused across patients or scopes',
      () async {
        await seedFall(
          db,
          patientId: patient.uid,
          documentId: 'fall_1',
          namespace: nsA,
          startedAt: '2026-03-15T12:00:00',
        );
        await seedFall(
          db,
          patientId: patient.uid,
          documentId: 'fall_2',
          namespace: nsA,
          runtimeKey: 'PFE_0002',
          startedAt: '2026-03-15T11:00:00',
        );

        final firstPage = await records
            .watchFallEvents(
              identity: patient,
              patientId: patient.uid,
              limit: 1,
            )
            .first;
        expect(firstPage.items, hasLength(1));
        expect(firstPage.nextCursor, isNotNull);
        expect(firstPage.nextCursor!.patientId, patient.uid);
        expect(firstPage.nextCursor!.scope, 'fallEvents');
        expect(
          firstPage.nextCursor!.documentId,
          firstPage.items.single.identity.documentId,
        );

        await expectLater(
          records
              .watchFallEvents(
                identity: otherPatient,
                patientId: otherPatient.uid,
                limit: 1,
                cursor: firstPage.nextCursor,
              )
              .first,
          throwsA(
            isA<PatientRecordException>().having(
              (e) => e.code,
              'code',
              PatientRecordFailureCode.invalidCursor,
            ),
          ),
        );

        // Wrong scope on an otherwise matching patient/order cursor.
        final wrongScope = PatientRecordPageCursor(
          patientId: firstPage.nextCursor!.patientId,
          scope: 'activityWindows',
          documentId: firstPage.nextCursor!.documentId,
          orderValue: firstPage.nextCursor!.orderValue,
        );
        await expectLater(
          records
              .watchFallEvents(
                identity: patient,
                patientId: patient.uid,
                limit: 1,
                cursor: wrongScope,
              )
              .first,
          throwsA(
            isA<PatientRecordException>().having(
              (e) => e.code,
              'code',
              PatientRecordFailureCode.invalidCursor,
            ),
          ),
        );

        // Same-patient continuation with distinct timestamps (SDK-double).
        // Equal-timestamp page stability is covered by rules startAfter(doc)
        // plus coexistence listing below; FakeFirebaseFirestore startAfterDocument
        // is not relied on for multi-page equal-timestamp ordering.
        final all = await records
            .watchFallEvents(
              identity: patient,
              patientId: patient.uid,
              limit: 2,
            )
            .first;
        expect(all.items.map((e) => e.identity.documentId).toSet(), {
          'fall_1',
          'fall_2',
        });
      },
    );

    test(
      'equal startedAt events coexist and cursor stays patient/scope-bound',
      () async {
        await seedFall(
          db,
          patientId: patient.uid,
          documentId: 'fall_z',
          namespace: nsA,
          runtimeKey: 'PFE_0001',
          startedAt: '2026-03-15T10:00:00',
        );
        await seedFall(
          db,
          patientId: patient.uid,
          documentId: 'fall_a',
          namespace: nsB,
          runtimeKey: 'PFE_0001',
          startedAt: '2026-03-15T10:00:00',
        );

        final page = await records
            .watchFallEvents(
              identity: patient,
              patientId: patient.uid,
              limit: 2,
            )
            .first;
        expect(page.items, hasLength(2));
        expect(page.items.map((e) => e.record.startedAt).toSet(), {
          '2026-03-15T10:00:00',
        });
        expect(page.items.map((e) => e.identity.documentId).toSet(), {
          'fall_a',
          'fall_z',
        });

        final limited = await records
            .watchFallEvents(
              identity: patient,
              patientId: patient.uid,
              limit: 1,
            )
            .first;
        expect(limited.nextCursor, isNotNull);
        expect(limited.nextCursor!.patientId, patient.uid);
        expect(limited.nextCursor!.scope, 'fallEvents');
        expect(
          limited.nextCursor!.matches(
            patientId: otherPatient.uid,
            scope: 'fallEvents',
          ),
          isFalse,
        );
      },
    );

    test(
      'pagination performs cursor-document get before startAfterDocument',
      () async {
        await seedFall(
          db,
          patientId: patient.uid,
          documentId: 'fall_1',
          namespace: nsA,
          startedAt: '2026-03-15T12:00:00',
        );
        await seedFall(
          db,
          patientId: patient.uid,
          documentId: 'fall_2',
          namespace: nsA,
          runtimeKey: 'PFE_0002',
          startedAt: '2026-03-15T11:00:00',
        );

        final firstPage = await records
            .watchFallEvents(
              identity: patient,
              patientId: patient.uid,
              limit: 1,
            )
            .first;
        expect(firstPage.nextCursor, isNotNull);

        final gotPaths = <String>[];
        final access = PatientRecordFirestoreAccess(
          getDocumentOverride: (ref) async {
            gotPaths.add(ref.path);
            return ref.get();
          },
        );
        final withAccess = FirestorePatientRecordService(
          firestore: db,
          access: access,
        );
        // Adapter must resolve the cursor document (validation + startAfterDocument).
        // Do not assert multi-page ordering here: FakeFirebaseFirestore
        // startAfterDocument is unreliable; equal-timestamp page stability is
        // covered by the JS emulator suite.
        final secondPage = await withAccess
            .watchFallEvents(
              identity: patient,
              patientId: patient.uid,
              limit: 1,
              cursor: firstPage.nextCursor,
            )
            .first;

        expect(
          gotPaths.any(
            (p) => p.endsWith('/${firstPage.nextCursor!.documentId}'),
          ),
          isTrue,
          reason: 'adapter must get cursor document before startAfterDocument',
        );
        expect(secondPage.parseError, isNull);
      },
    );

    test('watch subscription is cancellable', () async {
      await seedWindow(db, patientId: patient.uid, segmentCount: 0);
      final received = <PatientRecordListObservation<ActivityWindowSummary>>[];
      final sub = records
          .watchActivityWindows(identity: patient, patientId: patient.uid)
          .listen(received.add);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sub.cancel();
      final countAfterCancel = received.length;
      await seedWindow(
        db,
        patientId: patient.uid,
        windowId: 'win_2',
        segmentCount: 0,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(received.length, countAfterCancel);
    });

    test('does not require patients/{patientId} parent document', () async {
      await seedWindow(db, patientId: patient.uid, segmentCount: 0);
      final parent = await db
          .collection(PatientRecordPaths.patients)
          .doc(patient.uid)
          .get();
      expect(parent.exists, isFalse);

      final windows = await records
          .watchActivityWindows(identity: patient, patientId: patient.uid)
          .first;
      expect(windows.items, hasLength(1));
    });
  });

  group('SDK-double controlled metadata observations', () {
    test('cached empty list is not confirmed empty', () {
      const observation = PatientRecordListObservation<ActivityWindowSummary>(
        items: [],
        isFromCache: true,
        hasPendingWrites: false,
      );
      expect(observation.isConfirmedEmpty, isFalse);
      expect(observation.isServerConfirmed, isFalse);
    });

    test('combined assembly requires both sides server-confirmed', () {
      final observation = AssembledActivityWindowObservation(
        assembly: AssembledActivityWindow(
          status: ActivityWindowAssemblyStatus.complete,
          patientId: patient.uid,
          windowId: 'win_1',
        ),
        windowIsFromCache: false,
        windowHasPendingWrites: false,
        segmentsIsFromCache: false,
        segmentsHasPendingWrites: true,
      );
      expect(observation.isServerConfirmedComplete, isFalse);
    });

    test('permission-denied is not converted to empty records', () {
      final error = mapFirestorePatientRecordError(
        FirebaseException(plugin: 'firestore', code: 'permission-denied'),
      );
      expect(error.code, PatientRecordFailureCode.permissionDenied);
      expect(error.code, isNot(PatientRecordFailureCode.malformedRecord));
    });
  });
}
