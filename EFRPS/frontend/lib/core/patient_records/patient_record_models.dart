import 'package:flutter/foundation.dart';

import '../../features/patient/data/activity_history_records.dart';
import '../../features/patient/data/patient_fall_event_records.dart';
import '../../features/patient/data/risk_assessment_snapshot.dart';

/// Durable Firestore identity for a clinical record document.
///
/// [sourceNamespace] includes the allocation epoch. [sourceRecordKey] is the
/// runtime key within that namespace (e.g. `PFE_0001`). Two equal runtime keys
/// from different namespaces are distinct records.
///
/// Equality includes [documentId]. Assembly and listing completeness must also
/// reject duplicate `(sourceNamespace, sourceRecordKey)` pairs when document
/// IDs differ (see [logicalIdentityKey]).
@immutable
class PatientRecordIdentity {
  const PatientRecordIdentity({
    required this.documentId,
    required this.sourceNamespace,
    required this.sourceRecordKey,
  });

  final String documentId;
  final String sourceNamespace;
  final String sourceRecordKey;

  /// Logical identity within a patient collection, independent of document id.
  String get logicalIdentityKey => '$sourceNamespace\u0000$sourceRecordKey';

  @override
  bool operator ==(Object other) {
    return other is PatientRecordIdentity &&
        other.documentId == documentId &&
        other.sourceNamespace == sourceNamespace &&
        other.sourceRecordKey == sourceRecordKey;
  }

  @override
  int get hashCode => Object.hash(documentId, sourceNamespace, sourceRecordKey);
}

/// Discovery row for a finalized (or candidate) activity window document.
@immutable
class ActivityWindowSummary {
  const ActivityWindowSummary({
    required this.identity,
    required this.patientId,
    required this.windowId,
    required this.finalized,
    required this.intervalStartText,
    required this.intervalEndText,
    required this.segmentCount,
    this.source,
  });

  final PatientRecordIdentity identity;
  final String patientId;
  final String windowId;
  final bool finalized;

  /// Naive monitoring-clock strings (not reinterpreted as UTC).
  final String intervalStartText;
  final String intervalEndText;
  final int segmentCount;
  final String? source;
}

/// One parsed segment with durable identity and window membership.
@immutable
class AuthenticatedActivitySegment {
  const AuthenticatedActivitySegment({
    required this.identity,
    required this.patientId,
    required this.windowId,
    required this.record,
    required this.startTimeText,
    required this.endTimeText,
  });

  final PatientRecordIdentity identity;
  final String patientId;
  final String windowId;
  final ActivitySegmentRecord record;
  final String startTimeText;
  final String endTimeText;
}

/// Outcome of the finalized-window completeness algorithm.
enum ActivityWindowAssemblyStatus {
  /// Window document absent (authorized miss).
  missing,

  /// Window present but not usable as a finalized reader window.
  notFinalized,

  /// segmentCount out of 0…499 or other envelope failure.
  malformedWindow,

  /// Segment query/count/membership failed completeness checks.
  incomplete,

  /// One or more segments failed validation (overlap, codes, bounds, …).
  malformedSegments,

  /// Exactly segmentCount valid unique segments; coverage may be derived.
  complete,
}

@immutable
class AssembledActivityWindow {
  const AssembledActivityWindow({
    required this.status,
    required this.patientId,
    required this.windowId,
    this.summary,
    this.history,
    this.segments = const <AuthenticatedActivitySegment>[],
    this.detail,
  });

  final ActivityWindowAssemblyStatus status;
  final String patientId;
  final String windowId;
  final ActivityWindowSummary? summary;

  /// Set only when [status] is [ActivityWindowAssemblyStatus.complete].
  ///
  /// A complete zero-segment window yields an [ActivityHistoryRecord] with an
  /// empty segment list: recorded time is zero and the timeline is entirely
  /// unrecorded — not an inferred activity or healthy state.
  final ActivityHistoryRecord? history;

  final List<AuthenticatedActivitySegment> segments;
  final String? detail;

  bool get isComplete => status == ActivityWindowAssemblyStatus.complete;
}

/// Risk snapshot with durable identity; presentation values are not rescored.
@immutable
class AuthenticatedRiskSnapshot {
  const AuthenticatedRiskSnapshot({
    required this.identity,
    required this.snapshot,
  });

  final PatientRecordIdentity identity;
  final RiskAssessmentSnapshot snapshot;
}

/// Fall/incident with durable Firestore identity separate from runtime display id.
@immutable
class AuthenticatedFallEvent {
  const AuthenticatedFallEvent({
    required this.identity,
    required this.patientId,
    required this.record,
  });

  final PatientRecordIdentity identity;
  final String patientId;

  /// Presentation record. [PatientFallEventRecord.eventId] is the runtime
  /// display key ([PatientRecordIdentity.sourceRecordKey]), not the Firestore
  /// document id.
  final PatientFallEventRecord record;

  String get runtimeDisplayId => record.eventId;
}

/// Opaque pagination cursor bound to one patient and query scope.
@immutable
class PatientRecordPageCursor {
  const PatientRecordPageCursor({
    required this.patientId,
    required this.scope,
    required this.documentId,
    required this.orderValue,
  });

  final String patientId;

  /// Scope key, e.g. `fallEvents`, `activityWindows`.
  final String scope;
  final String documentId;

  /// Primary order field value used for the page (naive string or comparable).
  final String orderValue;

  bool matches({required String patientId, required String scope}) {
    return this.patientId == patientId && this.scope == scope;
  }
}

@immutable
class PatientRecordPage<T> {
  const PatientRecordPage({required this.items, this.nextCursor});

  final List<T> items;
  final PatientRecordPageCursor? nextCursor;

  bool get hasMore => nextCursor != null;
}
