import 'package:flutter/foundation.dart';

import 'link_models.dart';

/// Clock and ID hooks so the in-memory service can be tested without real time.
typedef LinkServiceClock = DateTime Function();
typedef LinkServiceIdGenerator = String Function(String prefix);

/// Failure codes for demo link-workflow rules.
///
/// These are business-rule outcomes for the local mock, not production
/// authentication or security enforcement.
enum LinkServiceErrorCode {
  unknownPatient,
  unknownCaretaker,
  unknownRequest,
  patientAlreadyPendingOrLinked,
  actorMismatch,
  permissionDenied,
  conflictingDecision,
  noActiveRelationship,
  relationshipEnded,
}

/// Thrown when a link-service operation violates a workflow rule.
class LinkServiceException implements Exception {
  const LinkServiceException(this.code, this.message);

  final LinkServiceErrorCode code;
  final String message;

  @override
  String toString() => 'LinkServiceException($code): $message';
}

/// Shared caretaker-link workflow operations.
///
/// Implementations own request, relationship and unlink state. Callers pass
/// explicit actor IDs; those checks are demo business rules only.
abstract class LinkService implements Listenable {
  /// Registers a known patient account for later workflow operations.
  void registerPatient(String patientId);

  /// Registers a known caretaker account for later workflow operations.
  void registerCaretaker(String caretakerId);

  /// Whether [patientId] is a registered patient account.
  bool isKnownPatient(String patientId);

  /// Whether [caretakerId] is a registered caretaker account.
  bool isKnownCaretaker(String caretakerId);

  /// Patient [actorPatientId] requests a link to [caretakerId].
  ///
  /// Fails when the patient already has a pending request or active
  /// relationship, including while an unlink request is pending.
  LinkRequest sendLinkRequest({
    required String actorPatientId,
    required String caretakerId,
  });

  /// Caretaker [actorCaretakerId] accepts [requestId].
  ///
  /// Creates one active relationship. A repeated accept by the same caretaker
  /// is idempotent. Accepting an already-rejected request is a conflict.
  CaretakerRelationship acceptLinkRequest({
    required String actorCaretakerId,
    required String requestId,
  });

  /// Caretaker [actorCaretakerId] rejects [requestId].
  ///
  /// Creates no relationship. A repeated reject is idempotent. Rejecting an
  /// already-accepted request is a conflict.
  LinkRequest rejectLinkRequest({
    required String actorCaretakerId,
    required String requestId,
  });

  /// Linked patient [actorPatientId] requests unlinking of their active
  /// relationship. The relationship remains active while the request is
  /// pending.
  UnlinkRequest requestUnlink({required String actorPatientId});

  /// Linked caretaker [actorCaretakerId] approves [requestId].
  ///
  /// Ends the relationship. A repeated approve is idempotent. Approving an
  /// already-rejected unlink request is a conflict.
  UnlinkRequest approveUnlink({
    required String actorCaretakerId,
    required String requestId,
  });

  /// Linked caretaker [actorCaretakerId] rejects [requestId].
  ///
  /// Retains the relationship. A repeated reject is idempotent. Rejecting an
  /// already-approved unlink request is a conflict.
  UnlinkRequest rejectUnlink({
    required String actorCaretakerId,
    required String requestId,
  });

  /// Active relationship for [patientId], if any.
  CaretakerRelationship? activeRelationshipForPatient(String patientId);

  /// Active relationships currently assigned to [caretakerId].
  List<CaretakerRelationship> activeRelationshipsForCaretaker(
    String caretakerId,
  );

  /// Pending unlink request for an active [linkId], if any.
  UnlinkRequest? pendingUnlinkForLink(String linkId);

  /// Pending unlink request for [patientId], if any.
  UnlinkRequest? pendingUnlinkForPatient(String patientId);

  /// Pending link request for [patientId], if any.
  LinkRequest? pendingLinkRequestForPatient(String patientId);

  /// Link requests addressed to [caretakerId], newest first.
  ///
  /// Includes pending and resolved history.
  List<LinkRequest> linkRequestsForCaretaker(String caretakerId);

  /// Unlink requests addressed to [caretakerId], newest first.
  ///
  /// Includes pending and resolved history.
  List<UnlinkRequest> unlinkRequestsForCaretaker(String caretakerId);

  /// All retained link requests for [patientId], newest first.
  List<LinkRequest> linkRequestHistoryForPatient(String patientId);

  /// All retained unlink requests for [patientId], newest first.
  List<UnlinkRequest> unlinkRequestHistoryForPatient(String patientId);

  /// Releases listeners held by this service.
  void dispose();
}
