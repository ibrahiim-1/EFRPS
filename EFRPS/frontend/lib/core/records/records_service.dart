import 'package:flutter/foundation.dart';

import '../../features/patient/data/activity_history_records.dart';
import '../../features/patient/data/patient_fall_event_records.dart';
import '../../features/patient/data/risk_assessment_snapshot.dart';
import 'records_models.dart';

/// Read-only caretaker access to stored patient records.
///
/// Queries identify the requesting caretaker and target patient. Access is
/// a client-side demo rule that checks the active [LinkService]
/// relationship. This is not production authentication.
abstract class RecordsService implements Listenable {
  RecordsQueryResult<ActivityHistoryRecord> activityHistory({
    required String requestingCaretakerId,
    required String patientId,
  });

  RecordsQueryResult<RiskAssessmentSnapshot> riskAssessment({
    required String requestingCaretakerId,
    required String patientId,
  });

  RecordsQueryResult<PatientFallEventHistory> incidentHistory({
    required String requestingCaretakerId,
    required String patientId,
  });

  RecordsQueryResult<PatientRecordSet> recordSet({
    required String requestingCaretakerId,
    required String patientId,
  });

  void dispose();
}
