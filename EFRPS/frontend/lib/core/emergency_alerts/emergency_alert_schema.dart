/// Firestore paths and field names for Stage-1 caretaker emergency alerts.
abstract final class EmergencyAlertFields {
  static const int supportedSchemaVersion = 1;
  static const int listLimit = 20;

  static const schemaVersion = 'schemaVersion';
  static const alertId = 'alertId';
  static const fallDocumentId = 'fallDocumentId';
  static const patientId = 'patientId';
  static const caretakerId = 'caretakerId';
  static const linkId = 'linkId';
  static const resolutionStatus = 'resolutionStatus';
  static const resolutionAction = 'resolutionAction';
  static const clinicalResolvedAt = 'clinicalResolvedAt';
  static const createdAt = 'createdAt';

  static const allowed = {
    schemaVersion,
    alertId,
    fallDocumentId,
    patientId,
    caretakerId,
    linkId,
    resolutionStatus,
    resolutionAction,
    clinicalResolvedAt,
    createdAt,
  };
}

abstract final class EmergencyAlertPaths {
  static String alertsCollection(String linkId) =>
      'relationships/$linkId/emergencyAlerts';

  static String alertDocument(String linkId, String fallDocumentId) =>
      '${alertsCollection(linkId)}/$fallDocumentId';
}
