import '../../features/patient/data/activity_history_records.dart';
import 'patient_record_errors.dart';
import 'patient_record_models.dart';
import 'patient_record_schema.dart';

/// Assembles a finalized activity window from a window document and segment
/// query results per `backend/PATIENT_RECORDS.md`.
///
/// A valid finalized window with [ActivityWindowSummary.segmentCount] `0` is
/// **complete**: recorded time is zero and the interval is entirely unrecorded
/// (consistent with [ActivityHistoryRecord.timeline]). That is distinct from a
/// missing or incomplete window. No activity or healthy state is inferred.
AssembledActivityWindow assembleActivityWindow({
  required String patientId,
  required String windowId,
  required ActivityWindowSummary? summary,
  required List<AuthenticatedActivitySegment> fetchedSegments,
  required bool fetchedExtraBeyondCount,
}) {
  if (summary == null) {
    return AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.missing,
      patientId: patientId,
      windowId: windowId,
      detail: 'Activity window document is missing.',
    );
  }

  if (summary.patientId != patientId || summary.windowId != windowId) {
    return AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.malformedWindow,
      patientId: patientId,
      windowId: windowId,
      summary: summary,
      detail: 'Window summary identity does not match assembly scope.',
    );
  }

  if (!summary.finalized) {
    return AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.notFinalized,
      patientId: patientId,
      windowId: windowId,
      summary: summary,
      detail: 'Activity window is not finalized.',
    );
  }

  final count = summary.segmentCount;
  if (count < 0 || count > PatientRecordQueryLimits.maxSegmentsPerWindow) {
    return AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.malformedWindow,
      patientId: patientId,
      windowId: windowId,
      summary: summary,
      detail:
          'segmentCount must be between 0 and ${PatientRecordQueryLimits.maxSegmentsPerWindow}.',
    );
  }

  if (fetchedExtraBeyondCount || fetchedSegments.length > count) {
    return AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.incomplete,
      patientId: patientId,
      windowId: windowId,
      summary: summary,
      segments: List.unmodifiable(fetchedSegments),
      detail: 'Unexpected extra segment documents for this window.',
    );
  }

  if (fetchedSegments.length < count) {
    return AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.incomplete,
      patientId: patientId,
      windowId: windowId,
      summary: summary,
      segments: List.unmodifiable(fetchedSegments),
      detail: 'Fewer segments returned than segmentCount.',
    );
  }

  // Exactly `count` documents (including zero).
  // Logical uniqueness is (sourceNamespace, sourceRecordKey) even when
  // document IDs differ. Same runtime key in different namespaces is allowed.
  final seenDocIds = <String>{};
  final seenLogicalIdentities = <String>{};
  DateTime? previousEnd;
  final intervalStart = DateTime.parse(summary.intervalStartText);
  final intervalEnd = DateTime.parse(summary.intervalEndText);
  final ordered = List<AuthenticatedActivitySegment>.of(fetchedSegments)
    ..sort((a, b) => a.record.startTime.compareTo(b.record.startTime));

  for (final segment in ordered) {
    if (segment.patientId != patientId || segment.windowId != windowId) {
      return AssembledActivityWindow(
        status: ActivityWindowAssemblyStatus.malformedSegments,
        patientId: patientId,
        windowId: windowId,
        summary: summary,
        segments: List.unmodifiable(fetchedSegments),
        detail: 'Segment ownership or window membership mismatch.',
      );
    }
    if (!seenDocIds.add(segment.identity.documentId) ||
        !seenLogicalIdentities.add(segment.identity.logicalIdentityKey)) {
      return AssembledActivityWindow(
        status: ActivityWindowAssemblyStatus.malformedSegments,
        patientId: patientId,
        windowId: windowId,
        summary: summary,
        segments: List.unmodifiable(fetchedSegments),
        detail: 'Duplicate segment identity in window result.',
      );
    }
    final record = segment.record;
    if (record.startTime.isBefore(intervalStart) ||
        record.endTime.isAfter(intervalEnd)) {
      return AssembledActivityWindow(
        status: ActivityWindowAssemblyStatus.malformedSegments,
        patientId: patientId,
        windowId: windowId,
        summary: summary,
        segments: List.unmodifiable(fetchedSegments),
        detail: 'Segment lies outside the window interval.',
      );
    }
    if (previousEnd != null && record.startTime.isBefore(previousEnd)) {
      return AssembledActivityWindow(
        status: ActivityWindowAssemblyStatus.malformedSegments,
        patientId: patientId,
        windowId: windowId,
        summary: summary,
        segments: List.unmodifiable(fetchedSegments),
        detail: 'Segments overlap or are out of order.',
      );
    }
    previousEnd = record.endTime;
  }

  if (ordered.length != count) {
    return AssembledActivityWindow(
      status: ActivityWindowAssemblyStatus.incomplete,
      patientId: patientId,
      windowId: windowId,
      summary: summary,
      segments: List.unmodifiable(fetchedSegments),
      detail: 'Segment count mismatch after validation.',
    );
  }

  return AssembledActivityWindow(
    status: ActivityWindowAssemblyStatus.complete,
    patientId: patientId,
    windowId: windowId,
    summary: summary,
    history: ActivityHistoryRecord(
      patientId: patientId,
      intervalStart: intervalStart,
      intervalEnd: intervalEnd,
      segments: [for (final segment in ordered) segment.record],
    ),
    segments: List.unmodifiable(ordered),
  );
}

/// Builds the segment query limit for a finalized window (`segmentCount + 1`).
int segmentFetchLimitForWindow(int segmentCount) {
  if (segmentCount < 0 ||
      segmentCount > PatientRecordQueryLimits.maxSegmentsPerWindow) {
    throw PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'segmentCount must be between 0 and ${PatientRecordQueryLimits.maxSegmentsPerWindow}.',
    );
  }
  final limit = segmentCount + 1;
  if (limit > PatientRecordQueryLimits.activitySegmentsMax) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Segment fetch limit exceeds rules maximum.',
    );
  }
  return limit;
}
