import '../../features/patient/emergency/fall_confirmation_statuses.dart';
import '../patient_records/patient_record_errors.dart';
import '../patient_records/patient_record_parsing.dart';
import 'emergency_alert_errors.dart';
import 'emergency_alert_models.dart';
import 'emergency_alert_schema.dart';

final RegExp _fixedPrecisionUtc = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})\.(\d{6})Z$',
);

void _assertExactKeys(Map<String, dynamic> data, Set<String> allowed) {
  for (final key in data.keys) {
    if (!allowed.contains(key)) {
      throw EmergencyAlertException(
        EmergencyAlertFailureCode.malformedAlert,
        'Unexpected emergency alert field "$key".',
      );
    }
  }
  for (final key in allowed) {
    if (!data.containsKey(key)) {
      throw EmergencyAlertException(
        EmergencyAlertFailureCode.malformedAlert,
        'Missing emergency alert field "$key".',
      );
    }
  }
}

/// Validates operational `createdAt` and returns the original text + UTC DateTime.
(String, DateTime) requireFixedPrecisionUtcCreatedAt(Object? value) {
  if (value is! String) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'createdAt must be a fixed-precision UTC string.',
    );
  }
  final match = _fixedPrecisionUtc.firstMatch(value);
  if (match == null) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'createdAt must be YYYY-MM-DDTHH:MM:SS.ffffffZ.',
    );
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  final second = int.parse(match.group(6)!);
  final micros = int.parse(match.group(7)!);
  if (!_isValidCalendarDate(year, month, day) ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'createdAt is not a valid UTC instant.',
    );
  }
  final utc = DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
    second,
    micros ~/ 1000,
    micros % 1000,
  );
  return (value, utc);
}

bool _isValidCalendarDate(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1) {
    return false;
  }
  const lengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  var maxDay = lengths[month - 1];
  if (month == 2 && ((year % 4 == 0 && year % 100 != 0) || year % 400 == 0)) {
    maxDay = 29;
  }
  return day <= maxDay;
}

FallConfirmationStatus _parseEmergencyStatus(Object? raw) {
  if (raw is! String) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'resolutionStatus is missing.',
    );
  }
  for (final status in FallConfirmationStatus.values) {
    if (status.code == raw) {
      if (!status.isEmergency) {
        throw EmergencyAlertException(
          EmergencyAlertFailureCode.malformedAlert,
          'resolutionStatus $raw is not an emergency outcome.',
        );
      }
      return status;
    }
  }
  throw EmergencyAlertException(
    EmergencyAlertFailureCode.malformedAlert,
    'Unknown resolutionStatus $raw.',
  );
}

FallConfirmationAction _parseEmergencyAction(Object? raw) {
  if (raw is! String) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'resolutionAction is missing.',
    );
  }
  for (final action in FallConfirmationAction.values) {
    if (action.code == raw) {
      return action;
    }
  }
  throw EmergencyAlertException(
    EmergencyAlertFailureCode.malformedAlert,
    'Unknown resolutionAction $raw.',
  );
}

void _requireStatusActionPair(
  FallConfirmationStatus status,
  FallConfirmationAction action,
) {
  final expected = statusForAction(action);
  if (expected != status || !status.isEmergency) {
    throw EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'resolutionStatus ${status.code} is inconsistent with '
      'resolutionAction ${action.code}.',
    );
  }
  if (action == FallConfirmationAction.imOk) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'IM_OK is not a valid emergency alert action.',
    );
  }
}

/// Parses one alert document against its path and expected UIDs/link.
EmergencyAlert parseEmergencyAlertDocument({
  required String documentId,
  required String expectedPatientId,
  required String expectedCaretakerId,
  required String expectedLinkId,
  required Map<String, dynamic> data,
}) {
  _assertExactKeys(data, EmergencyAlertFields.allowed);

  final schema = data[EmergencyAlertFields.schemaVersion];
  if (schema is! int || schema != EmergencyAlertFields.supportedSchemaVersion) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'Unsupported or missing schemaVersion.',
    );
  }

  final alertId = data[EmergencyAlertFields.alertId];
  if (alertId is! String || alertId != documentId) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'alertId does not match document path id.',
    );
  }
  final fallDocumentId = data[EmergencyAlertFields.fallDocumentId];
  if (fallDocumentId is! String || fallDocumentId != documentId) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'fallDocumentId does not match document path id.',
    );
  }

  final patientId = data[EmergencyAlertFields.patientId];
  if (patientId is! String || patientId != expectedPatientId) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'patientId does not match expected patient UID.',
    );
  }
  final caretakerId = data[EmergencyAlertFields.caretakerId];
  if (caretakerId is! String || caretakerId != expectedCaretakerId) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'caretakerId does not match expected caretaker UID.',
    );
  }
  final linkId = data[EmergencyAlertFields.linkId];
  if (linkId is! String || linkId != expectedLinkId) {
    throw const EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      'linkId does not match expected relationship id.',
    );
  }

  final status = _parseEmergencyStatus(
    data[EmergencyAlertFields.resolutionStatus],
  );
  final action = _parseEmergencyAction(
    data[EmergencyAlertFields.resolutionAction],
  );
  _requireStatusActionPair(status, action);

  late final String clinicalText;
  late final DateTime clinicalAt;
  try {
    clinicalText = requireNaiveTimestampText(
      data,
      EmergencyAlertFields.clinicalResolvedAt,
    );
    clinicalAt = parseNaiveTimestamp(
      clinicalText,
      EmergencyAlertFields.clinicalResolvedAt,
    );
  } on PatientRecordException catch (error) {
    throw EmergencyAlertException(
      EmergencyAlertFailureCode.malformedAlert,
      error.message,
      cause: error,
    );
  }

  final created = requireFixedPrecisionUtcCreatedAt(
    data[EmergencyAlertFields.createdAt],
  );

  return EmergencyAlert(
    alertId: alertId,
    fallDocumentId: fallDocumentId,
    patientId: patientId,
    caretakerId: caretakerId,
    linkId: linkId,
    resolutionStatus: status,
    resolutionAction: action,
    clinicalResolvedAt: clinicalAt,
    clinicalResolvedAtText: clinicalText,
    createdAt: created.$2,
    createdAtText: created.$1,
  );
}
