import '../../features/patient/data/activity_history_records.dart';
import '../../features/patient/data/patient_fall_event_records.dart';
import '../../features/patient/data/risk_assessment_snapshot.dart';

/// Why a caretaker record query did not return patient content.
enum RecordsAccessDenial {
  unknownPatient,
  unknownCaretaker,
  noActiveRelationship,
}

/// Immutable outcome of a caretaker record query.
///
/// Either [value] or [denial] is set. Authorized patients with no stored
/// records return [value] as null, which is distinct from access denied.
class RecordsQueryResult<T> {
  const RecordsQueryResult._({this.value, this.denial});

  /// Authorized query. [value] is null when no record exists for that patient.
  const RecordsQueryResult.authorized([T? value])
    : this._(value: value, denial: null);

  const RecordsQueryResult.denied(RecordsAccessDenial denial)
    : this._(value: null, denial: denial);

  final T? value;
  final RecordsAccessDenial? denial;

  bool get isAuthorized => denial == null;

  bool get hasRecord => isAuthorized && value != null;
}

/// Existing typed activity, risk, and incident records for one patient.
///
/// This does not invent monitoring, activity, or risk when those records
/// are absent.
class PatientRecordSet {
  const PatientRecordSet({
    required this.patientId,
    this.activityHistory,
    this.riskAssessment,
    this.incidentHistory,
  });

  final String patientId;
  final ActivityHistoryRecord? activityHistory;
  final RiskAssessmentSnapshot? riskAssessment;
  final PatientFallEventHistory? incidentHistory;
}
