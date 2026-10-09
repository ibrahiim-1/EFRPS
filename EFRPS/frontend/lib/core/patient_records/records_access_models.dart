import 'package:flutter/foundation.dart';

import '../accounts/account_profile_schema.dart';
import '../auth/auth_models.dart';
import '../links/authenticated_link_models.dart';

/// Why authenticated clinical records cannot be shown.
enum RecordsAccessDenialReason {
  sessionUnverified,
  wrongRole,
  noSelection,
  accessUnverified,
  accessRevoked,
  accessMalformed,
  permissionDenied,
}

/// Server-confirmed grant to read one patient's clinical records.
@immutable
class RecordsAccessGrant {
  const RecordsAccessGrant({
    required this.identity,
    required this.viewerRole,
    required this.patientId,
    required this.patientDisplayName,
    this.relationship,
  });

  final AuthenticatedIdentity identity;
  final AccountRole viewerRole;
  final String patientId;

  /// Patient self-view uses the signed-in display name when available; caretaker
  /// views use the relationship snapshot name (never another user's profile).
  final String patientDisplayName;

  /// Present for caretaker grants; null for patient self-access.
  final AuthenticatedRelationship? relationship;

  bool get isPatientSelf => viewerRole == AccountRole.patient;
  bool get isCaretakerView => viewerRole == AccountRole.caretaker;
}

/// Access evaluation for authenticated record screens.
@immutable
sealed class RecordsAccessState {
  const RecordsAccessState();
}

final class RecordsAccessLoading extends RecordsAccessState {
  const RecordsAccessLoading();
}

final class RecordsAccessDenied extends RecordsAccessState {
  const RecordsAccessDenied(this.reason, {this.message});

  final RecordsAccessDenialReason reason;
  final String? message;
}

final class RecordsAccessAuthorized extends RecordsAccessState {
  const RecordsAccessAuthorized(this.grant);

  final RecordsAccessGrant grant;
}

bool relationshipMatchesSelectedPatientAccess({
  required AuthenticatedRelationship relationship,
  required PatientLinkState state,
  required String caretakerUid,
}) {
  if (!relationship.isActive) {
    return false;
  }
  if (state.patientId != relationship.patientId) {
    return false;
  }
  if (state.activeLinkId != relationship.linkId) {
    return false;
  }
  if (state.activeCaretakerId != caretakerUid) {
    return false;
  }
  return state.phase == PatientLinkPhase.linked ||
      state.phase == PatientLinkPhase.pendingUnlink;
}

String recordsAccessDenialMessage(RecordsAccessDenialReason reason) {
  switch (reason) {
    case RecordsAccessDenialReason.sessionUnverified:
      return 'Your session is not ready. Sign in again when your account '
          'status is confirmed.';
    case RecordsAccessDenialReason.wrongRole:
      return 'This account cannot open patient clinical records.';
    case RecordsAccessDenialReason.noSelection:
      return 'Select a linked patient to view records.';
    case RecordsAccessDenialReason.accessUnverified:
      return 'Link access is still confirming. Records stay hidden until '
          'server-confirmed access is available.';
    case RecordsAccessDenialReason.accessRevoked:
      return 'Access to this patient ended when the caretaker link ended.';
    case RecordsAccessDenialReason.accessMalformed:
      return 'Link access data could not be verified. Records stay hidden.';
    case RecordsAccessDenialReason.permissionDenied:
      return 'You do not have permission to read these patient records.';
  }
}
