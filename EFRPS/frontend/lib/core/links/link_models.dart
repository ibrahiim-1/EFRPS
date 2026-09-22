/// Shared caretaker-link domain models for the in-memory demo service.
///
/// These are workflow records only. They are not Firebase documents and are
/// not seeded from the independent presentation fixtures under
/// `features/patient/data` or `features/caretaker/data`.
library;

/// Outcome of a patient-initiated link request.
enum LinkRequestStatus {
  pending,
  accepted,
  rejected;

  bool get isFinal =>
      this == LinkRequestStatus.accepted || this == LinkRequestStatus.rejected;
}

/// Outcome of a patient-initiated unlink request.
enum UnlinkRequestStatus {
  pending,
  approved,
  rejected;

  bool get isFinal =>
      this == UnlinkRequestStatus.approved ||
      this == UnlinkRequestStatus.rejected;
}

/// Patient request asking a caretaker to establish a relationship.
class LinkRequest {
  const LinkRequest({
    required this.requestId,
    required this.patientId,
    required this.caretakerId,
    required this.status,
    required this.createdAt,
    this.resolvedAt,
  });

  final String requestId;
  final String patientId;
  final String caretakerId;
  final LinkRequestStatus status;
  final DateTime createdAt;
  final DateTime? resolvedAt;

  LinkRequest copyWith({LinkRequestStatus? status, DateTime? resolvedAt}) {
    return LinkRequest(
      requestId: requestId,
      patientId: patientId,
      caretakerId: caretakerId,
      status: status ?? this.status,
      createdAt: createdAt,
      resolvedAt: resolvedAt ?? this.resolvedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is LinkRequest &&
        other.requestId == requestId &&
        other.patientId == patientId &&
        other.caretakerId == caretakerId &&
        other.status == status &&
        other.createdAt == createdAt &&
        other.resolvedAt == resolvedAt;
  }

  @override
  int get hashCode => Object.hash(
    requestId,
    patientId,
    caretakerId,
    status,
    createdAt,
    resolvedAt,
  );
}

/// Active patient–caretaker relationship created by an accepted link request.
class CaretakerRelationship {
  const CaretakerRelationship({
    required this.linkId,
    required this.patientId,
    required this.caretakerId,
    required this.establishedAt,
    required this.sourceLinkRequestId,
  });

  final String linkId;
  final String patientId;
  final String caretakerId;
  final DateTime establishedAt;

  /// Link request that produced this relationship.
  final String sourceLinkRequestId;

  @override
  bool operator ==(Object other) {
    return other is CaretakerRelationship &&
        other.linkId == linkId &&
        other.patientId == patientId &&
        other.caretakerId == caretakerId &&
        other.establishedAt == establishedAt &&
        other.sourceLinkRequestId == sourceLinkRequestId;
  }

  @override
  int get hashCode => Object.hash(
    linkId,
    patientId,
    caretakerId,
    establishedAt,
    sourceLinkRequestId,
  );
}

/// Patient request asking the linked caretaker to end an active relationship.
class UnlinkRequest {
  const UnlinkRequest({
    required this.requestId,
    required this.linkId,
    required this.patientId,
    required this.caretakerId,
    required this.status,
    required this.createdAt,
    this.resolvedAt,
  });

  final String requestId;
  final String linkId;
  final String patientId;
  final String caretakerId;
  final UnlinkRequestStatus status;
  final DateTime createdAt;
  final DateTime? resolvedAt;

  UnlinkRequest copyWith({UnlinkRequestStatus? status, DateTime? resolvedAt}) {
    return UnlinkRequest(
      requestId: requestId,
      linkId: linkId,
      patientId: patientId,
      caretakerId: caretakerId,
      status: status ?? this.status,
      createdAt: createdAt,
      resolvedAt: resolvedAt ?? this.resolvedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is UnlinkRequest &&
        other.requestId == requestId &&
        other.linkId == linkId &&
        other.patientId == patientId &&
        other.caretakerId == caretakerId &&
        other.status == status &&
        other.createdAt == createdAt &&
        other.resolvedAt == resolvedAt;
  }

  @override
  int get hashCode => Object.hash(
    requestId,
    linkId,
    patientId,
    caretakerId,
    status,
    createdAt,
    resolvedAt,
  );
}
