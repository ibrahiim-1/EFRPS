import 'dart:convert';

/// Illustrative activity history for the patient preview.
///
/// Provenance: Report Figure 4.11(a) (printed page 59) illustrative
/// interval, 2026-09-09 10:00–10:20. The three recorded segments were
/// constructed through `ai.runtime.EFRPSPatientDecisionEngine
/// .add_activity_segment` and exported with `export_state()`; the runtime
/// enforced the activity labels, positive durations and non-overlap.
///
/// This is a separate synthetic scenario. It is not part of the archived
/// Step 3D patient history used by the risk and incident previews. The
/// 10:12–10:17 gap has no segment: it is not an activity.
const String kReportActivityHistoryAsset =
    'assets/demo/report_fig_4_11a_activity_history.json';

/// Activity labels accepted by the Python runtime (`VALID_ACTIVITIES`).
const Set<String> kRuntimeActivityLabels = {
  'WALKING',
  'WALKING_UPSTAIRS',
  'WALKING_DOWNSTAIRS',
  'SITTING',
  'STANDING',
  'LAYING',
  'SHUFFLING',
};

class ActivityHistoryParseFailure implements Exception {
  const ActivityHistoryParseFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One recorded segment, times kept as naive local [DateTime]s.
class ActivitySegmentRecord {
  const ActivitySegmentRecord({
    required this.activity,
    required this.startTime,
    required this.endTime,
  });

  /// Runtime activity code, e.g. `SITTING`.
  final String activity;
  final DateTime startTime;
  final DateTime endTime;

  Duration get duration => endTime.difference(startTime);

  /// Patient-facing label derived from the runtime code.
  String get displayLabel {
    switch (activity) {
      case 'WALKING':
        return 'Walking';
      case 'WALKING_UPSTAIRS':
        return 'Walking upstairs';
      case 'WALKING_DOWNSTAIRS':
        return 'Walking downstairs';
      case 'SITTING':
        return 'Sitting';
      case 'STANDING':
        return 'Standing';
      case 'LAYING':
        return 'Lying down';
      case 'SHUFFLING':
        return 'Shuffling';
    }
    return activity;
  }
}

/// One row in the coverage timeline: either a recorded segment or a gap.
class ActivityTimelineEntry {
  ActivityTimelineEntry.recorded(ActivitySegmentRecord this.segment)
    : startTime = segment.startTime,
      endTime = segment.endTime;

  const ActivityTimelineEntry.gap({
    required this.startTime,
    required this.endTime,
  }) : segment = null;

  /// Null for a period with no activity record.
  final ActivitySegmentRecord? segment;
  final DateTime startTime;
  final DateTime endTime;

  bool get isGap => segment == null;

  Duration get duration => endTime.difference(startTime);
}

/// Typed view of the activity-history asset.
///
/// Totals are derived from the intervals. Nothing here smooths
/// predictions, computes a baseline or scores risk. Recorded time is
/// recording coverage, not the waking-eligible denominator used by the
/// mobility-baseline engine.
class ActivityHistoryRecord {
  const ActivityHistoryRecord({
    required this.patientId,
    required this.intervalStart,
    required this.intervalEnd,
    required this.segments,
  });

  final String patientId;
  final DateTime intervalStart;
  final DateTime intervalEnd;

  /// Segments in chronological order, validated as non-overlapping and
  /// inside the interval.
  final List<ActivitySegmentRecord> segments;

  Duration get intervalDuration => intervalEnd.difference(intervalStart);

  Duration get recordedDuration {
    var total = Duration.zero;
    for (final segment in segments) {
      total += segment.duration;
    }
    return total;
  }

  Duration get unrecordedDuration => intervalDuration - recordedDuration;

