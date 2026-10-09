import 'dart:async';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_observation.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_service.dart';
import 'package:efrps_mobile/features/patient/data/activity_history_records.dart';
import 'package:efrps_mobile/features/patient/data/patient_fall_event_records.dart';
import 'package:efrps_mobile/features/patient/data/risk_assessment_snapshot.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';

/// Controllable in-memory [PatientRecordService] for widget/unit tests.
class FakePatientRecordService implements PatientRecordService {
  final _windowControllers =
      <
        String,
        StreamController<PatientRecordListObservation<ActivityWindowSummary>>
      >{};
  final _assembledControllers =
      <String, StreamController<AssembledActivityWindowObservation>>{};
  final _riskControllers =
      <
        String,
        StreamController<
          PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>
        >
      >{};
  final _fallListControllers =
      <
        String,
        StreamController<PatientRecordListObservation<AuthenticatedFallEvent>>
      >{};
  final _fallDocControllers =
      <
        String,
        StreamController<
          PatientRecordDocumentObservation<AuthenticatedFallEvent>
        >
      >{};

  final Map<String, PatientRecordListObservation<ActivityWindowSummary>>
  windowPages = {};
  final Map<String, PatientRecordListObservation<ActivityWindowSummary>>
  windowPagesByCursor = {};
  final Map<String, AssembledActivityWindowObservation> assembled = {};
  final Map<String, PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>>
  risks = {};
  final Map<String, PatientRecordListObservation<AuthenticatedFallEvent>>
  fallPages = {};
  final Map<String, List<PatientRecordListObservation<AuthenticatedFallEvent>>>
  fallPageSequencesByCursor = {};
  final Map<String, PatientRecordListObservation<AuthenticatedFallEvent>>
  fallPagesByCursor = {};
  final Map<String, PatientRecordDocumentObservation<AuthenticatedFallEvent>>
  fallDocs = {};

  Object? failWindowsWith;
  Object? failAssembledWith;
  Object? failRiskWith;
  Object? failFallsWith;
  Object? failFallDocWith;

  int windowsWatchCount = 0;
  int assembledWatchCount = 0;
  int riskWatchCount = 0;
  int fallsWatchCount = 0;
  final List<String?> fallCursorRequests = [];
  final List<String?> windowCursorRequests = [];

  String _key(String patientId, [String? extra]) =>
      extra == null ? patientId : '$patientId|$extra';

  void emitWindows(
    String patientId,
    PatientRecordListObservation<ActivityWindowSummary> observation, {
    String? afterDocumentId,
  }) {
    if (afterDocumentId == null) {
      windowPages[patientId] = observation;
      _windowControllers[patientId]?.add(observation);
      return;
    }
    windowPagesByCursor[_key(patientId, afterDocumentId)] = observation;
  }

  void emitAssembled(
    String patientId,
    String windowId,
    AssembledActivityWindowObservation observation,
  ) {
    assembled[_key(patientId, windowId)] = observation;
    _assembledControllers[_key(patientId, windowId)]?.add(observation);
  }

  void emitRisk(
    String patientId,
    PatientRecordDocumentObservation<AuthenticatedRiskSnapshot> observation,
  ) {
    risks[patientId] = observation;
    _riskControllers[patientId]?.add(observation);
  }

  void emitFalls(
    String patientId,
    PatientRecordListObservation<AuthenticatedFallEvent> observation, {
    String? afterDocumentId,
  }) {
    if (afterDocumentId == null) {
      fallPages[patientId] = observation;
      _fallListControllers[patientId]?.add(observation);
      return;
    }
    fallPagesByCursor[_key(patientId, afterDocumentId)] = observation;
  }

  /// Emits a sequence for a cursor page (e.g. cache-first then confirmed).
  void emitFallsSequence(
    String patientId,
    String afterDocumentId,
    List<PatientRecordListObservation<AuthenticatedFallEvent>> sequence,
  ) {
    fallPageSequencesByCursor[_key(patientId, afterDocumentId)] = sequence;
  }

  void emitFallDoc(
    String patientId,
    String documentId,
    PatientRecordDocumentObservation<AuthenticatedFallEvent> observation,
  ) {
    fallDocs[_key(patientId, documentId)] = observation;
    _fallDocControllers[_key(patientId, documentId)]?.add(observation);
  }

