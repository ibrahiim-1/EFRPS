import 'dart:convert';

import '../emergency/fall_confirmation_statuses.dart';

/// Reference fall-event history for the patient incident-log preview.
///
/// Source: `ai/evaluation/DecisionEngine/step3d_patient_engine_state.json`,
/// loaded through `ai.runtime.load_patient_state`. Before export, that
/// engine's `calculate_risk` at the archived snapshot's `calculated_at`
/// (2026-09-10T09:05:00) compared equal to
/// `ai/evaluation/DecisionEngine/step3d_final_risk_snapshot.json`.
///
/// The asset holds the state's `patient_id` and its `fall_events` array
/// unchanged. Dart reads the records; it does not resolve or score them.
const String kPatientFallEventsAsset =
    'assets/demo/step3d_patient_fall_events.json';

class FallEventRecordsParseFailure implements Exception {
  const FallEventRecordsParseFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One record from the `fall_events` array.
///
/// Values are copied from JSON. Times stay as the source strings.
class PatientFallEventRecord {
  const PatientFallEventRecord({
    required this.eventId,
    required this.startedAt,
    required this.resolvedAt,
    required this.status,
    required this.confirmationResult,
  });

  final String eventId;

  /// Original `started_at` text. Not parsed into a timezone.
  final String startedAt;

  /// Original `resolved_at` text, or null when the record has none.
  final String? resolvedAt;

  /// Recorded runtime status code, e.g. `EMERGENCY_NO_RESPONSE`.
  final FallConfirmationStatus status;

  /// Recorded runtime action code, or null when the record has none.
  final FallConfirmationAction? confirmationResult;

  bool get isEmergency => status.isEmergency;

  /// Short outcome heading from the recorded status.
  String get outcomeTitle {
    switch (status) {
      case FallConfirmationStatus.dismissed:
        return 'Possible-fall alert dismissed';
      case FallConfirmationStatus.emergencyNoResponse:
        return 'Emergency: no response';
      case FallConfirmationStatus.emergencyUserRequested:
        return 'Emergency: help requested';
      case FallConfirmationStatus.possibleFall:
        return 'Possible fall awaiting response';
    }
  }

  /// Explanation matching the recorded action.
  String get outcomeExplanation {
    switch (status) {
      case FallConfirmationStatus.dismissed:
        return "Patient selected I'M OK.";
      case FallConfirmationStatus.emergencyNoResponse:
        return 'The confirmation period expired.';
      case FallConfirmationStatus.emergencyUserRequested:
        return 'Patient selected CALL FOR HELP.';
      case FallConfirmationStatus.possibleFall:
        return 'No response has been recorded.';
    }
  }

  /// Short response line for list cards.
  String get responseLine {
    switch (status) {
      case FallConfirmationStatus.dismissed:
        return "Response: I'M OK";
      case FallConfirmationStatus.emergencyNoResponse:
        return 'Response period expired';
      case FallConfirmationStatus.emergencyUserRequested:
        return 'Response: CALL FOR HELP';
      case FallConfirmationStatus.possibleFall:
        return 'Response pending';
    }
  }
}

/// Typed view of the exported patient history asset.
class PatientFallEventHistory {
  const PatientFallEventHistory({
    required this.patientId,
    required this.events,
  });

  final String patientId;

  /// Records in source order.
  final List<PatientFallEventRecord> events;

  /// Records ordered newest first by `started_at` text.
  ///
  /// The source uses ISO-8601 naive timestamps, so string order is time
  /// order. Ties keep source order.
  List<PatientFallEventRecord> get newestFirst {
    final sorted = List<PatientFallEventRecord>.of(events);
    sorted.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return sorted;
  }

  PatientFallEventRecord? byId(String eventId) {
    for (final event in events) {
      if (event.eventId == eventId) {
        return event;
      }
    }
    return null;
  }
}

/// Reads the exported patient fall-event history.
///
/// Throws [FallEventRecordsParseFailure] when required fields are missing,
/// have the wrong type, or use a status/action code the runtime does not
/// define. Nothing is defaulted.
PatientFallEventHistory parsePatientFallEventHistory(String source) {
  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException {
    throw const FallEventRecordsParseFailure(
      'Reference incident records could not be read.',
    );
  }
  if (decoded is! Map) {
    throw const FallEventRecordsParseFailure(
      'Reference incident records could not be read.',
    );
  }
  final root = _stringKeyed(decoded);
  final patientId = _requiredString(root, 'patient_id');
  final rawEvents = root['fall_events'];
  if (rawEvents is! List) {
    throw const FallEventRecordsParseFailure(
      'Missing or malformed fall_events.',
    );
  }
  final events = <PatientFallEventRecord>[];
  final seenIds = <String>{};
  for (final item in rawEvents) {
    if (item is! Map) {
      throw const FallEventRecordsParseFailure(
        'Missing or malformed fall_events.',
      );
    }
    final event = _readEvent(_stringKeyed(item));
    if (!seenIds.add(event.eventId)) {
      throw FallEventRecordsParseFailure(
        'Duplicate event_id ${event.eventId}.',
      );
    }
    events.add(event);
  }
  return PatientFallEventHistory(patientId: patientId, events: events);
}

PatientFallEventRecord _readEvent(Map<String, dynamic> map) {
  final eventId = _requiredString(map, 'event_id');
  final startedAt = _requiredString(map, 'started_at');
  final resolvedAt = _optionalString(map, 'resolved_at');
  final statusCode = _requiredString(map, 'status');
  final resultCode = _optionalString(map, 'confirmation_result');
  _optionalNum(map, 'peak_fall_probability');
  _optionalInt(map, 'positive_window_count');

  final status = _statusForCode(statusCode);
  if (status == null) {
    throw FallEventRecordsParseFailure('Unknown status $statusCode.');
  }
  FallConfirmationAction? result;
  if (resultCode != null) {
    result = _actionForCode(resultCode);
    if (result == null) {
      throw FallEventRecordsParseFailure(
        'Unknown confirmation_result $resultCode.',
      );
    }
    if (statusForAction(result) != status) {
      throw FallEventRecordsParseFailure(
        'Status $statusCode does not match action $resultCode.',
      );
    }
  }
  if (status.isFinal && (result == null || resolvedAt == null)) {
    throw FallEventRecordsParseFailure(
      'Resolved event $eventId is missing its action or resolution time.',
    );
  }
  return PatientFallEventRecord(
    eventId: eventId,
    startedAt: startedAt,
    resolvedAt: resolvedAt,
    status: status,
    confirmationResult: result,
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

Map<String, dynamic> _stringKeyed(Map<dynamic, dynamic> value) {
  return value.map((key, item) => MapEntry(key.toString(), item));
}

String _requiredString(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String || value.trim().isEmpty) {
    throw FallEventRecordsParseFailure('Missing or malformed $key.');
  }
  return value;
}

String? _optionalString(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key) || map[key] == null) {
    return null;
  }
  final value = map[key];
  if (value is! String || value.trim().isEmpty) {
    throw FallEventRecordsParseFailure('Missing or malformed $key.');
  }
  return value;
}

void _optionalNum(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key) || map[key] == null) {
    return;
  }
  if (map[key] is! num) {
    throw FallEventRecordsParseFailure('Missing or malformed $key.');
  }
}

void _optionalInt(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key) || map[key] == null) {
    return;
  }
  if (map[key] is! int) {
    throw FallEventRecordsParseFailure('Missing or malformed $key.');
  }
}
