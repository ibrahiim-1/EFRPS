/// Firestore paths and field names for fall-response projections and commands.
abstract final class FallResponsePaths {
  static String commandsCollection(String patientId) =>
      'patients/$patientId/fallResponseCommands';

  static String commandDocument(String patientId, String commandId) =>
      '${commandsCollection(patientId)}/$commandId';

  static String workflowDocument(String patientId, String fallDocumentId) =>
      'patients/$patientId/fallResponseWorkflows/$fallDocumentId';

  static String receiptDocument(String patientId, String receiptId) =>
      'patients/$patientId/fallResponseReceipts/$receiptId';
}

abstract final class FallResponseFields {
  static const schemaVersion = 'schemaVersion';
  static const patientId = 'patientId';
  static const fallDocumentId = 'fallDocumentId';
  static const commandId = 'commandId';
  static const receiptId = 'receiptId';
  static const action = 'action';
  static const submittedAt = 'submittedAt';
  static const status = 'status';
  static const responseAvailable = 'responseAvailable';
  static const deadlineAt = 'deadlineAt';
  static const armedAt = 'armedAt';
  static const outcome = 'outcome';
  static const winningCommandId = 'winningCommandId';
  static const riskDocumentId = 'riskDocumentId';
  static const clinicalResolvedAt = 'clinicalResolvedAt';
  static const detail = 'detail';
  static const updatedAt = 'updatedAt';

  static const commandAllowed = {
    schemaVersion,
    commandId,
    patientId,
    fallDocumentId,
    action,
    submittedAt,
  };

  static const workflowAllowed = {
    schemaVersion,
    patientId,
    fallDocumentId,
    status,
    responseAvailable,
    deadlineAt,
    armedAt,
    outcome,
    action,
    winningCommandId,
    riskDocumentId,
    clinicalResolvedAt,
    updatedAt,
  };

  static const receiptAllowed = {
    schemaVersion,
    patientId,
    fallDocumentId,
    commandId,
    receiptId,
    action,
    outcome,
    clinicalResolvedAt,
    riskDocumentId,
    winningCommandId,
    detail,
    updatedAt,
  };
}

const int kFallResponseSchemaVersion = 1;
