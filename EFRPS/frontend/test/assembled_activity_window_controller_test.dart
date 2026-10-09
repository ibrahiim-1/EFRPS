/// Controllable-boundary tests for assembled activity-window lifecycle.
///
/// These exercise the production [AssembledActivityWindowController] via
/// injectable [PatientRecordDocFrame] / [PatientRecordQueryFrame] streams
/// (the same frames [FirestorePatientRecordService] builds from SDK snapshots).
///
/// Classification:
/// - **Pure unit** — parser / assembly tests in `patient_record_parsing_test.dart`
/// - **Controlled adapter** — this file (lifecycle / error invalidation)
/// - **SDK-double** — `firestore_patient_record_adapter_test.dart` (FakeFirebaseFirestore)
/// - **JS emulator** — `backend/test/patient_records_rules.test.js` (auth + pagination)
///
/// Remaining Dart SDK integration gap: equal-timestamp multi-page ordering via
/// real `startAfterDocument` is proven in the JS emulator, not FakeFirebaseFirestore.
library;

import 'dart:async';

import 'package:efrps_mobile/core/patient_records/assembled_activity_window_controller.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_errors.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_firestore_access.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_observation.dart';
import 'package:flutter_test/flutter_test.dart';

const patientId = 'uid-patient';
const windowId = 'win_1';
const ns = 'install_a:epoch_1';

Map<String, dynamic> windowPayload({
  int segmentCount = 1,
  bool finalized = true,
  String? source,
}) {
  return {
    'schemaVersion': 1,
    'patientId': patientId,
    'windowId': windowId,
    'sourceNamespace': ns,
    'sourceRecordKey': 'win|$windowId',
    'finalized': finalized,
    'intervalStart': '2026-03-15T10:00:00',
    'intervalEnd': '2026-03-15T10:05:00',
    'segmentCount': segmentCount,
    'source': ?source,
  };
}

Map<String, dynamic> segmentPayload({
  required String id,
  String start = '2026-03-15T10:00:00',
  String end = '2026-03-15T10:05:00',
  String activity = 'STANDING',
}) {
  return {
    'schemaVersion': 1,
    'patientId': patientId,
    'segmentId': id,
    'windowId': windowId,
    'sourceNamespace': ns,
    'sourceRecordKey': '$start|$end|$activity',
    'startTime': start,
    'endTime': end,
    'activity': activity,
    'source': 'EFRPS_DECISION_LAYER',
  };
}

PatientRecordDocFrame windowFrame({
  Map<String, dynamic>? data,
  bool exists = true,
  bool isFromCache = false,
  bool hasPendingWrites = false,
}) {
  return PatientRecordDocFrame(
    id: windowId,
    exists: exists,
    data: exists ? (data ?? windowPayload()) : null,
    isFromCache: isFromCache,
    hasPendingWrites: hasPendingWrites,
  );
}

PatientRecordQueryFrame segmentsFrame({
  List<PatientRecordDocFrame> docs = const [],
  bool isFromCache = false,
  bool hasPendingWrites = false,
}) {
  return PatientRecordQueryFrame(
    docs: docs,
    isFromCache: isFromCache,
    hasPendingWrites: hasPendingWrites,
  );
}

PatientRecordDocFrame segmentDoc(String id, {Map<String, dynamic>? data}) {
  return PatientRecordDocFrame(
    id: id,
    exists: true,
    data: data ?? segmentPayload(id: id),
    isFromCache: false,
    hasPendingWrites: false,
  );
}

