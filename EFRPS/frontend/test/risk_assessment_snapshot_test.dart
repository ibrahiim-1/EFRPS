import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:efrps_mobile/features/patient/data/risk_assessment_snapshot.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('verified repeated-emergency asset keeps recorded values', () async {
    final source = await rootBundle.loadString(
      kRepeatedEmergencyRiskSnapshotAsset,
    );
    final snapshot = parseRiskAssessmentSnapshot(source);

    expect(snapshot.patientId, 'EFRPS_DEMO_PATIENT_001');
    expect(snapshot.calculatedAt, '2026-09-10T09:05:00');
    expect(snapshot.rawScore, 64);
    expect(snapshot.finalScore, 80);
    expect(snapshot.riskLevel, 'HIGH');
    expect(snapshot.scoreLabel, '80 / 100 — HIGH');
    expect(snapshot.subtotalLabel, 'Factor subtotal: 64 points');
    expect(snapshot.recentSeriousFallEvent.points, 40);
    expect(snapshot.recentSeriousFallEvent.maximum, 40);
    expect(snapshot.recentSeriousFallEvent.available, isNull);
    expect(snapshot.persistentShuffling.points, 18);
    expect(snapshot.persistentShuffling.maximum, 25);
    expect(snapshot.persistentShuffling.available, isTrue);
    expect(snapshot.possibleFallFrequency.points, 6);
    expect(snapshot.possibleFallFrequency.maximum, 15);
    expect(snapshot.possibleFallFrequency.available, isNull);
    expect(snapshot.mobilityDecline.points, 0);
    expect(snapshot.mobilityDecline.maximum, 20);
    expect(snapshot.mobilityDecline.available, isFalse);
    expect(
      snapshot.mobilityDecline.measuredLabel(requireExplicitlyAvailable: true),
      'Unavailable',
    );
    expect(snapshot.safetyOverrides, [
      'TWO_OR_MORE_SERIOUS_EVENTS_7D_MINIMUM_80',
    ]);
    expect(snapshot.overrideLines, [
      'Two or more serious emergencies within seven days set a minimum score of 80.',
    ]);
    expect(snapshot.baselineAvailable, isTrue);
    expect(snapshot.validBaselineDays, 7);
    expect(snapshot.currentDayValid, isFalse);
    expect(snapshot.currentActiveRatio, isNull);
    expect(snapshot.baselineLabel, 'Baseline established using 7 valid days.');
    expect(snapshot.showInsufficientCurrentDayCoverage, isTrue);
  });

  test('missing score fields do not become zero or LOW', () {
    const source = '''
      {
        "calculated_at": "2026-09-10T09:05:00",
        "risk": {
          "raw_score": 64,
          "components": {},
          "safety_overrides": []
        }
      }
    ''';

    expect(
      () => parseRiskAssessmentSnapshot(source),
      throwsA(isA<RiskSnapshotParseFailure>()),
    );
  });

  test('non-integer final score is rejected', () {
    const source = '''
      {
        "calculated_at": "2026-09-10T09:05:00",
        "risk": {
          "raw_score": 64,
          "final_score": 80.5,
          "risk_level": "HIGH",
          "components": {},
          "safety_overrides": []
        }
      }
    ''';

    expect(
      () => parseRiskAssessmentSnapshot(source),
      throwsA(isA<RiskSnapshotParseFailure>()),
    );
  });

  test('malformed JSON is rejected', () {
    expect(
      () => parseRiskAssessmentSnapshot('{'),
      throwsA(isA<RiskSnapshotParseFailure>()),
    );
  });

  test('mobility without an available flag is not a measured zero', () {
    const source = '''
      {
        "calculated_at": "2026-09-10T09:05:00",
        "risk": {
          "raw_score": 64,
          "final_score": 80,
          "risk_level": "HIGH",
          "components": {
            "mobility_decline": {
              "points": 0,
              "maximum": 20,
              "decline_ratio": null
            }
          },
          "safety_overrides": []
        }
      }
    ''';

    final snapshot = parseRiskAssessmentSnapshot(source);

    expect(snapshot.mobilityDecline.available, isNull);
    expect(snapshot.mobilityDecline.points, 0);
    expect(
      snapshot.mobilityDecline.measuredLabel(requireExplicitlyAvailable: true),
      'Unavailable',
    );
    expect(snapshot.baselineAvailable, isNull);
    expect(snapshot.baselineLabel, 'Unavailable');
    expect(snapshot.currentDayValid, isNull);
    expect(snapshot.showInsufficientCurrentDayCoverage, isFalse);
    expect(snapshot.currentActiveRatio, isNull);
    expect(snapshot.overrideLines, isEmpty);
  });
}
