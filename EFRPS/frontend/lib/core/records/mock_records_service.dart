import 'package:flutter/foundation.dart';

import '../../features/patient/data/activity_history_records.dart';
import '../../features/patient/data/patient_fall_event_records.dart';
import '../../features/patient/data/risk_assessment_snapshot.dart';
import '../links/link_service.dart';
import 'records_models.dart';
import 'records_service.dart';

/// In-memory [RecordsService] that reuses existing typed record models.
///
/// Stored records are keyed by the patient id already on those models.
/// Reference fixtures keep their original patient IDs and are never
/// reassigned to another patient merely to populate a screen.
class MockRecordsService extends ChangeNotifier implements RecordsService {
  MockRecordsService({
    required LinkService linkService,
    List<ActivityHistoryRecord> activityHistories = const [],
    Map<String, RiskAssessmentSnapshot> riskAssessments = const {},
    List<PatientFallEventHistory> incidentHistories = const [],
  }) : _linkService = linkService {
    for (final history in activityHistories) {
      _activityByPatient[history.patientId] = history;
    }
    for (final entry in riskAssessments.entries) {
      _storeRiskAssessment(ownerId: entry.key, snapshot: entry.value);
    }
    for (final history in incidentHistories) {
      _incidentsByPatient[history.patientId] = history;
    }
    _linkService.addListener(_onLinkChanged);
  }

  final LinkService _linkService;
  final Map<String, ActivityHistoryRecord> _activityByPatient = {};
  final Map<String, RiskAssessmentSnapshot> _riskByPatient = {};
  final Map<String, PatientFallEventHistory> _incidentsByPatient = {};
  bool _disposed = false;

  void _storeRiskAssessment({
    required String ownerId,
    required RiskAssessmentSnapshot snapshot,
  }) {
    final sourceId = snapshot.patientId?.trim();
    if (sourceId == null || sourceId.isEmpty) {
      throw ArgumentError('Risk snapshot is missing patient identity.');
    }
    if (sourceId != ownerId) {
      throw ArgumentError('Risk snapshot belongs to $sourceId, not $ownerId.');
    }
    _riskByPatient[sourceId] = snapshot;
  }

  void _onLinkChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  RecordsQueryResult<T> _authorizedOrDenied<T>(
    T? Function() read, {
    required String requestingCaretakerId,
    required String patientId,
  }) {
    _ensureActive();
    final denial = _accessDenial(
      requestingCaretakerId: requestingCaretakerId,
      patientId: patientId,
    );
    if (denial != null) {
      return RecordsQueryResult.denied(denial);
    }
    return RecordsQueryResult.authorized(read());
  }

  RecordsAccessDenial? _accessDenial({
    required String requestingCaretakerId,
    required String patientId,
  }) {
    if (!_linkService.isKnownPatient(patientId)) {
      return RecordsAccessDenial.unknownPatient;
    }
    if (!_linkService.isKnownCaretaker(requestingCaretakerId)) {
      return RecordsAccessDenial.unknownCaretaker;
    }
    final relationship = _linkService.activeRelationshipForPatient(patientId);
    if (relationship == null ||
        relationship.caretakerId != requestingCaretakerId) {
      return RecordsAccessDenial.noActiveRelationship;
    }
    return null;
  }

  void _ensureActive() {
    if (_disposed) {
      throw StateError('MockRecordsService has been disposed.');
    }
  }

  @override
  RecordsQueryResult<ActivityHistoryRecord> activityHistory({
    required String requestingCaretakerId,
    required String patientId,
  }) {
    return _authorizedOrDenied(
      requestingCaretakerId: requestingCaretakerId,
      patientId: patientId,
      () => _activityByPatient[patientId],
    );
  }

  @override
  RecordsQueryResult<RiskAssessmentSnapshot> riskAssessment({
    required String requestingCaretakerId,
    required String patientId,
  }) {
    return _authorizedOrDenied(
      requestingCaretakerId: requestingCaretakerId,
      patientId: patientId,
      () => _riskByPatient[patientId],
    );
  }

  @override
  RecordsQueryResult<PatientFallEventHistory> incidentHistory({
    required String requestingCaretakerId,
    required String patientId,
  }) {
    return _authorizedOrDenied(
      requestingCaretakerId: requestingCaretakerId,
      patientId: patientId,
      () => _incidentsByPatient[patientId],
    );
  }

  @override
  RecordsQueryResult<PatientRecordSet> recordSet({
    required String requestingCaretakerId,
    required String patientId,
  }) {
    return _authorizedOrDenied(
      requestingCaretakerId: requestingCaretakerId,
      patientId: patientId,
      () => PatientRecordSet(
        patientId: patientId,
        activityHistory: _activityByPatient[patientId],
        riskAssessment: _riskByPatient[patientId],
        incidentHistory: _incidentsByPatient[patientId],
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _linkService.removeListener(_onLinkChanged);
    super.dispose();
  }
}
