import '../auth/auth_models.dart';
import '../../features/patient/emergency/fall_confirmation_statuses.dart';
import 'fall_response_models.dart';
import 'fall_response_observation.dart';

/// Fall-response read/write boundary for the owning Patient only.
abstract class FallResponseService {
  String allocateCommandId({required AuthenticatedIdentity identity});

  Stream<FallResponseDocumentObservation<FallResponseWorkflow>> watchWorkflow({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String fallDocumentId,
  });

  Stream<FallResponseDocumentObservation<FallResponseCommand>> watchCommand({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String commandId,
  });

  Stream<FallResponseDocumentObservation<FallResponseReceipt>> watchReceipt({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String receiptId,
  });

  /// Lists recent commands for reload reconciliation (client filters by fall).
  Future<List<FallResponseCommand>> listRecentCommands({
    required AuthenticatedIdentity identity,
    required String patientId,
  });

  Future<void> submitCommand({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String fallDocumentId,
    required String commandId,
    required FallConfirmationAction action,
  });
}
