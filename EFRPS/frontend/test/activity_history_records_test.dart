import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:efrps_mobile/features/patient/data/activity_history_records.dart';

String _asset({
  String interval =
      '"start_time": "2026-09-09T10:00:00", '
      '"end_time": "2026-09-09T10:20:00"',
  required String segments,
}) {
  return '''
    {
      "patient_id": "EFRPS_DEMO_ACTIVITY_EXAMPLE_001",
      "interval": {$interval},
      "activity_segments": [$segments]
    }
  ''';
}

String _segment(String activity, String start, String end) {
  return '{"activity": "$activity", "start_time": "2026-09-09T$start:00", '
      '"end_time": "2026-09-09T$end:00", "source": "EFRPS_DECISION_LAYER"}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('report asset yields 15 min recorded and a 5 min gap', () async {
    final source = await rootBundle.loadString(kReportActivityHistoryAsset);
    final history = parseActivityHistoryRecord(source);

    expect(history.patientId, 'EFRPS_DEMO_ACTIVITY_EXAMPLE_001');
    expect(history.patientId, isNot('EFRPS_DEMO_PATIENT_001'));
    expect(formatDate(history.intervalStart), '2026-09-09');
    expect(formatClock(history.intervalStart), '10:00');
    expect(formatClock(history.intervalEnd), '10:20');
    expect(history.intervalDuration, const Duration(minutes: 20));
    expect(history.recordedDuration, const Duration(minutes: 15));
    expect(history.unrecordedDuration, const Duration(minutes: 5));
    expect(history.segments.map((s) => s.activity), [
      'SITTING',
      'WALKING',
      'STANDING',
    ]);

    final rows = history.timeline;
    expect(rows.length, 4);
    expect(rows[0].isGap, isFalse);
    expect(rows[0].segment!.displayLabel, 'Sitting');
    expect(rows[0].duration, const Duration(minutes: 8));
    expect(rows[1].segment!.displayLabel, 'Walking');
    expect(rows[1].duration, const Duration(minutes: 4));
    expect(rows[2].isGap, isTrue);
    expect(formatClock(rows[2].startTime), '10:12');
    expect(formatClock(rows[2].endTime), '10:17');
    expect(rows[2].duration, const Duration(minutes: 5));
    expect(rows[3].segment!.displayLabel, 'Standing');
    expect(rows[3].duration, const Duration(minutes: 3));
  });

  test('adjacent segments do not create a false gap', () {
    final history = parseActivityHistoryRecord(
      _asset(
        segments: [
          _segment('SITTING', '10:00', '10:08'),
          _segment('WALKING', '10:08', '10:20'),
        ].join(','),
      ),
    );

    expect(history.recordedDuration, const Duration(minutes: 20));
    expect(history.unrecordedDuration, Duration.zero);
    expect(history.timeline.where((row) => row.isGap), isEmpty);
    expect(history.timeline.length, 2);
  });

  test('leading and trailing uncovered time become gaps', () {
    final history = parseActivityHistoryRecord(
      _asset(segments: _segment('STANDING', '10:05', '10:15')),
    );

    final rows = history.timeline;
    expect(rows.length, 3);
    expect(rows.first.isGap, isTrue);
    expect(rows.first.duration, const Duration(minutes: 5));
    expect(rows.last.isGap, isTrue);
    expect(rows.last.duration, const Duration(minutes: 5));
    expect(history.recordedDuration, const Duration(minutes: 10));
    expect(history.unrecordedDuration, const Duration(minutes: 10));
  });

  test('overlapping segments are rejected', () {
    expect(
      () => parseActivityHistoryRecord(
        _asset(
          segments: [
            _segment('SITTING', '10:00', '10:10'),
            _segment('WALKING', '10:08', '10:12'),
          ].join(','),
        ),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
  });

  test('out-of-order segments are rejected', () {
    expect(
      () => parseActivityHistoryRecord(
        _asset(
          segments: [
            _segment('WALKING', '10:08', '10:12'),
            _segment('SITTING', '10:00', '10:08'),
          ].join(','),
        ),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
  });

  test('non-positive durations are rejected', () {
    expect(
      () => parseActivityHistoryRecord(
        _asset(segments: _segment('SITTING', '10:08', '10:08')),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
    expect(
      () => parseActivityHistoryRecord(
        _asset(segments: _segment('SITTING', '10:10', '10:08')),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
    expect(
      () => parseActivityHistoryRecord(
        _asset(
          interval:
              '"start_time": "2026-09-09T10:20:00", '
              '"end_time": "2026-09-09T10:00:00"',
          segments: '',
        ),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
  });

  test('segments outside the interval are rejected', () {
    expect(
      () => parseActivityHistoryRecord(
        _asset(segments: _segment('SITTING', '09:55', '10:05')),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
    expect(
      () => parseActivityHistoryRecord(
        _asset(segments: _segment('SITTING', '10:15', '10:25')),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
  });

  test('unknown labels, bad timestamps and timezones are rejected', () {
    expect(
      () => parseActivityHistoryRecord(
        _asset(segments: _segment('NAPPING', '10:00', '10:08')),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
    expect(
      () => parseActivityHistoryRecord(
        _asset(
          segments:
              '{"activity": "SITTING", "start_time": "not a time", '
              '"end_time": "2026-09-09T10:08:00"}',
        ),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
    expect(
      () => parseActivityHistoryRecord(
        _asset(
          segments:
              '{"activity": "SITTING", "start_time": "2026-09-09T10:00:00Z", '
              '"end_time": "2026-09-09T10:08:00Z"}',
        ),
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
    expect(
      () => parseActivityHistoryRecord('{'),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
    expect(
      () => parseActivityHistoryRecord(
        '{"interval": {}, "activity_segments": []}',
      ),
      throwsA(isA<ActivityHistoryParseFailure>()),
    );
  });

  test('empty segment list is one gap covering the interval', () {
    final history = parseActivityHistoryRecord(_asset(segments: ''));
    expect(history.recordedDuration, Duration.zero);
    expect(history.unrecordedDuration, const Duration(minutes: 20));
    expect(history.timeline.length, 1);
    expect(history.timeline.single.isGap, isTrue);
  });

  test('duration formatting', () {
    expect(formatMinutes(const Duration(minutes: 15)), '15 min');
    expect(formatMinutes(const Duration(minutes: 65)), '1 h 05 min');
    expect(formatMinutes(const Duration(minutes: 2, seconds: 30)), '2 min 30s');
  });
}
