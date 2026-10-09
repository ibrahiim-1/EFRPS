import 'dart:convert';

/// Repeated-emergency reference snapshot for the patient risk preview.
///
/// Source scenario: the fourth snapshot returned by
/// `python -m ai.verification.verify_step3d` (run from the EFRPS project
/// root). That call uses patient `EFRPS_DEMO_PATIENT_001` and
/// `REPEATED_EVENT_TIME` 2026-09-10 09:05, after the synthetic
/// repeated-emergency sequence. The returned object compared equal to
/// `ai/evaluation/DecisionEngine/step3d_final_risk_snapshot.json`.
///
/// This asset is that verified JSON, copied unchanged. Dart only reads it.
const String kRepeatedEmergencyRiskSnapshotAsset =
    'assets/demo/step3d_repeated_emergency_risk_snapshot.json';

/// Display text for a recorded override code.
///
/// This does not decide whether an override applies. The Python snapshot
/// already lists the codes that were applied.
const Map<String, String> kRiskOverrideExplanations = {
  'TWO_OR_MORE_SERIOUS_EVENTS_7D_MINIMUM_80':
      'Two or more serious emergencies within seven days set a minimum score of 80.',
};

class RiskSnapshotParseFailure implements Exception {
  const RiskSnapshotParseFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One contributing-factor object as stored in the snapshot.
///
/// Missing fields stay null. They are not replaced with zero or false.
class RiskComponentReading {
  const RiskComponentReading({this.points, this.maximum, this.available});

  const RiskComponentReading.absent()
    : points = null,
      maximum = null,
      available = null;

  final int? points;
  final int? maximum;

  /// Null when the snapshot has no `available` field.
  final bool? available;

  /// Points out of the recorded maximum.
  ///
  /// When [requireExplicitlyAvailable] is true, a missing or false
  /// `available` flag is shown as unavailable rather than as a measured
  /// `points / maximum` result.
  String measuredLabel({bool requireExplicitlyAvailable = false}) {
    final blocked =
        available == false || (requireExplicitlyAvailable && available != true);
    if (blocked || points == null || maximum == null) {
      return 'Unavailable';
    }
    return '$points / $maximum';
  }
}

/// Typed view of a verified risk snapshot.
///
/// Values are copied from JSON. Nothing here sums factors, classifies a
/// score, or applies a safety override.
class RiskAssessmentSnapshot {
  const RiskAssessmentSnapshot({
    this.patientId,
    required this.calculatedAt,
    required this.rawScore,
    required this.finalScore,
    required this.riskLevel,
    required this.recentSeriousFallEvent,
    required this.persistentShuffling,
    required this.possibleFallFrequency,
    required this.mobilityDecline,
    required this.safetyOverrides,
    this.reasons = const <String>[],
    required this.baselineAvailable,
    required this.validBaselineDays,
    required this.currentDayValid,
    required this.currentActiveRatio,
  });

  /// Source `patient_id` when the snapshot recorded one.
  ///
  /// Mock storage must keep this owner. A map key cannot reassign the
  /// snapshot to a different patient.
  final String? patientId;

  /// Original `calculated_at` text. Not parsed into a timezone.
  final String calculatedAt;
  final int rawScore;
  final int finalScore;
  final String riskLevel;
  final RiskComponentReading recentSeriousFallEvent;
  final RiskComponentReading persistentShuffling;
  final RiskComponentReading possibleFallFrequency;
  final RiskComponentReading mobilityDecline;
  final List<String> safetyOverrides;

  /// Supplied engine explanation strings (`risk.reasons`). Never invented.
  final List<String> reasons;

  final bool? baselineAvailable;
  final int? validBaselineDays;
  final bool? currentDayValid;
  final double? currentActiveRatio;

  /// Fixed V1 display scale. Not derived from the factor points.
  String get scoreLabel => '$finalScore / 100 — $riskLevel';

  String get subtotalLabel => 'Factor subtotal: $rawScore points';

  String get assessedLabel => 'Assessed: $calculatedAt';

  String get baselineLabel {
    if (baselineAvailable == true && validBaselineDays != null) {
      return 'Baseline established using $validBaselineDays valid days.';
    }
    return 'Unavailable';
  }

  bool get showInsufficientCurrentDayCoverage => currentDayValid == false;

