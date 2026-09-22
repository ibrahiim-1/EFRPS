import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:efrps_mobile/features/patient/data/patient_fall_event_records.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('exported reference asset keeps the four recorded events', () async {
    final source = await rootBundle.loadString(kPatientFallEventsAsset);
    final history = parsePatientFallEventHistory(source);

    expect(history.patientId, 'EFRPS_DEMO_PATIENT_001');
    expect(history.events.map((e) => e.eventId), [
      'PFE_1001',
      'PFE_1002',
      'PFE_1003',
      'PFE_1004',
    ]);
    expect(history.events.map((e) => e.status), [
      FallConfirmationStatus.dismissed,
      FallConfirmationStatus.dismissed,
      FallConfirmationStatus.emergencyNoResponse,
      FallConfirmationStatus.emergencyUserRequested,
    ]);
    expect(history.events.map((e) => e.confirmationResult), [
      FallConfirmationAction.imOk,
      FallConfirmationAction.imOk,
      FallConfirmationAction.noResponse,
      FallConfirmationAction.callForHelp,
    ]);
    expect(history.events.first.startedAt, '2026-09-09T12:00:00');
    expect(history.events.first.resolvedAt, '2026-09-09T12:00:10');
    expect(history.events.last.startedAt, '2026-09-10T09:00:00');
    expect(history.events.last.resolvedAt, '2026-09-10T09:00:10');
  });

  test('newest first orders by started_at text', () async {
    final source = await rootBundle.loadString(kPatientFallEventsAsset);
    final history = parsePatientFallEventHistory(source);

    expect(history.newestFirst.map((e) => e.eventId), [
      'PFE_1004',
      'PFE_1003',
      'PFE_1002',
      'PFE_1001',
    ]);
    expect(history.byId('PFE_1003')?.outcomeTitle, 'Emergency: no response');
    expect(history.byId('missing'), isNull);
  });

  test('outcome text matches the recorded action', () {
    const dismissed = PatientFallEventRecord(
      eventId: 'a',
      startedAt: '2026-09-09T12:00:00',
      resolvedAt: '2026-09-09T12:00:10',
      status: FallConfirmationStatus.dismissed,
      confirmationResult: FallConfirmationAction.imOk,
    );
    const noResponse = PatientFallEventRecord(
      eventId: 'b',
      startedAt: '2026-09-09T19:30:00',
      resolvedAt: '2026-09-09T19:30:10',
      status: FallConfirmationStatus.emergencyNoResponse,
      confirmationResult: FallConfirmationAction.noResponse,
    );
    const helpRequested = PatientFallEventRecord(
      eventId: 'c',
      startedAt: '2026-09-10T09:00:00',
      resolvedAt: '2026-09-10T09:00:10',
      status: FallConfirmationStatus.emergencyUserRequested,
      confirmationResult: FallConfirmationAction.callForHelp,
    );

    expect(dismissed.outcomeTitle, 'Possible-fall alert dismissed');
    expect(dismissed.outcomeExplanation, "Patient selected I'M OK.");
    expect(dismissed.isEmergency, isFalse);
    expect(noResponse.outcomeTitle, 'Emergency: no response');
    expect(noResponse.outcomeExplanation, 'The confirmation period expired.');
    expect(noResponse.isEmergency, isTrue);
    expect(helpRequested.outcomeTitle, 'Emergency: help requested');
    expect(helpRequested.outcomeExplanation, 'Patient selected CALL FOR HELP.');
    expect(helpRequested.isEmergency, isTrue);
  });

  test('unknown status is rejected', () {
    const source = '''
      {
        "patient_id": "P",
        "fall_events": [
          {
            "event_id": "X",
            "started_at": "2026-09-09T12:00:00",
            "status": "CONFIRMED_FALL",
            "resolved_at": "2026-09-09T12:00:10",
            "confirmation_result": "IM_OK"
          }
        ]
      }
    ''';
    expect(
      () => parsePatientFallEventHistory(source),
      throwsA(isA<FallEventRecordsParseFailure>()),
    );
  });

  test('status and action mismatch is rejected', () {
    const source = '''
      {
        "patient_id": "P",
        "fall_events": [
          {
            "event_id": "X",
            "started_at": "2026-09-09T12:00:00",
            "status": "DISMISSED",
            "resolved_at": "2026-09-09T12:00:10",
            "confirmation_result": "CALL_FOR_HELP"
          }
        ]
      }
    ''';
    expect(
      () => parsePatientFallEventHistory(source),
      throwsA(isA<FallEventRecordsParseFailure>()),
    );
  });

  test('resolved event without resolution time is rejected', () {
    const source = '''
      {
        "patient_id": "P",
        "fall_events": [
          {
            "event_id": "X",
            "started_at": "2026-09-09T12:00:00",
            "status": "EMERGENCY_NO_RESPONSE",
            "confirmation_result": "NO_RESPONSE"
          }
        ]
      }
    ''';
    expect(
      () => parsePatientFallEventHistory(source),
      throwsA(isA<FallEventRecordsParseFailure>()),
    );
  });

  test('missing patient id, malformed JSON and duplicate ids are rejected', () {
    expect(
      () => parsePatientFallEventHistory('{"fall_events": []}'),
      throwsA(isA<FallEventRecordsParseFailure>()),
    );
    expect(
      () => parsePatientFallEventHistory('{'),
      throwsA(isA<FallEventRecordsParseFailure>()),
    );
    const duplicate = '''
      {
        "patient_id": "P",
        "fall_events": [
          {"event_id": "X", "started_at": "2026-09-09T12:00:00",
           "status": "DISMISSED", "resolved_at": "2026-09-09T12:00:10",
           "confirmation_result": "IM_OK"},
          {"event_id": "X", "started_at": "2026-09-09T13:00:00",
           "status": "DISMISSED", "resolved_at": "2026-09-09T13:00:10",
           "confirmation_result": "IM_OK"}
        ]
      }
    ''';
    expect(
      () => parsePatientFallEventHistory(duplicate),
      throwsA(isA<FallEventRecordsParseFailure>()),
    );
  });

  test('empty event list parses without inventing records', () {
    final history = parsePatientFallEventHistory(
      '{"patient_id": "P", "fall_events": []}',
    );
    expect(history.events, isEmpty);
    expect(history.newestFirst, isEmpty);
  });
}
