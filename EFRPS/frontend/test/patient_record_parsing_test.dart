import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_assembly.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_errors.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_observation.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_parsing.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:flutter_test/flutter_test.dart';

const patientId = 'uid-patient';
const sourceNsA = 'install_a:epoch_1';
const sourceNsB = 'install_a:epoch_2';

Map<String, dynamic> windowData({
  int segmentCount = 2,
  bool finalized = true,
  String patient = patientId,
}) {
  return {
    'schemaVersion': 1,
    'patientId': patient,
    'windowId': 'win_1',
    'sourceNamespace': sourceNsA,
    'sourceRecordKey': 'win|2026-03-15T10:00:00|2026-03-15T10:05:00',
    'finalized': finalized,
    'intervalStart': '2026-03-15T10:00:00',
    'intervalEnd': '2026-03-15T10:05:00',
    'segmentCount': segmentCount,
    'source': 'EFRPS_DECISION_LAYER',
  };
}

Map<String, dynamic> segmentData({
  required String id,
  required String start,
  required String end,
  required String activity,
  String windowId = 'win_1',
  String patient = patientId,
  String namespace = sourceNsA,
}) {
  return {
    'schemaVersion': 1,
    'patientId': patient,
    'segmentId': id,
    'windowId': windowId,
    'sourceNamespace': namespace,
    'sourceRecordKey': '$start|$end|$activity',
    'startTime': start,
    'endTime': end,
    'activity': activity,
    'source': 'EFRPS_DECISION_LAYER',
  };
}

Map<String, dynamic> riskData({String patient = patientId}) {
  return {
    'schemaVersion': 1,
    'patientId': patient,
    'snapshotId': 'risk_1',
    'sourceNamespace': sourceNsA,
    'sourceRecordKey': 'risk|2026-03-15T10:05:00',
    'calculatedAt': '2026-03-15T10:05:00',
    'risk': {
      'raw_score': 64,
      'final_score': 80,
      'risk_level': 'HIGH',
      'components': {
        'recent_serious_fall_event': {
          'points': 40,
          'maximum': 40,
          'most_recent_age_hours': 0.08,
          'serious_events_7d': 2,
        },
        'persistent_shuffling': {
          'points': 18,
          'maximum': 25,
          'ratio': 0.25,
          'available': true,
        },
        'possible_fall_frequency': {
          'points': 6,
          'maximum': 15,
          'dismissed_events_24h': 2,
        },
        'mobility_decline': {
          'points': 0,
          'maximum': 20,
          'decline_ratio': null,
          'available': false,
        },
      },
      'safety_overrides': ['TWO_OR_MORE_SERIOUS_EVENTS_7D_MINIMUM_80'],
      'reasons': [
        'A serious fall-related emergency occurred within the last 24 hours.',
        'Personal mobility-decline scoring is currently unavailable.',
      ],
    },
    'mobility_inputs': {
      'current_active_ratio': null,
      'baseline_active_ratio': 0.49,
      'valid_baseline_days': 7,
      'current_day_valid': false,
      'current_day_waking_hours': 0.0,
      'baseline_available': true,
      'baseline_days_used': ['2026-03-14'],
    },
  };
}

Map<String, dynamic> fallData({
  required String documentId,
  required String namespace,
  String runtimeKey = 'PFE_0001',
  String patient = patientId,
  String startedAt = '2026-03-15T10:04:12',
}) {
  return {
    'schemaVersion': 1,
    'patientId': patient,
    'eventId': documentId,
    'sourceNamespace': namespace,
    'sourceRecordKey': runtimeKey,
    'runtimeEventId': runtimeKey,
    'startedAt': startedAt,
    'resolvedAt': '2026-03-15T10:04:22',
    'status': 'DISMISSED',
    'confirmationResult': 'IM_OK',
    'peakFallProbability': 0.71,
    'positiveWindowCount': 2,
  };
}

