import 'dart:async';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_models.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_observation.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_service.dart';

/// Controllable [EmergencyAlertService] for Stage-2 inbox tests.
class FakeEmergencyAlertService implements EmergencyAlertService {
  final _controllers =
      <String, StreamController<EmergencyAlertListObservation>>{};
  final watchCalls = <Map<String, Object>>[];
  final fetchCalls = <Map<String, Object>>[];
  final Map<String, EmergencyAlertDocumentObservation> fetchResults =
      <String, EmergencyAlertDocumentObservation>{};
  Object? fetchError;

  String _key({
    required String patientId,
    required String caretakerId,
    required String linkId,
  }) => '$caretakerId|$patientId|$linkId';

  StreamController<EmergencyAlertListObservation> _controllerFor(String key) {
    return _controllers.putIfAbsent(
      key,
      () => StreamController<EmergencyAlertListObservation>.broadcast(),
    );
  }

  void emit({
    required String patientId,
    required String caretakerId,
    required String linkId,
    required EmergencyAlertListObservation observation,
  }) {
    _controllerFor(
      _key(patientId: patientId, caretakerId: caretakerId, linkId: linkId),
    ).add(observation);
  }

  void emitError({
    required String patientId,
    required String caretakerId,
    required String linkId,
    required Object error,
  }) {
    _controllerFor(
      _key(patientId: patientId, caretakerId: caretakerId, linkId: linkId),
    ).addError(error);
  }

  @override
  Stream<EmergencyAlertListObservation> watchLatestAlerts({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String caretakerId,
    required String linkId,
    int limit = 20,
  }) {
    watchCalls.add({
      'uid': identity.uid,
      'patientId': patientId,
      'caretakerId': caretakerId,
      'linkId': linkId,
      'limit': limit,
    });
    return _controllerFor(
      _key(patientId: patientId, caretakerId: caretakerId, linkId: linkId),
    ).stream;
  }

  @override
  Future<EmergencyAlertDocumentObservation?> fetchAlertForCaretaker({
    required AuthenticatedIdentity identity,
    required String linkId,
    required String fallDocumentId,
  }) async {
    fetchCalls.add({
      'uid': identity.uid,
      'linkId': linkId,
      'fallDocumentId': fallDocumentId,
    });
    if (fetchError != null) {
      throw fetchError!;
    }
    return fetchResults['$linkId|$fallDocumentId'];
  }

  void seedFetch({
    required String linkId,
    required String fallDocumentId,
    required EmergencyAlert alert,
    bool isFromCache = false,
    bool hasPendingWrites = false,
  }) {
    fetchResults['$linkId|$fallDocumentId'] = EmergencyAlertDocumentObservation(
      alert: alert,
      isFromCache: isFromCache,
      hasPendingWrites: hasPendingWrites,
    );
  }

  Future<void> dispose() async {
    for (final controller in _controllers.values) {
      await controller.close();
    }
    _controllers.clear();
  }
}
