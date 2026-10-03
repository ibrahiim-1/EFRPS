import 'package:flutter/foundation.dart';

import 'link_models.dart';
import 'link_service.dart';

/// Per-patient concurrency lock phases stored on `patientLinkState/{patientId}`.
enum PatientLinkPhase { free, pendingLink, linked, pendingUnlink }

/// Active or ended relationship retained for history.
enum RelationshipStatus { active, ended }

@immutable
class PatientLinkState {
  const PatientLinkState({
    required this.patientId,
    required this.phase,
    this.pendingLinkRequestId,
    this.activeLinkId,
    this.activeCaretakerId,
    this.pendingUnlinkRequestId,
    this.updatedAt,
  });

  final String patientId;
  final PatientLinkPhase phase;
  final String? pendingLinkRequestId;
  final String? activeLinkId;
  final String? activeCaretakerId;
  final String? pendingUnlinkRequestId;
  final DateTime? updatedAt;

  bool get isFree => phase == PatientLinkPhase.free;
  bool get blocksReplacement => phase != PatientLinkPhase.free;
}

@immutable
class AuthenticatedLinkRequest {
  const AuthenticatedLinkRequest({
    required this.requestId,
    required this.patientId,
    required this.caretakerId,
    required this.status,
    required this.patientDisplayName,
    required this.caretakerDisplayName,
    this.createdAt,
    this.resolvedAt,
  });

  final String requestId;
  final String patientId;
  final String caretakerId;
  final LinkRequestStatus status;
  final String patientDisplayName;
  final String caretakerDisplayName;
  final DateTime? createdAt;
  final DateTime? resolvedAt;
}

@immutable
class AuthenticatedRelationship {
  const AuthenticatedRelationship({
    required this.linkId,
    required this.patientId,
    required this.caretakerId,
    required this.sourceLinkRequestId,
    required this.status,
    required this.patientDisplayName,
    required this.caretakerDisplayName,
    this.establishedAt,
    this.endedAt,
  });

  final String linkId;
  final String patientId;
  final String caretakerId;
  final String sourceLinkRequestId;
  final RelationshipStatus status;
  final String patientDisplayName;
  final String caretakerDisplayName;
  final DateTime? establishedAt;
  final DateTime? endedAt;

  bool get isActive => status == RelationshipStatus.active;
}

@immutable
class AuthenticatedUnlinkRequest {
  const AuthenticatedUnlinkRequest({
    required this.requestId,
    required this.linkId,
    required this.patientId,
    required this.caretakerId,
    required this.status,
    required this.patientDisplayName,
    required this.caretakerDisplayName,
    this.createdAt,
    this.resolvedAt,
  });

  final String requestId;
  final String linkId;
  final String patientId;
  final String caretakerId;
  final UnlinkRequestStatus status;
  final String patientDisplayName;
  final String caretakerDisplayName;
  final DateTime? createdAt;
  final DateTime? resolvedAt;
}

/// Reuses demo [LinkServiceErrorCode] values for authenticated workflows.
typedef CaretakerLinkErrorCode = LinkServiceErrorCode;

class CaretakerLinkException implements Exception {
  const CaretakerLinkException(this.code, this.message, {this.cause});

  final CaretakerLinkErrorCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'CaretakerLinkException($code): $message';
}