  /// Chronological rows with gaps filled in where no segment exists.
  List<ActivityTimelineEntry> get timeline {
    final rows = <ActivityTimelineEntry>[];
    var cursor = intervalStart;
    for (final segment in segments) {
      if (segment.startTime.isAfter(cursor)) {
        rows.add(
          ActivityTimelineEntry.gap(
            startTime: cursor,
            endTime: segment.startTime,
          ),
        );
      }
      rows.add(ActivityTimelineEntry.recorded(segment));
      cursor = segment.endTime;
    }
    if (intervalEnd.isAfter(cursor)) {
      rows.add(
        ActivityTimelineEntry.gap(startTime: cursor, endTime: intervalEnd),
      );
    }
    return rows;
  }
}

/// Reads and validates the activity-history asset.
///
/// Throws [ActivityHistoryParseFailure] for malformed timestamps, unknown
/// activity labels, non-positive durations, segments outside the interval,
/// overlaps or out-of-order segments. Input is never repaired.
ActivityHistoryRecord parseActivityHistoryRecord(String source) {
  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException {
    throw const ActivityHistoryParseFailure(
      'Reference activity history could not be read.',
    );
  }
  if (decoded is! Map) {
    throw const ActivityHistoryParseFailure(
      'Reference activity history could not be read.',
    );
  }
  final root = _stringKeyed(decoded);
  final patientId = _requiredString(root, 'patient_id');
  final interval = _requiredMap(root, 'interval');
  final intervalStart = _requiredTime(interval, 'start_time');
  final intervalEnd = _requiredTime(interval, 'end_time');
  if (!intervalEnd.isAfter(intervalStart)) {
    throw const ActivityHistoryParseFailure(
      'Interval must have positive duration.',
    );
  }

  final rawSegments = root['activity_segments'];
  if (rawSegments is! List) {
    throw const ActivityHistoryParseFailure(
      'Missing or malformed activity_segments.',
    );
  }
  final segments = <ActivitySegmentRecord>[];
  DateTime? previousEnd;
  for (final item in rawSegments) {
    if (item is! Map) {
      throw const ActivityHistoryParseFailure(
        'Missing or malformed activity_segments.',
      );
    }
    final map = _stringKeyed(item);
    final activity = _requiredString(map, 'activity');
    if (!kRuntimeActivityLabels.contains(activity)) {
      throw ActivityHistoryParseFailure('Unknown activity $activity.');
    }
    final start = _requiredTime(map, 'start_time');
    final end = _requiredTime(map, 'end_time');
    if (map.containsKey('source') && map['source'] != null) {
      _requiredString(map, 'source');
    }
    if (!end.isAfter(start)) {
      throw const ActivityHistoryParseFailure(
        'Activity segment must have positive duration.',
      );
    }
    if (start.isBefore(intervalStart) || end.isAfter(intervalEnd)) {
      throw const ActivityHistoryParseFailure(
        'Activity segment lies outside the viewing interval.',
      );
    }
    if (previousEnd != null && start.isBefore(previousEnd)) {
      throw const ActivityHistoryParseFailure(
        'Activity-history segments overlap or are out of order.',
      );
    }
    segments.add(
      ActivitySegmentRecord(activity: activity, startTime: start, endTime: end),
    );
    previousEnd = end;
  }

  return ActivityHistoryRecord(
    patientId: patientId,
    intervalStart: intervalStart,
    intervalEnd: intervalEnd,
    segments: segments,
  );
}

/// `2026-09-09` for a naive local timestamp.
String formatDate(DateTime time) {
  return '${time.year.toString().padLeft(4, '0')}-'
      '${time.month.toString().padLeft(2, '0')}-'
      '${time.day.toString().padLeft(2, '0')}';
}

/// `10:08` for a naive local timestamp.
String formatClock(DateTime time) {
  return '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';
}

/// `15 min`, or `1 h 05 min` when an hour or more.
String formatMinutes(Duration duration) {
  final minutes = duration.inMinutes;
  if (duration.inSeconds % 60 != 0) {
    final seconds = duration.inSeconds % 60;
    return '$minutes min ${seconds}s';
  }
  if (minutes < 60) {
    return '$minutes min';
  }
  final hours = minutes ~/ 60;
  final remaining = (minutes % 60).toString().padLeft(2, '0');
  return '$hours h $remaining min';
}

Map<String, dynamic> _stringKeyed(Map<dynamic, dynamic> value) {
  return value.map((key, item) => MapEntry(key.toString(), item));
}

Map<String, dynamic> _requiredMap(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! Map) {
    throw ActivityHistoryParseFailure('Missing or malformed $key.');
  }
  return _stringKeyed(value);
}

String _requiredString(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String || value.trim().isEmpty) {
    throw ActivityHistoryParseFailure('Missing or malformed $key.');
  }
  return value;
}

/// Parses a naive ISO-8601 timestamp. Rejects timezone designators so the
/// source time basis is kept rather than converted.
DateTime _requiredTime(Map<String, dynamic> map, String key) {
  final text = _requiredString(map, key);
  final naive = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?$');
  if (!naive.hasMatch(text)) {
    throw ActivityHistoryParseFailure('Missing or malformed $key.');
  }
  final parsed = DateTime.tryParse(text);
  if (parsed == null) {
    throw ActivityHistoryParseFailure('Missing or malformed $key.');
  }
  return parsed;
}
