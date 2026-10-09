import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../features/patient/data/activity_history_records.dart';
import '../../features/patient/data/patient_fall_event_records.dart';
import '../../features/patient/data/risk_assessment_snapshot.dart';
import '../../features/patient/emergency/fall_confirmation_statuses.dart';
import 'patient_record_errors.dart';
import 'patient_record_models.dart';
import 'patient_record_schema.dart';

final RegExp _naiveIsoTimestamp = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(\.\d+)?$',
);

PatientRecordException mapFirestorePatientRecordError(Object error) {
  if (error is PatientRecordException) {
    return error;
  }
  if (error is FirebaseException) {
    switch (error.code) {
      case 'permission-denied':
        return PatientRecordException(
          PatientRecordFailureCode.permissionDenied,
          'Patient record access was denied.',
          cause: error,
        );
      case 'unavailable':
      case 'deadline-exceeded':
        return PatientRecordException(
          PatientRecordFailureCode.unavailable,
          'Patient records are temporarily unavailable.',
          cause: error,
        );
      default:
        return PatientRecordException(
          PatientRecordFailureCode.unexpected,
          'Patient record request failed unexpectedly.',
          cause: error,
        );
    }
  }
  return PatientRecordException(
    PatientRecordFailureCode.unexpected,
    'Patient record request failed unexpectedly.',
    cause: error,
  );
}

Map<String, dynamic> stringKeyedMap(Map<dynamic, dynamic> value) {
  return value.map((key, item) => MapEntry(key.toString(), item));
}

void requireSchemaVersion(Map<String, dynamic> data) {
  final version = data[PatientRecordFields.schemaVersion];
  if (version is! int ||
      version != PatientRecordFields.supportedSchemaVersion) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Unsupported or missing schemaVersion.',
    );
  }
}

void requirePayloadPatientId(
  Map<String, dynamic> data,
  String expectedPatientId,
) {
  final patientId = data[PatientRecordFields.patientId];
  if (patientId is! String || patientId != expectedPatientId) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Record patientId does not match path patientId.',
    );
  }
}

PatientRecordIdentity requireIdentity({
  required String documentId,
  required Map<String, dynamic> data,
}) {
  final namespace = data[PatientRecordFields.sourceNamespace];
  final key = data[PatientRecordFields.sourceRecordKey];
  if (namespace is! String || namespace.trim().isEmpty) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed sourceNamespace.',
    );
  }
  if (key is! String || key.trim().isEmpty) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed sourceRecordKey.',
    );
  }
  return PatientRecordIdentity(
    documentId: documentId,
    sourceNamespace: namespace,
    sourceRecordKey: key,
  );
}

/// Validates and returns the original naive timestamp string.
///
/// Rejects timezone designators and impossible calendar/clock components.
/// Does not invent a UTC offset.
String requireNaiveTimestampText(Map<String, dynamic> data, String field) {
  final value = data[field];
  if (value is! String) {
    throw PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed $field.',
    );
  }
  _validateNaiveTimestampString(value, field);
  return value;
}

DateTime parseNaiveTimestamp(String text, String field) {
  _validateNaiveTimestampString(text, field);
  // Local DateTime from validated components — not a timezone conversion.
  final match = _naiveIsoTimestamp.firstMatch(text)!;
  final fraction = _fractionalMicros(match.group(7));
  return DateTime(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    int.parse(match.group(6)!),
    fraction.$1,
    fraction.$2,
  );
}

/// Maps optional `.` + digits to Dart `(millisecond, microsecond)`.
///
/// Matches Python `datetime` microsecond precision: pad short fractions, keep
/// at most six digits (truncate beyond). Does not invent a timezone.
(int, int) _fractionalMicros(String? group) {
  if (group == null || group.isEmpty) {
    return (0, 0);
  }
  // group is like ".123456" from the regex capture.
  final digits = group.startsWith('.') ? group.substring(1) : group;
  final padded = (digits.length >= 6)
      ? digits.substring(0, 6)
      : digits.padRight(6, '0');
  return (int.parse(padded.substring(0, 3)), int.parse(padded.substring(3, 6)));
}

void _validateNaiveTimestampString(String text, String field) {
  final match = _naiveIsoTimestamp.firstMatch(text);
  if (match == null) {
    throw PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed $field.',
    );
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  final second = int.parse(match.group(6)!);
  if (!_isValidCalendarDate(year, month, day) ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    throw PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed $field.',
    );
  }
}

bool _isLeapYear(int year) {
  return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
}

bool _isValidCalendarDate(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1) {
    return false;
  }
  const monthLengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  var maxDay = monthLengths[month - 1];
  if (month == 2 && _isLeapYear(year)) {
    maxDay = 29;
  }
  return day <= maxDay;
}

