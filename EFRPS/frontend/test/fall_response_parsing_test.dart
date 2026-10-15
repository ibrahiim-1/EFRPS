import 'package:efrps_mobile/core/fall_response/fall_response_parsing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses workflow projection fixture fields', () {
    final workflow = parseFallResponseWorkflowDocument(
      fallDocumentId: 'fall_1',
      expectedPatientId: 'patient_1',
      data: {
        'schemaVersion': 1,
        'patientId': 'patient_1',
        'fallDocumentId': 'fall_1',
        'status': 'armed',
        'responseAvailable': true,
        'deadlineAt': '2026-10-12T00:00:30.000Z',
        'armedAt': '2026-10-12T00:00:00.000Z',
        'outcome': null,
        'action': null,
        'winningCommandId': null,
        'riskDocumentId': null,
        'clinicalResolvedAt': null,
        'updatedAt': '2026-10-12T00:00:00.000Z',
      },
      requireResolvedTimestamps: true,
    );
    expect(workflow.isResponseWindowOpen, isTrue);
    expect(workflow.deadlineAt.toUtc().toIso8601String(), contains('30'));
  });
}