void main() {
  group('patient record parsing', () {
    test('parses finalized window and uppercase segments', () {
      final window = parseActivityWindowDocument(
        documentId: 'win_1',
        expectedPatientId: patientId,
        data: windowData(),
      );
      expect(window.finalized, isTrue);
      expect(window.segmentCount, 2);

      final segment = parseActivitySegmentDocument(
        documentId: 'seg_1',
        expectedPatientId: patientId,
        expectedWindowId: 'win_1',
        data: segmentData(
          id: 'seg_1',
          start: '2026-03-15T10:00:00',
          end: '2026-03-15T10:02:30',
          activity: 'STANDING',
        ),
      );
      expect(segment.record.activity, 'STANDING');
    });

    test('rejects ownership and schema failures', () {
      expect(
        () => parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: windowData(patient: 'other'),
        ),
        throwsA(
          isA<PatientRecordException>().having(
            (e) => e.code,
            'code',
            PatientRecordFailureCode.malformedRecord,
          ),
        ),
      );
      expect(
        () => parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: {...windowData(), 'schemaVersion': 2},
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseActivitySegmentDocument(
          documentId: 'seg_1',
          expectedPatientId: patientId,
          expectedWindowId: 'win_1',
          data: segmentData(
            id: 'seg_1',
            start: '2026-03-15T10:00:00',
            end: '2026-03-15T10:02:30',
            activity: 'standing',
          ),
        ),
        throwsA(isA<PatientRecordException>()),
      );
    });

    test('preserves risk scores, unavailable factors, overrides, reasons', () {
      final parsed = parseRiskSnapshotDocument(
        documentId: 'risk_1',
        expectedPatientId: patientId,
        data: riskData(),
      );
      expect(parsed.snapshot.rawScore, 64);
      expect(parsed.snapshot.finalScore, 80);
      expect(parsed.snapshot.riskLevel, 'HIGH');
      expect(parsed.snapshot.mobilityDecline.available, isFalse);
      expect(parsed.snapshot.currentActiveRatio, isNull);
      expect(
        parsed.snapshot.safetyOverrides,
        contains('TWO_OR_MORE_SERIOUS_EVENTS_7D_MINIMUM_80'),
      );
      expect(parsed.snapshot.reasons, isNotEmpty);
      expect(parsed.snapshot.baselineAvailable, isTrue);
    });

    test('keeps durable fall identity separate from runtime display id', () {
      final a = parseFallEventDocument(
        documentId: 'doc_a',
        expectedPatientId: patientId,
        data: fallData(documentId: 'doc_a', namespace: sourceNsA),
      );
      final b = parseFallEventDocument(
        documentId: 'doc_b',
        expectedPatientId: patientId,
        data: fallData(documentId: 'doc_b', namespace: sourceNsB),
      );
      expect(a.runtimeDisplayId, 'PFE_0001');
      expect(b.runtimeDisplayId, 'PFE_0001');
      expect(a.identity.documentId, isNot(b.identity.documentId));
      expect(a.identity.sourceNamespace, isNot(b.identity.sourceNamespace));
      expect(a.record.status, FallConfirmationStatus.dismissed);
    });

    test('rejects invented UTC offsets in timestamps', () {
      expect(
        () => parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: {...windowData(), 'intervalStart': '2026-03-15T10:00:00Z'},
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseNaiveTimestamp('2026-03-15T10:00:00+05:00', 'intervalStart'),
        throwsA(isA<PatientRecordException>()),
      );
    });

    test('millisecond and microsecond fractions survive DateTime conversion', () {
      final ms = parseNaiveTimestamp('2026-03-15T10:00:00.250', 'startTime');
      expect(ms.millisecond, 250);
      expect(ms.microsecond, 0);

      final us = parseNaiveTimestamp('2026-03-15T10:00:00.250123', 'startTime');
      expect(us.millisecond, 250);
      expect(us.microsecond, 123);

      // Short fractions pad; beyond six digits truncates to microsecond precision.
      final short = parseNaiveTimestamp('2026-03-15T10:00:00.5', 'startTime');
      expect(short.millisecond, 500);
      expect(short.microsecond, 0);
      final long = parseNaiveTimestamp(
        '2026-03-15T10:00:00.123456789',
        'startTime',
      );
      expect(long.millisecond, 123);
      expect(long.microsecond, 456);
    });

    test(
      'sub-second activity segment parses and assembles with correct duration',
      () {
        final summary = parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: {
            ...windowData(segmentCount: 1),
            'intervalStart': '2026-03-15T10:00:00.000',
            'intervalEnd': '2026-03-15T10:00:01.000',
          },
        );
        final segment = parseActivitySegmentDocument(
          documentId: 'seg_1',
          expectedPatientId: patientId,
          expectedWindowId: 'win_1',
          data: segmentData(
            id: 'seg_1',
            start: '2026-03-15T10:00:00.100',
            end: '2026-03-15T10:00:00.900',
            activity: 'STANDING',
          ),
        );
        expect(segment.startTimeText, '2026-03-15T10:00:00.100');
        expect(segment.endTimeText, '2026-03-15T10:00:00.900');
        expect(
          segment.record.endTime.difference(segment.record.startTime),
          const Duration(milliseconds: 800),
        );

        final assembled = assembleActivityWindow(
          patientId: patientId,
          windowId: 'win_1',
          summary: summary,
          fetchedSegments: [segment],
          fetchedExtraBeyondCount: false,
        );
        expect(assembled.status, ActivityWindowAssemblyStatus.complete);
        expect(
          assembled.history!.recordedDuration,
          const Duration(milliseconds: 800),
        );
      },
    );

    test('fractional window and segment boundaries compare correctly', () {
      final summary = parseActivityWindowDocument(
        documentId: 'win_1',
        expectedPatientId: patientId,
        data: {
          ...windowData(segmentCount: 1),
          'intervalStart': '2026-03-15T10:00:00.500',
          'intervalEnd': '2026-03-15T10:00:01.500',
        },
      );
      final inside = parseActivitySegmentDocument(
        documentId: 'seg_ok',
        expectedPatientId: patientId,
        expectedWindowId: 'win_1',
        data: segmentData(
          id: 'seg_ok',
          start: '2026-03-15T10:00:00.500',
          end: '2026-03-15T10:00:01.500',
          activity: 'STANDING',
        ),
      );
      expect(
        assembleActivityWindow(
          patientId: patientId,
          windowId: 'win_1',
          summary: summary,
          fetchedSegments: [inside],
          fetchedExtraBeyondCount: false,
        ).status,
        ActivityWindowAssemblyStatus.complete,
      );

      final startsTooEarly = parseActivitySegmentDocument(
        documentId: 'seg_early',
        expectedPatientId: patientId,
        expectedWindowId: 'win_1',
        data: segmentData(
          id: 'seg_early',
          start: '2026-03-15T10:00:00.499',
          end: '2026-03-15T10:00:01.000',
          activity: 'STANDING',
        ),
      );
      expect(
        assembleActivityWindow(
          patientId: patientId,
          windowId: 'win_1',
          summary: summary,
          fetchedSegments: [startsTooEarly],
          fetchedExtraBeyondCount: false,
        ).status,
        ActivityWindowAssemblyStatus.malformedSegments,
      );
    });

    test('fall resolving earlier within the same second is rejected', () {
      expect(
        () => parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: {
            ...fallData(documentId: 'doc_a', namespace: sourceNsA),
            'startedAt': '2026-03-15T10:04:12.500',
            'resolvedAt': '2026-03-15T10:04:12.100',
          },
        ),
        throwsA(isA<PatientRecordException>()),
      );
    });

    test('whole-second timestamps still parse without inventing fractions', () {
      final t = parseNaiveTimestamp('2026-03-15T10:00:00', 'intervalStart');
      expect(t.millisecond, 0);
      expect(t.microsecond, 0);
      final window = parseActivityWindowDocument(
        documentId: 'win_1',
        expectedPatientId: patientId,
        data: windowData(),
      );
      expect(window.intervalStartText, '2026-03-15T10:00:00');
      expect(window.intervalEndText, '2026-03-15T10:05:00');
    });

    test('rejects windowId that does not equal document ID', () {
      expect(
        () => parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: {...windowData(), 'windowId': 'win_other'},
        ),
        throwsA(isA<PatientRecordException>()),
      );
    });

    test('rejects invalid calendar dates and clock components', () {
      expect(
        () => parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: {...windowData(), 'intervalStart': '2026-02-30T10:00:00'},
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: {...windowData(), 'intervalEnd': '2026-03-15T24:00:00'},
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseRiskSnapshotDocument(
          documentId: 'risk_1',
          expectedPatientId: patientId,
          data: {...riskData(), 'calculatedAt': '2026-13-01T10:00:00'},
        ),
        throwsA(isA<PatientRecordException>()),
      );
    });

    test(
      'preserves original naive timestamp strings without inventing timezone',
      () {
        final window = parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: windowData(),
        );
        expect(window.intervalStartText, '2026-03-15T10:00:00');
        expect(window.intervalEndText, '2026-03-15T10:05:00');

        final fall = parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: fallData(documentId: 'doc_a', namespace: sourceNsA),
        );
        expect(fall.record.startedAt, '2026-03-15T10:04:12');
        expect(fall.record.resolvedAt, '2026-03-15T10:04:22');
      },
    );

    test('rejects segmentCount outside 0…499 at parse time', () {
      expect(
        () => parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: windowData(segmentCount: 500),
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: windowData(segmentCount: -1),
        ),
        throwsA(isA<PatientRecordException>()),
      );
    });

    test('rejects inconsistent fall status/action/resolution combinations', () {
      expect(
        () => parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: {
            ...fallData(documentId: 'doc_a', namespace: sourceNsA),
            'resolvedAt': '2026-03-15T10:04:00',
          },
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: {
            ...fallData(documentId: 'doc_a', namespace: sourceNsA),
            'status': 'DISMISSED',
            'confirmationResult': 'CALL_FOR_HELP',
          },
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: {
            'schemaVersion': 1,
            'patientId': patientId,
            'eventId': 'doc_a',
            'sourceNamespace': sourceNsA,
            'sourceRecordKey': 'PFE_0001',
            'runtimeEventId': 'PFE_0001',
            'startedAt': '2026-03-15T10:04:12',
            'status': 'POSSIBLE_FALL',
            'resolvedAt': '2026-03-15T10:04:22',
            'confirmationResult': 'IM_OK',
          },
        ),
        throwsA(isA<PatientRecordException>()),
      );
    });

    test('rejects non-string eventId and invalid probability/count bounds', () {
      expect(
        () => parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: {
            ...fallData(documentId: 'doc_a', namespace: sourceNsA),
            'eventId': 123,
          },
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: {
            ...fallData(documentId: 'doc_a', namespace: sourceNsA),
            'peakFallProbability': 1.5,
          },
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: {
            ...fallData(documentId: 'doc_a', namespace: sourceNsA),
            'peakFallProbability': double.nan,
          },
        ),
        throwsA(isA<PatientRecordException>()),
      );
      expect(
        () => parseFallEventDocument(
          documentId: 'doc_a',
          expectedPatientId: patientId,
          data: {
            ...fallData(documentId: 'doc_a', namespace: sourceNsA),
            'positiveWindowCount': 0,
          },
        ),
        throwsA(isA<PatientRecordException>()),
      );
    });
  });

  group('activity window assembly', () {
    AuthenticatedActivitySegment seg(
      String id,
      String start,
      String end,
      String activity,
    ) {
      return parseActivitySegmentDocument(
        documentId: id,
        expectedPatientId: patientId,
        expectedWindowId: 'win_1',
        data: segmentData(id: id, start: start, end: end, activity: activity),
      );
    }

    test('complete populated window yields history with coverage', () {
      final summary = parseActivityWindowDocument(
        documentId: 'win_1',
        expectedPatientId: patientId,
        data: windowData(segmentCount: 2),
      );
      final assembled = assembleActivityWindow(
        patientId: patientId,
        windowId: 'win_1',
        summary: summary,
        fetchedSegments: [
          seg(
            'seg_1',
            '2026-03-15T10:00:00',
            '2026-03-15T10:02:30',
            'STANDING',
          ),
          seg('seg_2', '2026-03-15T10:02:30', '2026-03-15T10:05:00', 'WALKING'),
        ],
        fetchedExtraBeyondCount: false,
      );
      expect(assembled.status, ActivityWindowAssemblyStatus.complete);
      expect(assembled.history, isNotNull);
      expect(assembled.history!.recordedDuration, isNot(Duration.zero));
      expect(assembled.history!.unrecordedDuration, Duration.zero);
    });

    test(
      'complete zero-segment window is entirely unrecorded, not incomplete',
      () {
        final summary = parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: windowData(segmentCount: 0),
        );
        final assembled = assembleActivityWindow(
          patientId: patientId,
          windowId: 'win_1',
          summary: summary,
          fetchedSegments: const [],
          fetchedExtraBeyondCount: false,
        );
        expect(assembled.status, ActivityWindowAssemblyStatus.complete);
        expect(assembled.history!.segments, isEmpty);
        expect(assembled.history!.recordedDuration, Duration.zero);
        expect(assembled.history!.timeline.single.isGap, isTrue);
      },
    );

    test(
      'missing / incomplete / extra / overlap never yield coverage totals',
      () {
        expect(
          assembleActivityWindow(
            patientId: patientId,
            windowId: 'win_1',
            summary: null,
            fetchedSegments: const [],
            fetchedExtraBeyondCount: false,
          ).history,
          isNull,
        );

        final summary = parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: windowData(segmentCount: 2),
        );
        expect(
          assembleActivityWindow(
            patientId: patientId,
            windowId: 'win_1',
            summary: summary,
            fetchedSegments: [
              seg(
                'seg_1',
                '2026-03-15T10:00:00',
                '2026-03-15T10:02:30',
                'STANDING',
              ),
            ],
            fetchedExtraBeyondCount: false,
          ).status,
          ActivityWindowAssemblyStatus.incomplete,
        );
        expect(
          assembleActivityWindow(
            patientId: patientId,
            windowId: 'win_1',
            summary: summary,
            fetchedSegments: [
              seg(
                'seg_1',
                '2026-03-15T10:00:00',
                '2026-03-15T10:02:30',
                'STANDING',
              ),
              seg(
                'seg_2',
                '2026-03-15T10:02:30',
                '2026-03-15T10:05:00',
                'WALKING',
              ),
            ],
            fetchedExtraBeyondCount: true,
          ).status,
          ActivityWindowAssemblyStatus.incomplete,
        );
        expect(
          assembleActivityWindow(
            patientId: patientId,
            windowId: 'win_1',
            summary: summary,
            fetchedSegments: [
              seg(
                'seg_1',
                '2026-03-15T10:00:00',
                '2026-03-15T10:03:00',
                'STANDING',
              ),
              seg(
                'seg_2',
                '2026-03-15T10:02:00',
                '2026-03-15T10:05:00',
                'WALKING',
              ),
            ],
            fetchedExtraBeyondCount: false,
          ).status,
          ActivityWindowAssemblyStatus.malformedSegments,
        );
      },
    );

    test('segmentFetchLimitForWindow is segmentCount + 1', () {
      expect(segmentFetchLimitForWindow(0), 1);
      expect(segmentFetchLimitForWindow(499), 500);
      expect(
        () => segmentFetchLimitForWindow(500),
        throwsA(isA<PatientRecordException>()),
      );
    });

    test(
      'rejects duplicate logical identity across different document IDs',
      () {
        final summary = parseActivityWindowDocument(
          documentId: 'win_1',
          expectedPatientId: patientId,
          data: windowData(segmentCount: 2),
        );
        final a = parseActivitySegmentDocument(
          documentId: 'seg_doc_a',
          expectedPatientId: patientId,
          expectedWindowId: 'win_1',
          data: segmentData(
            id: 'seg_doc_a',
            start: '2026-03-15T10:00:00',
            end: '2026-03-15T10:02:30',
            activity: 'STANDING',
          ),
        );
        final b = parseActivitySegmentDocument(
          documentId: 'seg_doc_b',
          expectedPatientId: patientId,
          expectedWindowId: 'win_1',
          data: {
            ...segmentData(
              id: 'seg_doc_b',
              start: '2026-03-15T10:02:30',
              end: '2026-03-15T10:05:00',
              activity: 'WALKING',
            ),
            // Same namespace + key as `a`, different document id.
            'sourceRecordKey': a.identity.sourceRecordKey,
            'startTime': '2026-03-15T10:02:30',
            'endTime': '2026-03-15T10:05:00',
            'activity': 'WALKING',
          },
        );
        expect(a.identity.documentId, isNot(b.identity.documentId));
        expect(a.identity.logicalIdentityKey, b.identity.logicalIdentityKey);
        expect(
          assembleActivityWindow(
            patientId: patientId,
            windowId: 'win_1',
            summary: summary,
            fetchedSegments: [a, b],
            fetchedExtraBeyondCount: false,
          ).status,
          ActivityWindowAssemblyStatus.malformedSegments,
        );
      },
    );

    test('allows same runtime key in different namespaces', () {
      final summary = parseActivityWindowDocument(
        documentId: 'win_1',
        expectedPatientId: patientId,
        data: windowData(segmentCount: 2),
      );
      final a = parseActivitySegmentDocument(
        documentId: 'seg_1',
        expectedPatientId: patientId,
        expectedWindowId: 'win_1',
        data: segmentData(
          id: 'seg_1',
          start: '2026-03-15T10:00:00',
          end: '2026-03-15T10:02:30',
          activity: 'STANDING',
          namespace: sourceNsA,
        ),
      );
      final b = parseActivitySegmentDocument(
        documentId: 'seg_2',
        expectedPatientId: patientId,
        expectedWindowId: 'win_1',
        data: {
          ...segmentData(
            id: 'seg_2',
            start: '2026-03-15T10:02:30',
            end: '2026-03-15T10:05:00',
            activity: 'WALKING',
            namespace: sourceNsB,
          ),
          'sourceRecordKey': a.identity.sourceRecordKey,
        },
      );
      expect(a.identity.sourceRecordKey, b.identity.sourceRecordKey);
      expect(a.identity.sourceNamespace, isNot(b.identity.sourceNamespace));
      expect(
        assembleActivityWindow(
          patientId: patientId,
          windowId: 'win_1',
          summary: summary,
          fetchedSegments: [a, b],
          fetchedExtraBeyondCount: false,
        ).status,
        ActivityWindowAssemblyStatus.complete,
      );
    });

    test('rejects summary identity that mismatches assembly scope', () {
      final summary = parseActivityWindowDocument(
        documentId: 'win_1',
        expectedPatientId: patientId,
        data: windowData(segmentCount: 0),
      );
      expect(
        assembleActivityWindow(
          patientId: patientId,
          windowId: 'win_other',
          summary: summary,
          fetchedSegments: const [],
          fetchedExtraBeyondCount: false,
        ).status,
        ActivityWindowAssemblyStatus.malformedWindow,
      );
    });
  });

  group('observations and error mapping', () {
    test('distinguishes confirmed empty / present / malformed', () {
      const missing =
          PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>.missing(
            isFromCache: false,
            hasPendingWrites: false,
          );
      expect(missing.isConfirmedMissing, isTrue);

      const cachedEmpty = PatientRecordListObservation<ActivityWindowSummary>(
        items: [],
        isFromCache: true,
        hasPendingWrites: false,
      );
      expect(cachedEmpty.isConfirmedEmpty, isFalse);
      expect(cachedEmpty.isServerConfirmed, isFalse);

      final assembled = AssembledActivityWindowObservation(
        assembly: AssembledActivityWindow(
          status: ActivityWindowAssemblyStatus.complete,
          patientId: patientId,
          windowId: 'win_1',
        ),
        windowIsFromCache: false,
        windowHasPendingWrites: false,
        segmentsIsFromCache: true,
        segmentsHasPendingWrites: false,
      );
      expect(assembled.isServerConfirmedComplete, isFalse);
    });

    test('permission-denied mapping is preserved', () {
      final mapped = mapFirestorePatientRecordError(
        FirebaseException(plugin: 'firestore', code: 'permission-denied'),
      );
      expect(mapped.code, PatientRecordFailureCode.permissionDenied);
    });

    test('cursor scope mismatch is invalidCursor', () {
      const cursor = PatientRecordPageCursor(
        patientId: 'uid-a',
        scope: 'fallEvents',
        documentId: 'x',
        orderValue: '2026-03-15T10:00:00',
      );
      expect(cursor.matches(patientId: 'uid-b', scope: 'fallEvents'), isFalse);
    });
  });
}