  @override
  Stream<PatientRecordListObservation<ActivityWindowSummary>>
  watchActivityWindows({
    required AuthenticatedIdentity identity,
    required String patientId,
    int limit = 20,
    PatientRecordPageCursor? cursor,
  }) {
    windowsWatchCount += 1;
    windowCursorRequests.add(cursor?.documentId);
    if (failWindowsWith != null) {
      return Stream.error(failWindowsWith!);
    }
    if (cursor != null) {
      final paged = windowPagesByCursor[_key(patientId, cursor.documentId)];
      return Stream.value(
        paged ??
            const PatientRecordListObservation<ActivityWindowSummary>(
              items: [],
              isFromCache: false,
              hasPendingWrites: false,
            ),
      );
    }
    final controller = _windowControllers.putIfAbsent(
      patientId,
      () => StreamController.broadcast(),
    );
    scheduleMicrotask(() {
      final existing = windowPages[patientId];
      if (existing != null) {
        controller.add(existing);
      } else {
        controller.add(
          const PatientRecordListObservation<ActivityWindowSummary>(
            items: [],
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );
      }
    });
    return controller.stream;
  }

  @override
  Stream<AssembledActivityWindowObservation> watchAssembledActivityWindow({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String windowId,
  }) {
    assembledWatchCount += 1;
    if (failAssembledWith != null) {
      return Stream.error(failAssembledWith!);
    }
    final key = _key(patientId, windowId);
    final controller = _assembledControllers.putIfAbsent(
      key,
      () => StreamController.broadcast(),
    );
    scheduleMicrotask(() {
      final existing = assembled[key];
      if (existing != null) {
        controller.add(existing);
      }
    });
    return controller.stream;
  }

  @override
  Stream<PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>>
  watchLatestRiskSnapshot({
    required AuthenticatedIdentity identity,
    required String patientId,
  }) {
    riskWatchCount += 1;
    if (failRiskWith != null) {
      return Stream.error(failRiskWith!);
    }
    final controller = _riskControllers.putIfAbsent(
      patientId,
      () => StreamController.broadcast(),
    );
    scheduleMicrotask(() {
      final existing = risks[patientId];
      if (existing != null) {
        controller.add(existing);
      } else {
        controller.add(
          const PatientRecordDocumentObservation<
            AuthenticatedRiskSnapshot
          >.missing(isFromCache: false, hasPendingWrites: false),
        );
      }
    });
    return controller.stream;
  }

  @override
  Stream<PatientRecordListObservation<AuthenticatedFallEvent>> watchFallEvents({
    required AuthenticatedIdentity identity,
    required String patientId,
    int limit = 20,
    PatientRecordPageCursor? cursor,
  }) {
    fallsWatchCount += 1;
    fallCursorRequests.add(cursor?.documentId);
    if (failFallsWith != null) {
      return Stream.error(failFallsWith!);
    }
    if (cursor != null) {
      final key = _key(patientId, cursor.documentId);
      final sequence = fallPageSequencesByCursor[key];
      if (sequence != null && sequence.isNotEmpty) {
        // Emit sequentially so tests can observe cache-only before confirmed.
        final controller =
            StreamController<
              PatientRecordListObservation<AuthenticatedFallEvent>
            >();
        scheduleMicrotask(() async {
          for (final observation in sequence) {
            if (controller.isClosed) {
              return;
            }
            controller.add(observation);
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          await controller.close();
        });
        return controller.stream;
      }
      final paged = fallPagesByCursor[key];
      return Stream.value(
        paged ??
            const PatientRecordListObservation<AuthenticatedFallEvent>(
              items: [],
              isFromCache: false,
              hasPendingWrites: false,
            ),
      );
    }
    final controller = _fallListControllers.putIfAbsent(
      patientId,
      () => StreamController.broadcast(),
    );
    scheduleMicrotask(() {
      final existing = fallPages[patientId];
      if (existing != null) {
        controller.add(existing);
      } else {
        controller.add(
          const PatientRecordListObservation<AuthenticatedFallEvent>(
            items: [],
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );
      }
    });
    return controller.stream;
  }

  @override
  Stream<PatientRecordDocumentObservation<AuthenticatedFallEvent>>
  watchFallEvent({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String documentId,
  }) {
    if (failFallDocWith != null) {
      return Stream.error(failFallDocWith!);
    }
    final key = _key(patientId, documentId);
    final controller = _fallDocControllers.putIfAbsent(
      key,
      () => StreamController.broadcast(),
    );
    scheduleMicrotask(() {
      final existing = fallDocs[key];
      if (existing != null) {
        controller.add(existing);
      } else {
        controller.add(
          const PatientRecordDocumentObservation<
            AuthenticatedFallEvent
          >.missing(isFromCache: false, hasPendingWrites: false),
        );
      }
    });
    return controller.stream;
  }

  Future<void> dispose() async {
    for (final c in [
      ..._windowControllers.values,
      ..._assembledControllers.values,
      ..._riskControllers.values,
      ..._fallListControllers.values,
      ..._fallDocControllers.values,
    ]) {
      await c.close();
    }
  }
}

ActivityWindowSummary fakeWindowSummary({
  required String patientId,
  String windowId = 'win_1',
  int segmentCount = 0,
  bool finalized = true,
}) {
  return ActivityWindowSummary(
    identity: PatientRecordIdentity(
      documentId: windowId,
      sourceNamespace: 'test:epoch_1',
      sourceRecordKey: 'win|$windowId',
    ),
    patientId: patientId,
    windowId: windowId,
    finalized: finalized,
    intervalStartText: '2026-03-15T10:00:00',
    intervalEndText: '2026-03-15T10:05:00',
    segmentCount: segmentCount,
  );
}

AssembledActivityWindowObservation fakeCompleteZeroWindow({
  required String patientId,
  String windowId = 'win_1',
}) {
  final summary = fakeWindowSummary(patientId: patientId, windowId: windowId);
  return AssembledActivityWindowObservation(
    assembly: AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.complete,
      patientId: patientId,
      windowId: windowId,
      summary: summary,
      history: ActivityHistoryRecord(
        patientId: patientId,
        intervalStart: DateTime(2026, 3, 15, 10),
        intervalEnd: DateTime(2026, 3, 15, 10, 5),
        segments: const [],
      ),
    ),
    windowIsFromCache: false,
    windowHasPendingWrites: false,
    segmentsIsFromCache: false,
    segmentsHasPendingWrites: false,
  );
}

AssembledActivityWindowObservation fakePopulatedWindow({
  required String patientId,
  String windowId = 'win_1',
}) {
  final summary = fakeWindowSummary(
    patientId: patientId,
    windowId: windowId,
    segmentCount: 1,
  );
  return AssembledActivityWindowObservation(
    assembly: AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.complete,
      patientId: patientId,
      windowId: windowId,
      summary: summary,
      history: ActivityHistoryRecord(
        patientId: patientId,
        intervalStart: DateTime(2026, 3, 15, 10),
        intervalEnd: DateTime(2026, 3, 15, 10, 5),
        segments: [
          ActivitySegmentRecord(
            activity: 'SITTING',
            startTime: DateTime(2026, 3, 15, 10),
            endTime: DateTime(2026, 3, 15, 10, 5),
          ),
        ],
      ),
    ),
    windowIsFromCache: false,
    windowHasPendingWrites: false,
    segmentsIsFromCache: false,
    segmentsHasPendingWrites: false,
  );
}

AuthenticatedRiskSnapshot fakeRisk({required String patientId}) {
  return AuthenticatedRiskSnapshot(
    identity: PatientRecordIdentity(
      documentId: 'risk_1',
      sourceNamespace: 'test:epoch_1',
      sourceRecordKey: 'risk|1',
    ),
    snapshot: RiskAssessmentSnapshot(
      patientId: patientId,
      calculatedAt: '2026-03-15T10:05:00',
      rawScore: 10,
      finalScore: 10,
      riskLevel: 'LOW',
      recentSeriousFallEvent: const RiskComponentReading(
        points: 0,
        maximum: 40,
      ),
      persistentShuffling: const RiskComponentReading(
        points: 0,
        maximum: 25,
        available: false,
      ),
      possibleFallFrequency: const RiskComponentReading(points: 0, maximum: 15),
      mobilityDecline: const RiskComponentReading(
        points: 0,
        maximum: 20,
        available: false,
      ),
      safetyOverrides: const [],
      reasons: const ['Synthetic low-risk fixture.'],
      baselineAvailable: false,
      validBaselineDays: 0,
      currentDayValid: false,
      currentActiveRatio: null,
    ),
  );
}

AuthenticatedFallEvent fakeFall({
  required String patientId,
  required String documentId,
  required String namespace,
  String runtimeKey = 'PFE_0001',
  String startedAt = '2026-03-15T10:04:12',
  String resolvedAt = '2026-03-15T10:04:22',
}) {
  return AuthenticatedFallEvent(
    identity: PatientRecordIdentity(
      documentId: documentId,
      sourceNamespace: namespace,
      sourceRecordKey: runtimeKey,
    ),
    patientId: patientId,
    record: PatientFallEventRecord(
      eventId: runtimeKey,
      startedAt: startedAt,
      resolvedAt: resolvedAt,
      status: FallConfirmationStatus.dismissed,
      confirmationResult: FallConfirmationAction.imOk,
    ),
  );
}
