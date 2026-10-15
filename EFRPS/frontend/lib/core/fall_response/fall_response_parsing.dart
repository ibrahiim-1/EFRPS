import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../features/patient/emergency/fall_confirmation_statuses.dart';
import 'fall_response_errors.dart';
import 'fall_response_models.dart';
import 'fall_response_schema.dart';

FallResponseWorkflow parseFallResponseWorkflowDocument({
  required String fallDocumentId,
  required String expectedPatientId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  _assertExactKeys(data, FallResponseFields.workflowAllowed);
  final schema = data[FallResponseFields.schemaVersion];
  if (schema is! int || schema != kFallResponseSchemaVersion) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Unsupported fall-response workflow schemaVersion.',
    );
  }
  final patientId = data[FallResponseFields.patientId];
  if (patientId is! String || patientId != expectedPatientId) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Workflow patientId is missing or does not match.',
    );
  }
  final fallId = data[FallResponseFields.fallDocumentId];
  if (fallId is! String || fallId != fallDocumentId) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Workflow fallDocumentId is missing or does not match.',
    );
  }
  final statusRaw = data[FallResponseFields.status];
  if (statusRaw is! String) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Workflow status is missing.',
    );
  }
  final status = FallResponseWorkflowStatus.forCode(statusRaw);
  if (status == null) {
    throw FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Unknown workflow status $statusRaw.',
    );
  }
  final responseAvailable = data[FallResponseFields.responseAvailable];
  if (responseAvailable is! bool) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Workflow responseAvailable is missing.',
    );
  }
  final deadlineAt = _readRequiredTimestamp(
    data[FallResponseFields.deadlineAt],
    field: FallResponseFields.deadlineAt,
    requireResolved: requireResolvedTimestamps,
  );
  final armedAt = _readRequiredTimestamp(
    data[FallResponseFields.armedAt],
    field: FallResponseFields.armedAt,
    requireResolved: requireResolvedTimestamps,
  );
  final updatedAt = _readRequiredTimestamp(
    data[FallResponseFields.updatedAt],
    field: FallResponseFields.updatedAt,
    requireResolved: requireResolvedTimestamps,
  );
  return FallResponseWorkflow(
    patientId: patientId,
    fallDocumentId: fallId,
    status: status,
    responseAvailable: responseAvailable,
    deadlineAt: deadlineAt,
    armedAt: armedAt,
    outcome: _optionalString(data[FallResponseFields.outcome]),
    action: _optionalString(data[FallResponseFields.action]),
    winningCommandId: _optionalString(data[FallResponseFields.winningCommandId]),
    riskDocumentId: _optionalString(data[FallResponseFields.riskDocumentId]),
    clinicalResolvedAt: _optionalString(
      data[FallResponseFields.clinicalResolvedAt],
    ),
    updatedAt: updatedAt,
  );
}

FallResponseCommand parseFallResponseCommandDocument({
  required String commandId,
  required String expectedPatientId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  _assertExactKeys(data, FallResponseFields.commandAllowed);
  final schema = data[FallResponseFields.schemaVersion];
  if (schema is! int || schema != kFallResponseSchemaVersion) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Unsupported fall-response command schemaVersion.',
    );
  }
  final pathCommandId = data[FallResponseFields.commandId];
  if (pathCommandId is! String || pathCommandId != commandId) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Command commandId does not match document id.',
    );
  }
  final patientId = data[FallResponseFields.patientId];
  if (patientId is! String || patientId != expectedPatientId) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Command patientId is missing or does not match.',
    );
  }
  final fallDocumentId = data[FallResponseFields.fallDocumentId];
  if (fallDocumentId is! String || fallDocumentId.trim().isEmpty) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Command fallDocumentId is missing.',
    );
  }
  final action = _parsePatientAction(data[FallResponseFields.action]);
  final submittedAt = _readOptionalTimestamp(
    data[FallResponseFields.submittedAt],
    requireResolved: requireResolvedTimestamps,
  );
  return FallResponseCommand(
    commandId: commandId,
    patientId: patientId,
    fallDocumentId: fallDocumentId,
    action: action,
    submittedAt: submittedAt,
  );
}

