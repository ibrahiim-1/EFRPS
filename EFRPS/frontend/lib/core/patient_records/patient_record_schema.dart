/// Firestore paths, field names, and rules-aligned limits for patient records.
///
/// Contract source: `backend/PATIENT_RECORDS.md` (LOCAL rules Stage 0).
library;

abstract final class PatientRecordPaths {
  static const String patients = 'patients';
  static const String activityWindows = 'activityWindows';
  static const String activitySegments = 'activitySegments';
  static const String riskSnapshots = 'riskSnapshots';
  static const String fallEvents = 'fallEvents';

  static String patientRoot(String patientId) => '$patients/$patientId';

  static String activityWindowsCollection(String patientId) =>
      '${patientRoot(patientId)}/$activityWindows';

  static String activitySegmentsCollection(String patientId) =>
      '${patientRoot(patientId)}/$activitySegments';

  static String riskSnapshotsCollection(String patientId) =>
      '${patientRoot(patientId)}/$riskSnapshots';

  static String fallEventsCollection(String patientId) =>
      '${patientRoot(patientId)}/$fallEvents';

  static String activityWindowDoc(String patientId, String windowId) =>
      '${activityWindowsCollection(patientId)}/$windowId';

  static String activitySegmentDoc(String patientId, String segmentId) =>
      '${activitySegmentsCollection(patientId)}/$segmentId';

  static String riskSnapshotDoc(String patientId, String snapshotId) =>
      '${riskSnapshotsCollection(patientId)}/$snapshotId';

  static String fallEventDoc(String patientId, String documentId) =>
      '${fallEventsCollection(patientId)}/$documentId';
}

abstract final class PatientRecordFields {
  static const String schemaVersion = 'schemaVersion';
  static const String patientId = 'patientId';
  static const String sourceNamespace = 'sourceNamespace';
  static const String sourceRecordKey = 'sourceRecordKey';
  static const String receivedAt = 'receivedAt';

  static const String windowId = 'windowId';
  static const String finalized = 'finalized';
  static const String intervalStart = 'intervalStart';
  static const String intervalEnd = 'intervalEnd';
  static const String segmentCount = 'segmentCount';
  static const String source = 'source';

  static const String segmentId = 'segmentId';
  static const String startTime = 'startTime';
  static const String endTime = 'endTime';
  static const String activity = 'activity';

  static const String snapshotId = 'snapshotId';
  static const String calculatedAt = 'calculatedAt';
  static const String risk = 'risk';
  static const String mobilityInputs = 'mobility_inputs';
  static const String shufflingInputs = 'shuffling_inputs';
  static const String totalFallEvents = 'total_fall_events';

  static const String eventId = 'eventId';
  static const String runtimeEventId = 'runtimeEventId';
  static const String startedAt = 'startedAt';
  static const String resolvedAt = 'resolvedAt';
  static const String status = 'status';
  static const String confirmationResult = 'confirmationResult';
  static const String peakFallProbability = 'peakFallProbability';
  static const String positiveWindowCount = 'positiveWindowCount';

  static const int supportedSchemaVersion = 1;
}

abstract final class PatientRecordQueryLimits {
  static const int activityWindowsMax = 20;
  static const int activitySegmentsMax = 500;
  static const int riskSnapshotsMax = 5;
  static const int fallEventsMax = 20;

  /// Latest risk UI fetch uses a single document.
  static const int latestRiskLimit = 1;

  /// Maximum segments allowed on a finalized window (reader contract).
  static const int maxSegmentsPerWindow = 499;
}