ActivityWindowSummary parseActivityWindowDocument({
  required String documentId,
  required String expectedPatientId,
  required Map<String, dynamic> data,
}) {
  requireSchemaVersion(data);
  requirePayloadPatientId(data, expectedPatientId);
  final identity = requireIdentity(documentId: documentId, data: data);
  final windowId = data[PatientRecordFields.windowId];
  if (windowId is! String || windowId.trim().isEmpty) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed windowId.',
    );
  }
  // Firestore document ID is the canonical windowId / segment foreign key.
  if (windowId != documentId) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'windowId must equal the Firestore document ID.',
    );
  }
  final finalized = data[PatientRecordFields.finalized];
  if (finalized is! bool) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed finalized.',
    );
  }
  final intervalStart = requireNaiveTimestampText(
    data,
    PatientRecordFields.intervalStart,
  );
  final intervalEnd = requireNaiveTimestampText(
    data,
    PatientRecordFields.intervalEnd,
  );
  final start = parseNaiveTimestamp(
    intervalStart,
    PatientRecordFields.intervalStart,
  );
  final end = parseNaiveTimestamp(intervalEnd, PatientRecordFields.intervalEnd);
  if (!end.isAfter(start)) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Window interval must have positive duration.',
    );
  }
  final segmentCount = data[PatientRecordFields.segmentCount];
  if (segmentCount is! int ||
      segmentCount < 0 ||
      segmentCount > PatientRecordQueryLimits.maxSegmentsPerWindow) {
    throw PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'segmentCount must be between 0 and ${PatientRecordQueryLimits.maxSegmentsPerWindow}.',
    );
  }
  final source = data[PatientRecordFields.source];
  String? sourceText;
  if (source != null) {
    if (source is! String || source.trim().isEmpty) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'Missing or malformed source.',
      );
    }
    sourceText = source;
  }
  return ActivityWindowSummary(
    identity: identity,
    patientId: expectedPatientId,
    windowId: windowId,
    finalized: finalized,
    intervalStartText: intervalStart,
    intervalEndText: intervalEnd,
    segmentCount: segmentCount,
    source: sourceText,
  );
}

AuthenticatedActivitySegment parseActivitySegmentDocument({
  required String documentId,
  required String expectedPatientId,
  required String expectedWindowId,
  required Map<String, dynamic> data,
}) {
  requireSchemaVersion(data);
  requirePayloadPatientId(data, expectedPatientId);
  final identity = requireIdentity(documentId: documentId, data: data);
  final windowId = data[PatientRecordFields.windowId];
  if (windowId is! String || windowId != expectedWindowId) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Segment windowId does not match the selected window.',
    );
  }
  final activity = data[PatientRecordFields.activity];
  if (activity is! String || !kRuntimeActivityLabels.contains(activity)) {
    throw PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Unsupported or missing activity${activity is String ? ' $activity' : ''}.',
    );
  }
  final startText = requireNaiveTimestampText(
    data,
    PatientRecordFields.startTime,
  );
  final endText = requireNaiveTimestampText(data, PatientRecordFields.endTime);
  final start = parseNaiveTimestamp(startText, PatientRecordFields.startTime);
  final end = parseNaiveTimestamp(endText, PatientRecordFields.endTime);
  if (!end.isAfter(start)) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Activity segment must have positive duration.',
    );
  }
  final source = data[PatientRecordFields.source];
  if (source != null && (source is! String || source.trim().isEmpty)) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed source.',
    );
  }
  return AuthenticatedActivitySegment(
    identity: identity,
    patientId: expectedPatientId,
    windowId: windowId,
    record: ActivitySegmentRecord(
      activity: activity,
      startTime: start,
      endTime: end,
    ),
    startTimeText: startText,
    endTimeText: endText,
  );
}

AuthenticatedRiskSnapshot parseRiskSnapshotDocument({
  required String documentId,
  required String expectedPatientId,
  required Map<String, dynamic> data,
}) {
  requireSchemaVersion(data);
  requirePayloadPatientId(data, expectedPatientId);
  final identity = requireIdentity(documentId: documentId, data: data);
  final calculatedAt = requireNaiveTimestampText(
    data,
    PatientRecordFields.calculatedAt,
  );
  parseNaiveTimestamp(calculatedAt, PatientRecordFields.calculatedAt);
  final runtimeShaped = <String, dynamic>{
    'patient_id': expectedPatientId,
    'calculated_at': calculatedAt,
    'risk': data[PatientRecordFields.risk],
    if (data.containsKey(PatientRecordFields.mobilityInputs))
      'mobility_inputs': data[PatientRecordFields.mobilityInputs],
    if (data.containsKey(PatientRecordFields.shufflingInputs))
      'shuffling_inputs': data[PatientRecordFields.shufflingInputs],
    if (data.containsKey(PatientRecordFields.totalFallEvents))
      'total_fall_events': data[PatientRecordFields.totalFallEvents],
  };
  final RiskAssessmentSnapshot snapshot;
  try {
    snapshot = parseRiskAssessmentSnapshotFromMap(runtimeShaped);
  } on RiskSnapshotParseFailure catch (error) {
    throw PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      error.message,
      cause: error,
    );
  }
  if (snapshot.patientId != expectedPatientId) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Risk snapshot patient identity mismatch.',
    );
  }
  return AuthenticatedRiskSnapshot(identity: identity, snapshot: snapshot);
}

