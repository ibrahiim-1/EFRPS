import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/fall_response/firestore_fall_response_service.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_schema.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

const _identity = AuthenticatedIdentity(
  uid: 'patient_1',
  email: 'p@example.com',
  emailVerified: true,
);

FirestoreFallResponseService _service(FakeFirebaseFirestore firestore) {
  return FirestoreFallResponseService(
    firestore: firestore,
    currentUidReader: () => 'patient_1',
  );
}

void main() {
  test('submitCommand writes create-only payload with server timestamp', () async {
    final firestore = FakeFirebaseFirestore();
    final service = _service(firestore);
    final commandId = service.allocateCommandId(identity: _identity);
    await service.submitCommand(
      identity: _identity,
      patientId: 'patient_1',
      fallDocumentId: 'fall_1',
      commandId: commandId,
      action: FallConfirmationAction.imOk,
    );
    final snap = await firestore
        .doc(FallResponsePaths.commandDocument('patient_1', commandId))
        .get();
    expect(snap.exists, isTrue);
    expect(snap.data()![FallResponseFields.action], 'IM_OK');
    expect(snap.data()![FallResponseFields.submittedAt], isNotNull);
  });

  test('watchWorkflow maps armed projection', () async {
    final firestore = FakeFirebaseFirestore();
    await firestore
        .doc(FallResponsePaths.workflowDocument('patient_1', 'fall_1'))
        .set({
          'schemaVersion': 1,
          'patientId': 'patient_1',
          'fallDocumentId': 'fall_1',
          'status': 'armed',
          'responseAvailable': true,
          'deadlineAt': Timestamp.fromDate(DateTime.utc(2026, 10, 12, 0, 0, 30)),
          'armedAt': Timestamp.fromDate(DateTime.utc(2026, 10, 12)),
          'outcome': null,
          'action': null,
          'winningCommandId': null,
          'riskDocumentId': null,
          'clinicalResolvedAt': null,
          'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 10, 12)),
        });
    final service = _service(firestore);
    final observation = await service
        .watchWorkflow(
          identity: _identity,
          patientId: 'patient_1',
          fallDocumentId: 'fall_1',
        )
        .first;
    expect(observation.isServerConfirmed, isTrue);
    expect(observation.value?.isResponseWindowOpen, isTrue);
  });
}
