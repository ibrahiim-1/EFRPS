/// Firestore paths/fields for authenticated patient–caretaker linking.
abstract final class AuthenticatedLinkPaths {
  static const patientLinkState = 'patientLinkState';
  static const linkRequests = 'linkRequests';
  static const relationships = 'relationships';
  static const unlinkRequests = 'unlinkRequests';

  static String relationshipIdForRequest(String requestId) => 'rel_$requestId';
}

abstract final class PatientLinkStateFields {
  static const patientId = 'patientId';
  static const phase = 'phase';
  static const pendingLinkRequestId = 'pendingLinkRequestId';
  static const activeLinkId = 'activeLinkId';
  static const activeCaretakerId = 'activeCaretakerId';
  static const pendingUnlinkRequestId = 'pendingUnlinkRequestId';
  static const updatedAt = 'updatedAt';
}

abstract final class LinkRequestFields {
  static const requestId = 'requestId';
  static const patientId = 'patientId';
  static const caretakerId = 'caretakerId';
  static const status = 'status';
  static const patientDisplayName = 'patientDisplayName';
  static const caretakerDisplayName = 'caretakerDisplayName';
  static const createdAt = 'createdAt';
  static const resolvedAt = 'resolvedAt';
}

abstract final class RelationshipFields {
  static const linkId = 'linkId';
  static const patientId = 'patientId';
  static const caretakerId = 'caretakerId';
  static const sourceLinkRequestId = 'sourceLinkRequestId';
  static const status = 'status';
  static const patientDisplayName = 'patientDisplayName';
  static const caretakerDisplayName = 'caretakerDisplayName';
  static const establishedAt = 'establishedAt';
  static const endedAt = 'endedAt';
}

abstract final class UnlinkRequestFields {
  static const requestId = 'requestId';
  static const linkId = 'linkId';
  static const patientId = 'patientId';
  static const caretakerId = 'caretakerId';
  static const status = 'status';
  static const patientDisplayName = 'patientDisplayName';
  static const caretakerDisplayName = 'caretakerDisplayName';
  static const createdAt = 'createdAt';
  static const resolvedAt = 'resolvedAt';
}

abstract final class PatientLinkPhaseWire {
  static const free = 'free';
  static const pendingLink = 'pending_link';
  static const linked = 'linked';
  static const pendingUnlink = 'pending_unlink';
}

abstract final class RelationshipStatusWire {
  static const active = 'active';
  static const ended = 'ended';
}
