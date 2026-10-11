import 'package:cloud_firestore/cloud_firestore.dart';

import 'authenticated_link_models.dart';
import 'authenticated_link_schema.dart';
import 'caretaker_directory_models.dart';
import 'caretaker_directory_schema.dart';
import 'link_models.dart';
import 'link_service.dart';

DateTime? _readTimestamp(Object? raw, {required bool requireResolved}) {
  if (raw == null) {
    return null;
  }
  if (raw is Timestamp) {
    return raw.toDate();
  }
  if (!requireResolved && raw is FieldValue) {
    return null;
  }
  throw const CaretakerLinkException(
    LinkServiceErrorCode.unknownRequest,
    'Document timestamp is malformed.',
  );
}

String _requireString(Map<String, dynamic> data, String key) {
  final value = data[key];
  if (value is! String || value.trim().isEmpty) {
    throw CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Missing or empty field: $key',
    );
  }
  return value.trim();
}

String? _optionalString(Map<String, dynamic> data, String key) {
  final value = data[key];
  if (value == null) {
    return null;
  }
  if (value is! String || value.trim().isEmpty) {
    throw CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Invalid nullable field: $key',
    );
  }
  return value.trim();
}

PatientLinkPhase parsePatientLinkPhase(String raw) {
  return switch (raw) {
    PatientLinkPhaseWire.free => PatientLinkPhase.free,
    PatientLinkPhaseWire.pendingLink => PatientLinkPhase.pendingLink,
    PatientLinkPhaseWire.linked => PatientLinkPhase.linked,
    PatientLinkPhaseWire.pendingUnlink => PatientLinkPhase.pendingUnlink,
    _ => throw CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Unknown patient link phase: $raw',
    ),
  };
}

String wirePatientLinkPhase(PatientLinkPhase phase) {
  return switch (phase) {
    PatientLinkPhase.free => PatientLinkPhaseWire.free,
    PatientLinkPhase.pendingLink => PatientLinkPhaseWire.pendingLink,
    PatientLinkPhase.linked => PatientLinkPhaseWire.linked,
    PatientLinkPhase.pendingUnlink => PatientLinkPhaseWire.pendingUnlink,
  };
}

LinkRequestStatus parseLinkRequestStatus(String raw) {
  return switch (raw) {
    'pending' => LinkRequestStatus.pending,
    'accepted' => LinkRequestStatus.accepted,
    'rejected' => LinkRequestStatus.rejected,
    _ => throw CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Unknown link request status: $raw',
    ),
  };
}

UnlinkRequestStatus parseUnlinkRequestStatus(String raw) {
  return switch (raw) {
    'pending' => UnlinkRequestStatus.pending,
    'approved' => UnlinkRequestStatus.approved,
    'rejected' => UnlinkRequestStatus.rejected,
    _ => throw CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Unknown unlink request status: $raw',
    ),
  };
}

RelationshipStatus parseRelationshipStatus(String raw) {
  return switch (raw) {
    RelationshipStatusWire.active => RelationshipStatus.active,
    RelationshipStatusWire.ended => RelationshipStatus.ended,
    _ => throw CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Unknown relationship status: $raw',
    ),
  };
}