void main() {
  group('AssembledActivityWindowController lifecycle', () {
    test('never-listened stream starts no underlying listeners', () {
      var windowWatches = 0;
      var segmentWatches = 0;
      final controller = AssembledActivityWindowController(
        patientId: patientId,
        windowId: windowId,
        watchWindow: () {
          windowWatches += 1;
          return const Stream.empty();
        },
        watchSegments: (_) {
          segmentWatches += 1;
          return const Stream.empty();
        },
      );
      // Constructing / holding the stream must not start work.
      expect(controller.stream, isNotNull);
      expect(controller.didStart, isFalse);
      expect(windowWatches, 0);
      expect(segmentWatches, 0);
      expect(controller.hasWindowSubscription, isFalse);
    });

    test(
      'window error then segment update cannot restore stale completeness',
      () async {
        final windowCtrl = StreamController<PatientRecordDocFrame>.broadcast();
        final segmentsCtrl =
            StreamController<PatientRecordQueryFrame>.broadcast();
        var staleSegmentDeliveries = 0;
        final assembled = AssembledActivityWindowController(
          patientId: patientId,
          windowId: windowId,
          watchWindow: () => windowCtrl.stream,
          watchSegments: (_) => segmentsCtrl.stream.map((frame) {
            staleSegmentDeliveries += 1;
            return frame;
          }),
        );

        final errors = <Object>[];
        final observations = <AssembledActivityWindowObservation>[];
        final sub = assembled.stream.listen(
          observations.add,
          onError: errors.add,
        );

        windowCtrl.add(windowFrame(data: windowPayload(segmentCount: 1)));
        await Future<void>.delayed(Duration.zero);
        expect(assembled.hasSegmentSubscription, isTrue);

        segmentsCtrl.add(segmentsFrame(docs: [segmentDoc('seg_1')]));
        await Future<void>.delayed(Duration.zero);
        expect(observations.any((o) => o.assembly.isComplete), isTrue);
        expect(staleSegmentDeliveries, 1);

        windowCtrl.addError(
          PatientRecordException(
            PatientRecordFailureCode.permissionDenied,
            'denied',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(errors, isNotEmpty);
        expect(
          errors.last,
          isA<PatientRecordException>().having(
            (e) => e.code,
            'code',
            PatientRecordFailureCode.permissionDenied,
          ),
        );
        expect(assembled.hasSegmentSubscription, isFalse);

        final completeBefore = observations
            .where((o) => o.assembly.isComplete)
            .length;
        // Stale segment event after window failure must not restore success.
        segmentsCtrl.add(segmentsFrame(docs: [segmentDoc('seg_1')]));
        await Future<void>.delayed(Duration.zero);
        expect(staleSegmentDeliveries, 1);
        expect(
          observations.where((o) => o.assembly.isComplete).length,
          completeBefore,
        );

        await sub.cancel();
        await windowCtrl.close();
        await segmentsCtrl.close();
      },
    );

    test(
      'segment error invalidates completeness; later window metadata alone cannot succeed',
      () async {
        final windowCtrl = StreamController<PatientRecordDocFrame>();
        final segmentsCtrl = StreamController<PatientRecordQueryFrame>();
        var segmentBindCount = 0;
        final assembled = AssembledActivityWindowController(
          patientId: patientId,
          windowId: windowId,
          watchWindow: () => windowCtrl.stream,
          watchSegments: (_) {
            segmentBindCount += 1;
            return segmentsCtrl.stream;
          },
        );

        final errors = <Object>[];
        final observations = <AssembledActivityWindowObservation>[];
        final sub = assembled.stream.listen(
          observations.add,
          onError: errors.add,
        );

        windowCtrl.add(windowFrame(data: windowPayload(segmentCount: 1)));
        await Future<void>.delayed(Duration.zero);
        segmentsCtrl.add(segmentsFrame(docs: [segmentDoc('seg_1')]));
        await Future<void>.delayed(Duration.zero);
        expect(observations.last.assembly.isComplete, isTrue);

        segmentsCtrl.addError(
          PatientRecordException(
            PatientRecordFailureCode.permissionDenied,
            'segments denied',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(errors, isNotEmpty);

        final completeBefore = observations
            .where((o) => o.assembly.isComplete)
            .length;
        // Metadata-only window change (same segmentCount) must not rebind or
        // assemble success from retained segments (cleared on failure).
        windowCtrl.add(
          windowFrame(
            data: windowPayload(
              segmentCount: 1,
              source: 'EFRPS_DECISION_LAYER',
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(segmentBindCount, 1);
        expect(
          observations.where((o) => o.assembly.isComplete).length,
          completeBefore,
        );

        await sub.cancel();
        await windowCtrl.close();
        await segmentsCtrl.close();
      },
    );

    test(
      'query rebinding clears stale segment snapshot before new results',
      () async {
        final windowCtrl = StreamController<PatientRecordDocFrame>();
        final segmentsByLimit =
            <int, StreamController<PatientRecordQueryFrame>>{};
        final assembled = AssembledActivityWindowController(
          patientId: patientId,
          windowId: windowId,
          watchWindow: () => windowCtrl.stream,
          watchSegments: (limit) {
            final ctrl = StreamController<PatientRecordQueryFrame>();
            segmentsByLimit[limit] = ctrl;
            return ctrl.stream;
          },
        );

        final observations = <AssembledActivityWindowObservation>[];
        final sub = assembled.stream.listen(observations.add);

        windowCtrl.add(windowFrame(data: windowPayload(segmentCount: 1)));
        await Future<void>.delayed(Duration.zero);
        expect(assembled.boundFetchLimit, 2);
        segmentsByLimit[2]!.add(segmentsFrame(docs: [segmentDoc('seg_1')]));
        await Future<void>.delayed(Duration.zero);
        expect(observations.last.assembly.isComplete, isTrue);

        // Change segmentCount → new fetch limit; old snapshot must not complete.
        windowCtrl.add(windowFrame(data: windowPayload(segmentCount: 2)));
        await Future<void>.delayed(Duration.zero);
        expect(assembled.boundFetchLimit, 3);
        expect(assembled.hasSegmentSubscription, isTrue);
        // No emission with complete until fresh segment frame for limit 3.
        expect(
          observations.where((o) => o.assembly.summary?.segmentCount == 2),
          isEmpty,
        );

        segmentsByLimit[3]!.add(
          segmentsFrame(
            docs: [
              segmentDoc(
                'seg_1',
                data: segmentPayload(
                  id: 'seg_1',
                  start: '2026-03-15T10:00:00',
                  end: '2026-03-15T10:02:30',
                ),
              ),
              segmentDoc(
                'seg_2',
                data: segmentPayload(
                  id: 'seg_2',
                  start: '2026-03-15T10:02:30',
                  end: '2026-03-15T10:05:00',
                  activity: 'WALKING',
                ),
              ),
            ],
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(observations.last.assembly.isComplete, isTrue);
        expect(observations.last.assembly.summary!.segmentCount, 2);

        await sub.cancel();
        await windowCtrl.close();
        for (final ctrl in segmentsByLimit.values) {
          await ctrl.close();
        }
      },
    );

    test(
      'missing / malformed / unfinalized windows stop segment watching',
      () async {
        final windowCtrl = StreamController<PatientRecordDocFrame>();
        var segmentBinds = 0;
        final assembled = AssembledActivityWindowController(
          patientId: patientId,
          windowId: windowId,
          watchWindow: () => windowCtrl.stream,
          watchSegments: (_) {
            segmentBinds += 1;
            return Stream.value(segmentsFrame());
          },
        );

        final observations = <AssembledActivityWindowObservation>[];
        final sub = assembled.stream.listen(observations.add);

        windowCtrl.add(windowFrame(data: windowPayload(segmentCount: 0)));
        await Future<void>.delayed(Duration.zero);
        expect(segmentBinds, 1);
        expect(assembled.hasSegmentSubscription, isTrue);

        windowCtrl.add(windowFrame(exists: false));
        await Future<void>.delayed(Duration.zero);
        expect(assembled.hasSegmentSubscription, isFalse);
        expect(
          observations.last.assembly.status,
          ActivityWindowAssemblyStatus.missing,
        );

        windowCtrl.add(
          windowFrame(data: windowPayload(segmentCount: 0, finalized: false)),
        );
        await Future<void>.delayed(Duration.zero);
        expect(assembled.hasSegmentSubscription, isFalse);
        expect(
          observations.last.assembly.status,
          ActivityWindowAssemblyStatus.notFinalized,
        );

        windowCtrl.add(
          windowFrame(
            data: {...windowPayload(segmentCount: 0), 'windowId': 'other_win'},
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(assembled.hasSegmentSubscription, isFalse);
        expect(
          observations.last.assembly.status,
          ActivityWindowAssemblyStatus.malformedWindow,
        );

        await sub.cancel();
        await windowCtrl.close();
      },
    );

    test(
      'metadata-only window changes do not restart an unchanged segment query',
      () async {
        final windowCtrl = StreamController<PatientRecordDocFrame>();
        var segmentBinds = 0;
        final segmentsCtrl = StreamController<PatientRecordQueryFrame>();
        final assembled = AssembledActivityWindowController(
          patientId: patientId,
          windowId: windowId,
          watchWindow: () => windowCtrl.stream,
          watchSegments: (_) {
            segmentBinds += 1;
            return segmentsCtrl.stream;
          },
        );

        final sub = assembled.stream.listen((_) {});
        windowCtrl.add(windowFrame(data: windowPayload(segmentCount: 1)));
        await Future<void>.delayed(Duration.zero);
        expect(segmentBinds, 1);

        windowCtrl.add(
          windowFrame(
            data: windowPayload(
              segmentCount: 1,
              source: 'EFRPS_DECISION_LAYER',
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(segmentBinds, 1);
        expect(assembled.boundFetchLimit, 2);

        await sub.cancel();
        await windowCtrl.close();
        await segmentsCtrl.close();
      },
    );

    test('cancellation leaves no active listeners', () async {
      final windowCtrl = StreamController<PatientRecordDocFrame>();
      final segmentsCtrl = StreamController<PatientRecordQueryFrame>();
      final assembled = AssembledActivityWindowController(
        patientId: patientId,
        windowId: windowId,
        watchWindow: () => windowCtrl.stream,
        watchSegments: (_) => segmentsCtrl.stream,
      );

      final sub = assembled.stream.listen((_) {});
      windowCtrl.add(windowFrame(data: windowPayload(segmentCount: 1)));
      await Future<void>.delayed(Duration.zero);
      expect(assembled.hasWindowSubscription, isTrue);
      expect(assembled.hasSegmentSubscription, isTrue);

      await sub.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(assembled.hasWindowSubscription, isFalse);
      expect(assembled.hasSegmentSubscription, isFalse);
      expect(assembled.boundFetchLimit, isNull);

      await windowCtrl.close();
      await segmentsCtrl.close();
    });

    test(
      'cache or pending-write metadata from either source blocks server-confirmed completeness',
      () async {
        final windowCtrl = StreamController<PatientRecordDocFrame>();
        final segmentsCtrl = StreamController<PatientRecordQueryFrame>();
        final assembled = AssembledActivityWindowController(
          patientId: patientId,
          windowId: windowId,
          watchWindow: () => windowCtrl.stream,
          watchSegments: (_) => segmentsCtrl.stream,
        );

        AssembledActivityWindowObservation? latest;
        final sub = assembled.stream.listen((o) => latest = o);

        windowCtrl.add(
          windowFrame(data: windowPayload(segmentCount: 1), isFromCache: true),
        );
        await Future<void>.delayed(Duration.zero);
        segmentsCtrl.add(segmentsFrame(docs: [segmentDoc('seg_1')]));
        await Future<void>.delayed(Duration.zero);
        expect(latest!.assembly.isComplete, isTrue);
        expect(latest!.isServerConfirmedComplete, isFalse);

        windowCtrl.add(windowFrame(data: windowPayload(segmentCount: 1)));
        await Future<void>.delayed(Duration.zero);
        segmentsCtrl.add(
          segmentsFrame(docs: [segmentDoc('seg_1')], hasPendingWrites: true),
        );
        await Future<void>.delayed(Duration.zero);
        expect(latest!.assembly.isComplete, isTrue);
        expect(latest!.isServerConfirmedComplete, isFalse);

        segmentsCtrl.add(segmentsFrame(docs: [segmentDoc('seg_1')]));
        await Future<void>.delayed(Duration.zero);
        expect(latest!.isServerConfirmedComplete, isTrue);

        await sub.cancel();
        await windowCtrl.close();
        await segmentsCtrl.close();
      },
    );
  });
}
