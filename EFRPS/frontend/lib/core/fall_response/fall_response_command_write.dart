import 'package:cloud_firestore/cloud_firestore.dart';

import '../../features/patient/emergency/fall_confirmation_statuses.dart';
import 'fall_response_schema.dart';

Map<String, Object> buildFallResponseCommandCreateData({
  required String commandId,
  required String patientId,
  required String fallDocumentId,
  required FallConfirmationAction action,
}) {
  return {
    FallResponseFields.schemaVersion: kFallResponseSchemaVersion,
    FallResponseFields.commandId: commandId,
    FallResponseFields.patientId: patientId,
    FallResponseFields.fallDocumentId: fallDocumentId,
    FallResponseFields.action: action.code,
    FallResponseFields.submittedAt: FieldValue.serverTimestamp(),
  };
}
