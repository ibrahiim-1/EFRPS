import '../auth/auth_models.dart';
import 'patient_record_models.dart';
import 'patient_record_observation.dart';

/// Read-only authenticated patient clinical records.
///
/// Implementations must not read the denied `patients/{patientId}` parent
/// document or another user's private profile. Cached observations do **not**
/// prove current Caretaker authorization — callers must combine with session /
/// link controllers.
abstract class PatientRecordService {
  /// Bounded window discovery (`orderBy intervalStart desc`, max 20).
  Stream<PatientRecordListObservation<ActivityWindowSummary>>
  watchActivityWindows({
    required AuthenticatedIdentity identity,
    required String patientId,
    int limit = 20,
    PatientRecordPageCursor? cursor,
  });

  /// Selected window + segments assembled per the finalized-window algorithm.
  ///
  /// Emits when either the window document or segment query updates. Completeness
  /// is server-confirmed only when both sides are server-confirmed.
  Stream<AssembledActivityWindowObservation> watchAssembledActivityWindow({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String windowId,
  });

  /// Latest risk snapshot (`orderBy calculatedAt desc`, limit 1).
  ///
  /// A malformed latest document is reported as malformed — never silently
  /// replaced by an older snapshot.
  Stream<PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>>
  watchLatestRiskSnapshot({
    required AuthenticatedIdentity identity,
    required String patientId,
  });

  /// Fall-event page (`orderBy startedAt desc`, max 20) with stable cursors.
  Stream<PatientRecordListObservation<AuthenticatedFallEvent>> watchFallEvents({
    required AuthenticatedIdentity identity,
    required String patientId,
    int limit = 20,
    PatientRecordPageCursor? cursor,
  });

  /// Individual fall/incident by Firestore document id.
  Stream<PatientRecordDocumentObservation<AuthenticatedFallEvent>>
  watchFallEvent({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String documentId,
  });
}
