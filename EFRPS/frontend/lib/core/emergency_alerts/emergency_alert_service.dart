import '../auth/auth_models.dart';
import 'emergency_alert_observation.dart';

/// Read-only emergency alert queries for one exact relationship.
abstract class EmergencyAlertService {
  /// Latest-20 alerts for [linkId], newest `createdAt` first.
  ///
  /// Every document is validated against path id and expected patient /
  /// caretaker / link bindings. Malformed documents surface as
  /// [EmergencyAlertListObservation.parseError] — never as silent omission.
  Stream<EmergencyAlertListObservation> watchLatestAlerts({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String caretakerId,
    required String linkId,
    int limit = 20,
  });

  /// Direct get for one alert under [linkId] / [fallDocumentId].
  ///
  /// Used by push navigation — must not require latest-20 list membership.
  /// Returns null when the document is missing. Validates caretaker + link
  /// bindings; patient id is derived from the authorized document.
  Future<EmergencyAlertDocumentObservation?> fetchAlertForCaretaker({
    required AuthenticatedIdentity identity,
    required String linkId,
    required String fallDocumentId,
  });
}