  List<String> get overrideLines {
    return [
      for (final code in safetyOverrides)
        kRiskOverrideExplanations[code] ?? code,
    ];
  }
}

/// Reads a Step 3D risk snapshot.
///
/// Throws [RiskSnapshotParseFailure] when required score data is missing or
/// a present field has the wrong type. Missing optional fields stay null.
RiskAssessmentSnapshot parseRiskAssessmentSnapshot(String source) {
  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException {
    throw const RiskSnapshotParseFailure(
      'Reference assessment could not be read.',
    );
  }
  if (decoded is! Map) {
    throw const RiskSnapshotParseFailure(
      'Reference assessment could not be read.',
    );
  }
  final root = _stringKeyed(decoded);
  final patientId = _optionalString(root, 'patient_id');
  final calculatedAt = _requiredString(root, 'calculated_at');
  final risk = _requiredMap(root, 'risk');
  final rawScore = _requiredInt(risk, 'raw_score');
  final finalScore = _requiredInt(risk, 'final_score');
  final riskLevel = _requiredString(risk, 'risk_level');
  final components = _requiredMap(risk, 'components');
  final overrides = _requiredStringList(risk, 'safety_overrides');
  final reasons = risk.containsKey('reasons') && risk['reasons'] != null
      ? _requiredStringList(risk, 'reasons')
      : const <String>[];

  final recent = _readComponent(components, 'recent_serious_fall_event');
  final shuffling = _readComponent(components, 'persistent_shuffling');
  final frequency = _readComponent(components, 'possible_fall_frequency');
  final mobility = _readComponent(components, 'mobility_decline');

  bool? baselineAvailable;
  int? validBaselineDays;
  bool? currentDayValid;
  double? currentActiveRatio;
  if (root.containsKey('mobility_inputs') && root['mobility_inputs'] != null) {
    final inputs = _requiredMap(root, 'mobility_inputs');
    baselineAvailable = _optionalBool(inputs, 'baseline_available');
    validBaselineDays = _optionalInt(inputs, 'valid_baseline_days');
    currentDayValid = _optionalBool(inputs, 'current_day_valid');
    currentActiveRatio = _optionalDouble(inputs, 'current_active_ratio');
    _optionalDouble(inputs, 'baseline_active_ratio');
    _optionalDouble(inputs, 'current_day_waking_hours');
    _optionalStringList(inputs, 'baseline_days_used');
  }

  return RiskAssessmentSnapshot(
    patientId: patientId,
    calculatedAt: calculatedAt,
    rawScore: rawScore,
    finalScore: finalScore,
    riskLevel: riskLevel,
    recentSeriousFallEvent: recent,
    persistentShuffling: shuffling,
    possibleFallFrequency: frequency,
    mobilityDecline: mobility,
    safetyOverrides: overrides,
    reasons: reasons,
    baselineAvailable: baselineAvailable,
    validBaselineDays: validBaselineDays,
    currentDayValid: currentDayValid,
    currentActiveRatio: currentActiveRatio,
  );
}

Map<String, dynamic> _stringKeyed(Map<dynamic, dynamic> value) {
  return value.map((key, item) => MapEntry(key.toString(), item));
}

Map<String, dynamic> _requiredMap(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! Map) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  return _stringKeyed(value);
}

String _requiredString(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String || value.trim().isEmpty) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  return value;
}

String? _optionalString(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key) || map[key] == null) {
    return null;
  }
  return _requiredString(map, key);
}

int _requiredInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  return value;
}

List<String> _requiredStringList(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key)) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  return _stringList(map[key], key);
}

void _optionalStringList(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key) || map[key] == null) {
    return;
  }
  _stringList(map[key], key);
}

List<String> _stringList(Object? value, String key) {
  if (value is! List) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  final items = <String>[];
  for (final item in value) {
    if (item is! String) {
      throw RiskSnapshotParseFailure('Missing or malformed $key.');
    }
    items.add(item);
  }
  return items;
}

int? _optionalInt(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key) || map[key] == null) {
    return null;
  }
  final value = map[key];
  if (value is! int) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  return value;
}

bool? _optionalBool(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key) || map[key] == null) {
    return null;
  }
  final value = map[key];
  if (value is! bool) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  return value;
}

double? _optionalDouble(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key) || map[key] == null) {
    return null;
  }
  final value = map[key];
  if (value is! num) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  return value.toDouble();
}

RiskComponentReading _readComponent(
  Map<String, dynamic> components,
  String key,
) {
  if (!components.containsKey(key) || components[key] == null) {
    return const RiskComponentReading.absent();
  }
  final value = components[key];
  if (value is! Map) {
    throw RiskSnapshotParseFailure('Missing or malformed $key.');
  }
  final map = _stringKeyed(value);
  _optionalDouble(map, 'decline_ratio');
  _optionalDouble(map, 'ratio');
  _optionalDouble(map, 'most_recent_age_hours');
  _optionalInt(map, 'serious_events_7d');
  _optionalInt(map, 'dismissed_events_24h');
  return RiskComponentReading(
    points: _optionalInt(map, 'points'),
    maximum: _optionalInt(map, 'maximum'),
    available: _optionalBool(map, 'available'),
  );
}
