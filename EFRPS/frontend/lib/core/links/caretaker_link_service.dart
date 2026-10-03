import '../auth/auth_models.dart';
import 'authenticated_link_models.dart';
import 'authenticated_link_observation.dart';

/// Async authenticated patient–caretaker link/unlink operations.
///
/// Ownership always comes from [AuthenticatedIdentity.uid]. Callers must not
/// pass demo identities. Does not send notifications or open record access.
abstract class CaretakerLinkService {
  String allocateLinkRequestId({required AuthenticatedIdentity identity});

  String allocateUnlinkRequestId({required AuthenticatedIdentity identity});

  Stream<PatientLinkStateObservation> watchPatientLinkState({
    required AuthenticatedIdentity identity,
  });

  Stream<LinkRequestListObservation> watchPatientLinkRequests({
    required AuthenticatedIdentity identity,
  });

  Stream<LinkRequestListObservation> watchCaretakerLinkRequests({
    required AuthenticatedIdentity identity,
  });

  Stream<UnlinkRequestListObservation> watchCaretakerUnlinkRequests({
    required AuthenticatedIdentity identity,
  });

  Stream<UnlinkRequestListObservation> watchPatientUnlinkRequests({
    required AuthenticatedIdentity identity,
  });

  Stream<RelationshipListObservation> watchCaretakerActiveRelationships({
    required AuthenticatedIdentity identity,
  });

  Future<AuthenticatedLinkRequest> sendLinkRequest({
    required AuthenticatedIdentity identity,
    required String caretakerId,
    required String patientDisplayName,
    required String caretakerDisplayName,
    String? requestId,
  });

  Future<AuthenticatedRelationship> acceptLinkRequest({
    required AuthenticatedIdentity identity,
    required String requestId,
  });

  Future<AuthenticatedLinkRequest> rejectLinkRequest({
    required AuthenticatedIdentity identity,
    required String requestId,
  });

  Future<AuthenticatedUnlinkRequest> requestUnlink({
    required AuthenticatedIdentity identity,
    required String patientDisplayName,
    required String caretakerDisplayName,
    String? requestId,
  });

  Future<AuthenticatedUnlinkRequest> approveUnlink({
    required AuthenticatedIdentity identity,
    required String requestId,
  });

  Future<AuthenticatedUnlinkRequest> rejectUnlink({
    required AuthenticatedIdentity identity,
    required String requestId,
  });
}
