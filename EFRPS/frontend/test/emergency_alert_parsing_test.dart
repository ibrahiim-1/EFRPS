import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_errors.dart';
import 'package:efrps_mobile/core/emergency_alerts/emergency_alert_parsing.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> validAlert({
  String documentId = 'fall_doc_1',
  String patientId = 'patient_1',
  String caretakerId = 'care_1',
  String linkId = 'rel_1',
  String status = 'EMERGENCY_USER_REQUESTED',
  String action = 'CALL_FOR_HELP',
  String clinical = '2026-03-02T10:00:05.995000',
  String createdAt = '2026-10-15T16:00:00.000000Z',
}) {
  return {
    'schemaVersion': 1,
    'alertId': documentId,
    'fallDocumentId': documentId,
    'patientId': patientId,
    'caretakerId': caretakerId,
    'linkId': linkId,
    'resolutionStatus': status,
    'resolutionAction': action,
    'clinicalResolvedAt': clinical,
    'createdAt': createdAt,
  };
}

void main() {
  test('parses valid help and timeout alerts with preserved precision', () {
    final help = parseEmergencyAlertDocument(
      documentId: 'fall_doc_1',
      expectedPatientId: 'patient_1',
      expectedCaretakerId: 'care_1',
      expectedLinkId: 'rel_1',
      data: validAlert(clinical: '2026-03-02T10:00:05.995000'),
    );
    expect(
      help.resolutionStatus,
      FallConfirmationStatus.emergencyUserRequested,
    );
    expect(help.clinicalResolvedAtText, '2026-03-02T10:00:05.995000');
    expect(help.createdAtText, '2026-10-15T16:00:00.000000Z');
    expect(help.clinicalResolvedAt.millisecond, 995);
    expect(help.clinicalResolvedAt.microsecond, 0);

    final timeout = parseEmergencyAlertDocument(
      documentId: 'fall_doc_2',
      expectedPatientId: 'patient_1',
      expectedCaretakerId: 'care_1',
      expectedLinkId: 'rel_1',
      data: validAlert(
        documentId: 'fall_doc_2',
        status: 'EMERGENCY_NO_RESPONSE',
        action: 'NO_RESPONSE',
        createdAt: '2026-10-15T16:00:00.500000Z',
      ),
    );
    expect(timeout.resolutionAction, FallConfirmationAction.noResponse);
    expect(timeout.createdAt.millisecond, 500);
    expect(timeout.createdAt.microsecond, 0);
  });

  test('rejects path and binding mismatches', () {
    expect(
      () => parseEmergencyAlertDocument(
        documentId: 'path_id',
        expectedPatientId: 'patient_1',
        expectedCaretakerId: 'care_1',
        expectedLinkId: 'rel_1',
        data: validAlert(documentId: 'other_id'),
      ),
      throwsA(isA<EmergencyAlertException>()),
    );
    expect(
      () => parseEmergencyAlertDocument(
        documentId: 'fall_doc_1',
        expectedPatientId: 'patient_1',
        expectedCaretakerId: 'care_1',
        expectedLinkId: 'rel_1',
        data: validAlert(patientId: 'wrong'),
      ),
      throwsA(isA<EmergencyAlertException>()),
    );
    expect(
      () => parseEmergencyAlertDocument(
        documentId: 'fall_doc_1',
        expectedPatientId: 'patient_1',
        expectedCaretakerId: 'care_1',
        expectedLinkId: 'rel_1',
        data: validAlert(linkId: 'rel_other'),
      ),
      throwsA(isA<EmergencyAlertException>()),
    );
  });

  test('rejects malformed timestamps and status/action pairs', () {
    expect(
      () => parseEmergencyAlertDocument(
        documentId: 'fall_doc_1',
        expectedPatientId: 'patient_1',
        expectedCaretakerId: 'care_1',
        expectedLinkId: 'rel_1',
        data: validAlert(createdAt: '2026-10-15T16:00:00Z'),
      ),
      throwsA(isA<EmergencyAlertException>()),
    );
    expect(
      () => parseEmergencyAlertDocument(
        documentId: 'fall_doc_1',
        expectedPatientId: 'patient_1',
        expectedCaretakerId: 'care_1',
        expectedLinkId: 'rel_1',
        data: validAlert(clinical: '2026-03-02T10:00:05.995000Z'),
      ),
      throwsA(isA<EmergencyAlertException>()),
    );
    expect(
      () => parseEmergencyAlertDocument(
        documentId: 'fall_doc_1',
        expectedPatientId: 'patient_1',
        expectedCaretakerId: 'care_1',
        expectedLinkId: 'rel_1',
        data: validAlert(status: 'DISMISSED', action: 'IM_OK'),
      ),
      throwsA(isA<EmergencyAlertException>()),
    );
    expect(
      () => parseEmergencyAlertDocument(
        documentId: 'fall_doc_1',
        expectedPatientId: 'patient_1',
        expectedCaretakerId: 'care_1',
        expectedLinkId: 'rel_1',
        data: validAlert(
          status: 'EMERGENCY_USER_REQUESTED',
          action: 'NO_RESPONSE',
        ),
      ),
      throwsA(isA<EmergencyAlertException>()),
    );
  });

  test('fixed-precision UTC helper rejects variable precision', () {
    expect(
      () => requireFixedPrecisionUtcCreatedAt('2026-10-15T16:00:00.5Z'),
      throwsA(isA<EmergencyAlertException>()),
    );
    final ok = requireFixedPrecisionUtcCreatedAt('2026-10-15T16:00:00.000001Z');
    expect(ok.$1, '2026-10-15T16:00:00.000001Z');
  });
}
