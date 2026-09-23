import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/links/mock_link_service.dart';
import 'package:efrps_mobile/core/records/mock_records_service.dart';
import 'package:efrps_mobile/core/records/records_models.dart';
import 'package:efrps_mobile/features/patient/data/activity_history_records.dart';
import 'package:efrps_mobile/features/patient/data/risk_assessment_snapshot.dart';

void main() {
  late MockLinkService links;
  late MockRecordsService records;

  const patientId = 'demo-patient-bilal';
  const caretakerId = 'demo-caretaker-nadia';
  const otherCaretakerId = 'demo-caretaker-farooq';

  ActivityHistoryRecord otherPatientHistory() {
    return ActivityHistoryRecord(
      patientId: 'EFRPS_DEMO_PATIENT_001',
      intervalStart: DateTime(2026, 9, 9, 10),
      intervalEnd: DateTime(2026, 9, 9, 10, 20),
      segments: const [],
    );
  }

  setUp(() {
    links = MockLinkService(
      knownPatientIds: [patientId],
      knownCaretakerIds: [caretakerId, otherCaretakerId],
    );
    records = MockRecordsService(
      linkService: links,
      activityHistories: [otherPatientHistory()],
    );
  });

  tearDown(() {
    records.dispose();
    links.dispose();
  });

  test('authorized patient with no records is distinct from denial', () {
    final request = links.sendLinkRequest(
      actorPatientId: patientId,
      caretakerId: caretakerId,
    );
    links.acceptLinkRequest(
      actorCaretakerId: caretakerId,
      requestId: request.requestId,
    );

    final activity = records.activityHistory(
      requestingCaretakerId: caretakerId,
      patientId: patientId,
    );
    expect(activity.isAuthorized, isTrue);
    expect(activity.hasRecord, isFalse);
    expect(activity.value, isNull);
    expect(activity.denial, isNull);
  });

  test('wrong caretaker, unknown patient, and ended link are denied', () {
    final request = links.sendLinkRequest(
      actorPatientId: patientId,
      caretakerId: caretakerId,
    );
    links.acceptLinkRequest(
      actorCaretakerId: caretakerId,
      requestId: request.requestId,
    );

    expect(
      records
          .activityHistory(
            requestingCaretakerId: otherCaretakerId,
            patientId: patientId,
          )
          .denial,
      RecordsAccessDenial.noActiveRelationship,
    );
    expect(
      records
          .activityHistory(
            requestingCaretakerId: caretakerId,
            patientId: 'unknown-patient',
          )
          .denial,
      RecordsAccessDenial.unknownPatient,
    );

    final unlink = links.requestUnlink(actorPatientId: patientId);
    links.approveUnlink(
      actorCaretakerId: caretakerId,
      requestId: unlink.requestId,
    );
    expect(
      records
          .recordSet(requestingCaretakerId: caretakerId, patientId: patientId)
          .denial,
      RecordsAccessDenial.noActiveRelationship,
    );
  });

  test('pending and rejected unlink keep access', () {
    final request = links.sendLinkRequest(
      actorPatientId: patientId,
      caretakerId: caretakerId,
    );
    links.acceptLinkRequest(
      actorCaretakerId: caretakerId,
      requestId: request.requestId,
    );

    final pending = links.requestUnlink(actorPatientId: patientId);
    expect(
      records
          .recordSet(requestingCaretakerId: caretakerId, patientId: patientId)
          .isAuthorized,
      isTrue,
    );

    links.rejectUnlink(
      actorCaretakerId: caretakerId,
      requestId: pending.requestId,
    );
    expect(
      records
          .recordSet(requestingCaretakerId: caretakerId, patientId: patientId)
          .isAuthorized,
      isTrue,
    );
  });

  test('risk snapshot map key cannot reassign a different patient', () {
    const referenceRisk = RiskAssessmentSnapshot(
      patientId: 'EFRPS_DEMO_PATIENT_001',
      calculatedAt: '2026-09-10T09:05:00',
      rawScore: 64,
      finalScore: 80,
      riskLevel: 'HIGH',
      recentSeriousFallEvent: RiskComponentReading.absent(),
      persistentShuffling: RiskComponentReading.absent(),
      possibleFallFrequency: RiskComponentReading.absent(),
      mobilityDecline: RiskComponentReading.absent(),
      safetyOverrides: [],
      baselineAvailable: null,
      validBaselineDays: null,
      currentDayValid: null,
      currentActiveRatio: null,
    );

    expect(
      () => MockRecordsService(
        linkService: links,
        riskAssessments: {patientId: referenceRisk},
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          contains('EFRPS_DEMO_PATIENT_001'),
        ),
      ),
    );
  });

  test('reference fixture stays under its original patient id', () {
    final request = links.sendLinkRequest(
      actorPatientId: patientId,
      caretakerId: caretakerId,
    );
    links.acceptLinkRequest(
      actorCaretakerId: caretakerId,
      requestId: request.requestId,
    );

    final bilal = records.activityHistory(
      requestingCaretakerId: caretakerId,
      patientId: patientId,
    );
    expect(bilal.hasRecord, isFalse);

    final deniedOther = records.activityHistory(
      requestingCaretakerId: caretakerId,
      patientId: 'EFRPS_DEMO_PATIENT_001',
    );
    expect(deniedOther.denial, RecordsAccessDenial.unknownPatient);
  });
}