AuthenticatedFallEvent parseFallEventDocument({
  required String documentId,
  required String expectedPatientId,
  required Map<String, dynamic> data,
}) {
  requireSchemaVersion(data);
  requirePayloadPatientId(data, expectedPatientId);
  final identity = requireIdentity(documentId: documentId, data: data);

  final runtimeId = data[PatientRecordFields.runtimeEventId];
  final displayId = identity.sourceRecordKey;
  if (runtimeId != null) {
    if (runtimeId is! String) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'runtimeEventId must be a string.',
      );
    }
    if (runtimeId != displayId) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'runtimeEventId must match sourceRecordKey.',
      );
    }
  }

  if (data.containsKey(PatientRecordFields.eventId) &&
      data[PatientRecordFields.eventId] != null) {
    final eventIdField = data[PatientRecordFields.eventId];
    if (eventIdField is! String) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'eventId must be a string when present.',
      );
    }
    if (eventIdField != documentId && eventIdField != displayId) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'eventId does not match document or runtime identity.',
      );
    }
  }

  final startedAt = requireNaiveTimestampText(
    data,
    PatientRecordFields.startedAt,
  );
  final started = parseNaiveTimestamp(startedAt, PatientRecordFields.startedAt);
  final resolvedRaw = data[PatientRecordFields.resolvedAt];
  String? resolvedAt;
  DateTime? resolved;
  if (resolvedRaw != null) {
    if (resolvedRaw is! String) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'Missing or malformed resolvedAt.',
      );
    }
    _validateNaiveTimestampString(resolvedRaw, PatientRecordFields.resolvedAt);
    resolvedAt = resolvedRaw;
    resolved = parseNaiveTimestamp(resolvedRaw, PatientRecordFields.resolvedAt);
    if (resolved.isBefore(started)) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'resolvedAt cannot precede startedAt.',
      );
    }
  }

  final statusCode = data[PatientRecordFields.status];
  if (statusCode is! String) {
    throw const PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Missing or malformed status.',
    );
  }
  final status = _statusForCode(statusCode);
  if (status == null) {
    throw PatientRecordException(
      PatientRecordFailureCode.malformedRecord,
      'Unknown status $statusCode.',
    );
  }
  final resultCode = data[PatientRecordFields.confirmationResult];
  FallConfirmationAction? result;
  if (resultCode != null) {
    if (resultCode is! String) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'Missing or malformed confirmationResult.',
      );
    }
    result = _actionForCode(resultCode);
    if (result == null) {
      throw PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'Unknown confirmationResult $resultCode.',
      );
    }
    if (statusForAction(result) != status) {
      throw PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'Status $statusCode does not match action $resultCode.',
      );
    }
  }

  if (status == FallConfirmationStatus.possibleFall) {
    if (result != null || resolvedAt != null) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'POSSIBLE_FALL events must not include resolution fields.',
      );
    }
  } else if (status.isFinal) {
    if (result == null || resolvedAt == null) {
      throw PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'Resolved event $displayId is missing its action or resolution time.',
      );
    }
  }

  final peak = data[PatientRecordFields.peakFallProbability];
  if (peak != null) {
    if (peak is! num) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'Missing or malformed peakFallProbability.',
      );
    }
    final value = peak.toDouble();
    if (!value.isFinite || value < 0.0 || value > 1.0) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'peakFallProbability must be between 0.0 and 1.0.',
      );
    }
  }
  final positive = data[PatientRecordFields.positiveWindowCount];
  if (positive != null) {
    if (positive is! int || positive < 1) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'positiveWindowCount must be an integer >= 1.',
      );
    }
  }

  return AuthenticatedFallEvent(
    identity: identity,
    patientId: expectedPatientId,
    record: PatientFallEventRecord(
      eventId: displayId,
      startedAt: startedAt,
      resolvedAt: resolvedAt,
      status: status,
      confirmationResult: result,
    ),
  );
}

FallConfirmationStatus? _statusForCode(String code) {
  for (final status in FallConfirmationStatus.values) {
    if (status.code == code) {
      return status;
    }
  }
  return null;
}

FallConfirmationAction? _actionForCode(String code) {
  for (final action in FallConfirmationAction.values) {
    if (action.code == code) {
      return action;
    }
  }
  return null;
}

/// Map-based entry that reuses the frozen asset risk parser.
@visibleForTesting
RiskAssessmentSnapshot parseRiskAssessmentSnapshotFromMap(
  Map<String, dynamic> root,
) {
  return parseRiskAssessmentSnapshot(jsonEncode(root));
}