FallResponseReceipt parseFallResponseReceiptDocument({
  required String receiptId,
  required String expectedPatientId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  _assertExactKeys(data, FallResponseFields.receiptAllowed);
  final schema = data[FallResponseFields.schemaVersion];
  if (schema is! int || schema != kFallResponseSchemaVersion) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Unsupported fall-response receipt schemaVersion.',
    );
  }
  final patientId = data[FallResponseFields.patientId];
  if (patientId is! String || patientId != expectedPatientId) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Receipt patientId is missing or does not match.',
    );
  }
  final fallDocumentId = data[FallResponseFields.fallDocumentId];
  if (fallDocumentId is! String || fallDocumentId.trim().isEmpty) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Receipt fallDocumentId is missing.',
    );
  }
  final pathReceiptId = data[FallResponseFields.receiptId];
  if (pathReceiptId is! String || pathReceiptId != receiptId) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Receipt receiptId does not match document id.',
    );
  }
  final commandIdRaw = data[FallResponseFields.commandId];
  final String? commandId = commandIdRaw == null
      ? null
      : commandIdRaw is String
      ? commandIdRaw
      : null;
  if (commandIdRaw != null && commandId == null) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Receipt commandId is malformed.',
    );
  }
  final action = _parsePatientAction(data[FallResponseFields.action]);
  final outcome = data[FallResponseFields.outcome];
  if (outcome is! String || outcome.trim().isEmpty) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Receipt outcome is missing.',
    );
  }
  final updatedAt = _readRequiredTimestamp(
    data[FallResponseFields.updatedAt],
    field: FallResponseFields.updatedAt,
    requireResolved: requireResolvedTimestamps,
  );
  return FallResponseReceipt(
    receiptId: receiptId,
    patientId: patientId,
    fallDocumentId: fallDocumentId,
    commandId: commandId,
    action: action,
    outcome: outcome,
    clinicalResolvedAt: _optionalString(
      data[FallResponseFields.clinicalResolvedAt],
    ),
    riskDocumentId: _optionalString(data[FallResponseFields.riskDocumentId]),
    winningCommandId: _optionalString(
      data[FallResponseFields.winningCommandId],
    ),
    detail: _optionalString(data[FallResponseFields.detail]),
    updatedAt: updatedAt,
  );
}

FallConfirmationAction _parsePatientAction(Object? raw) {
  if (raw is! String) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Action is missing.',
    );
  }
  final normalized = raw.trim().toUpperCase();
  for (final action in FallConfirmationAction.values) {
    if (action.code == normalized &&
        action != FallConfirmationAction.noResponse) {
      return action;
    }
  }
  throw FallResponseException(
    FallResponseFailureCode.malformedProjection,
    'Unsupported patient action $raw.',
  );
}

void _assertExactKeys(Map<String, dynamic> data, Set<String> allowed) {
  final keys = data.keys.toSet();
  if (!setEquals(keys, allowed)) {
    throw FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Unexpected fall-response fields: ${keys.difference(allowed).join(', ')}.',
    );
  }
}

String? _optionalString(Object? raw) {
  if (raw == null) {
    return null;
  }
  if (raw is! String) {
    throw const FallResponseException(
      FallResponseFailureCode.malformedProjection,
      'Expected string field.',
    );
  }
  return raw;
}

DateTime _readRequiredTimestamp(
  Object? raw, {
  required String field,
  required bool requireResolved,
}) {
  final value = _readOptionalTimestamp(raw, requireResolved: requireResolved);
  if (value == null) {
    throw FallResponseException(
      FallResponseFailureCode.malformedProjection,
      '$field is missing or unresolved.',
    );
  }
  return value;
}

DateTime? _readOptionalTimestamp(
  Object? raw, {
  required bool requireResolved,
}) {
  if (raw == null) {
    if (requireResolved) {
      throw const FallResponseException(
        FallResponseFailureCode.malformedProjection,
        'Timestamp field is unresolved.',
      );
    }
    return null;
  }
  if (raw is Timestamp) {
    return raw.toDate().toUtc();
  }
  if (raw is DateTime) {
    return raw.toUtc();
  }
  if (raw is String) {
    var text = raw.trim();
    if (text.isEmpty) {
      if (requireResolved) {
        throw const FallResponseException(
          FallResponseFailureCode.malformedProjection,
          'Timestamp field is empty.',
        );
      }
      return null;
    }
    if (text.endsWith('Z')) {
      text = '${text.substring(0, text.length - 1)}+00:00';
    }
    final parsed = DateTime.parse(text);
    return parsed.isUtc ? parsed : parsed.toUtc();
  }
  throw const FallResponseException(
    FallResponseFailureCode.malformedProjection,
    'Timestamp field has unsupported type.',
  );
}