PatientLinkState parsePatientLinkState({
  required String patientId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  final parsedPatientId = _requireString(
    data,
    PatientLinkStateFields.patientId,
  );
  if (parsedPatientId != patientId) {
    throw const CaretakerLinkException(
      LinkServiceErrorCode.unknownPatient,
      'Patient link state patientId mismatch.',
    );
  }
  return PatientLinkState(
    patientId: parsedPatientId,
    phase: parsePatientLinkPhase(
      _requireString(data, PatientLinkStateFields.phase),
    ),
    pendingLinkRequestId: _optionalString(
      data,
      PatientLinkStateFields.pendingLinkRequestId,
    ),
    activeLinkId: _optionalString(data, PatientLinkStateFields.activeLinkId),
    activeCaretakerId: _optionalString(
      data,
      PatientLinkStateFields.activeCaretakerId,
    ),
    pendingUnlinkRequestId: _optionalString(
      data,
      PatientLinkStateFields.pendingUnlinkRequestId,
    ),
    updatedAt: _readTimestamp(
      data[PatientLinkStateFields.updatedAt],
      requireResolved: requireResolvedTimestamps,
    ),
  );
}

AuthenticatedLinkRequest parseAuthenticatedLinkRequest({
  required String requestId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  final parsedId = _requireString(data, LinkRequestFields.requestId);
  if (parsedId != requestId) {
    throw const CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Link request id mismatch.',
    );
  }
  return AuthenticatedLinkRequest(
    requestId: parsedId,
    patientId: _requireString(data, LinkRequestFields.patientId),
    caretakerId: _requireString(data, LinkRequestFields.caretakerId),
    status: parseLinkRequestStatus(
      _requireString(data, LinkRequestFields.status),
    ),
    patientDisplayName: _requireString(
      data,
      LinkRequestFields.patientDisplayName,
    ),
    caretakerDisplayName: _requireString(
      data,
      LinkRequestFields.caretakerDisplayName,
    ),
    createdAt: _readTimestamp(
      data[LinkRequestFields.createdAt],
      requireResolved: requireResolvedTimestamps,
    ),
    resolvedAt: _readTimestamp(
      data[LinkRequestFields.resolvedAt],
      requireResolved: false,
    ),
  );
}

AuthenticatedRelationship parseAuthenticatedRelationship({
  required String linkId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  final parsedId = _requireString(data, RelationshipFields.linkId);
  if (parsedId != linkId) {
    throw const CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Relationship id mismatch.',
    );
  }
  return AuthenticatedRelationship(
    linkId: parsedId,
    patientId: _requireString(data, RelationshipFields.patientId),
    caretakerId: _requireString(data, RelationshipFields.caretakerId),
    sourceLinkRequestId: _requireString(
      data,
      RelationshipFields.sourceLinkRequestId,
    ),
    status: parseRelationshipStatus(
      _requireString(data, RelationshipFields.status),
    ),
    patientDisplayName: _requireString(
      data,
      RelationshipFields.patientDisplayName,
    ),
    caretakerDisplayName: _requireString(
      data,
      RelationshipFields.caretakerDisplayName,
    ),
    establishedAt: _readTimestamp(
      data[RelationshipFields.establishedAt],
      requireResolved: requireResolvedTimestamps,
    ),
    endedAt: _readTimestamp(
      data[RelationshipFields.endedAt],
      requireResolved: false,
    ),
  );
}

AuthenticatedUnlinkRequest parseAuthenticatedUnlinkRequest({
  required String requestId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  final parsedId = _requireString(data, UnlinkRequestFields.requestId);
  if (parsedId != requestId) {
    throw const CaretakerLinkException(
      LinkServiceErrorCode.unknownRequest,
      'Unlink request id mismatch.',
    );
  }
  return AuthenticatedUnlinkRequest(
    requestId: parsedId,
    linkId: _requireString(data, UnlinkRequestFields.linkId),
    patientId: _requireString(data, UnlinkRequestFields.patientId),
    caretakerId: _requireString(data, UnlinkRequestFields.caretakerId),
    status: parseUnlinkRequestStatus(
      _requireString(data, UnlinkRequestFields.status),
    ),
    patientDisplayName: _requireString(
      data,
      UnlinkRequestFields.patientDisplayName,
    ),
    caretakerDisplayName: _requireString(
      data,
      UnlinkRequestFields.caretakerDisplayName,
    ),
    createdAt: _readTimestamp(
      data[UnlinkRequestFields.createdAt],
      requireResolved: requireResolvedTimestamps,
    ),
    resolvedAt: _readTimestamp(
      data[UnlinkRequestFields.resolvedAt],
      requireResolved: false,
    ),
  );
}

CaretakerDirectoryEntry parseCaretakerDirectoryEntry({
  required String caretakerId,
  required Map<String, dynamic> data,
  bool requireResolvedTimestamps = false,
}) {
  final parsedId = data[CaretakerDirectoryFields.caretakerId];
  if (parsedId is! String || parsedId != caretakerId) {
    throw const CaretakerDirectoryException(
      CaretakerDirectoryFailureCode.unexpected,
      'Directory caretakerId mismatch.',
    );
  }
  final displayName = data[CaretakerDirectoryFields.displayName];
  final nameKey = data[CaretakerDirectoryFields.nameKey];
  final disambiguator = data[CaretakerDirectoryFields.disambiguator];
  final status = data[CaretakerDirectoryFields.status];
  if (displayName is! String ||
      displayName.trim().isEmpty ||
      nameKey is! String ||
      nameKey.trim().isEmpty ||
      disambiguator is! String ||
      disambiguator.trim().isEmpty ||
      status is! String ||
      status.trim().isEmpty) {
    throw const CaretakerDirectoryException(
      CaretakerDirectoryFailureCode.unexpected,
      'Directory entry is malformed.',
    );
  }
  return CaretakerDirectoryEntry(
    caretakerId: caretakerId,
    displayName: displayName.trim(),
    nameKey: nameKey.trim(),
    disambiguator: disambiguator.trim(),
    status: status.trim(),
    createdAt: _readDirectoryTimestamp(
      data[CaretakerDirectoryFields.createdAt],
      requireResolved: requireResolvedTimestamps,
    ),
    updatedAt: _readDirectoryTimestamp(
      data[CaretakerDirectoryFields.updatedAt],
      requireResolved: requireResolvedTimestamps,
    ),
  );
}

DateTime? _readDirectoryTimestamp(
  Object? raw, {
  required bool requireResolved,
}) {
  if (raw == null) {
    return null;
  }
  if (raw is Timestamp) {
    return raw.toDate();
  }
  if (!requireResolved) {
    return null;
  }
  throw const CaretakerDirectoryException(
    CaretakerDirectoryFailureCode.unexpected,
    'Directory timestamp is malformed.',
  );
}

CaretakerLinkException mapFirestoreLinkError(Object error) {
  if (error is CaretakerLinkException) {
    return error;
  }
  if (error is FirebaseException) {
    if (error.code == 'permission-denied') {
      // Generic rules denial — not an explicit caretaker-ID mismatch check.
      // actorMismatch is reserved for in-app identity comparisons.
      return CaretakerLinkException(
        LinkServiceErrorCode.permissionDenied,
        'This link action was denied by security rules. '
        'The relationship or request may be incomplete or not writable.',
        cause: error,
      );
    }
    if (error.code == 'not-found') {
      return CaretakerLinkException(
        LinkServiceErrorCode.unknownRequest,
        'The link document was not found.',
        cause: error,
      );
    }
    if (error.code == 'unavailable' ||
        error.code == 'deadline-exceeded' ||
        error.code == 'aborted') {
      return CaretakerLinkException(
        LinkServiceErrorCode.unknownRequest,
        'The link service is temporarily unavailable. Please try again.',
        cause: error,
      );
    }
  }
  return CaretakerLinkException(
    LinkServiceErrorCode.unknownRequest,
    'A caretaker-link operation failed.',
    cause: error,
  );
}

CaretakerDirectoryException mapFirestoreDirectoryError(Object error) {
  if (error is CaretakerDirectoryException) {
    return error;
  }
  if (error is FirebaseException && error.code == 'permission-denied') {
    return CaretakerDirectoryException(
      CaretakerDirectoryFailureCode.permissionDenied,
      'Caretaker directory access was denied.',
      cause: error,
    );
  }
  return CaretakerDirectoryException(
    CaretakerDirectoryFailureCode.unexpected,
    'A caretaker directory operation failed.',
    cause: error,
  );
}
