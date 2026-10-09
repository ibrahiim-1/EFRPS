import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../auth/auth_models.dart';
import 'authenticated_link_models.dart';
import 'authenticated_link_observation.dart';
import 'authenticated_link_parsing.dart';
import 'authenticated_link_schema.dart';
import 'caretaker_directory_schema.dart';
import 'caretaker_link_service.dart';
import 'link_models.dart';
import 'link_service.dart';

/// Firestore-backed [CaretakerLinkService] using client transactions.
class FirestoreCaretakerLinkService implements CaretakerLinkService {
  FirestoreCaretakerLinkService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  DocumentReference<Map<String, dynamic>> _stateRef(String patientId) =>
      _firestore.doc('${AuthenticatedLinkPaths.patientLinkState}/$patientId');

  DocumentReference<Map<String, dynamic>> _linkRequestRef(String id) =>
      _firestore.doc('${AuthenticatedLinkPaths.linkRequests}/$id');

  DocumentReference<Map<String, dynamic>> _relationshipRef(String id) =>
      _firestore.doc('${AuthenticatedLinkPaths.relationships}/$id');

  DocumentReference<Map<String, dynamic>> _unlinkRef(String id) =>
      _firestore.doc('${AuthenticatedLinkPaths.unlinkRequests}/$id');

  DocumentReference<Map<String, dynamic>> _directoryRef(String id) =>
      _firestore.doc('${CaretakerDirectoryFields.collection}/$id');

  @override
  String allocateLinkRequestId({required AuthenticatedIdentity identity}) {
    _requireUid(identity);
    return _firestore.collection(AuthenticatedLinkPaths.linkRequests).doc().id;
  }

  @override
  String allocateUnlinkRequestId({required AuthenticatedIdentity identity}) {
    _requireUid(identity);
    return _firestore
        .collection(AuthenticatedLinkPaths.unlinkRequests)
        .doc()
        .id;
  }

  @override
  Stream<PatientLinkStateObservation> watchPatientLinkState({
    required AuthenticatedIdentity identity,
  }) {
    _requireUid(identity);
    return _watchLinkStateDocument(
      expectedPatientId: identity.uid,
      ref: _stateRef(identity.uid),
    );
  }

  @override
  Stream<PatientLinkStateObservation> watchSelectedPatientLinkState({
    required AuthenticatedIdentity identity,
    required String patientId,
  }) {
    _requireUid(identity);
    final trimmed = patientId.trim();
    if (trimmed.isEmpty) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.unknownPatient,
        'patientId is required.',
      );
    }
    return _watchLinkStateDocument(
      expectedPatientId: trimmed,
      ref: _stateRef(trimmed),
    );
  }

  Stream<PatientLinkStateObservation> _watchLinkStateDocument({
    required String expectedPatientId,
    required DocumentReference<Map<String, dynamic>> ref,
  }) {
    return ref
        .snapshots(includeMetadataChanges: true)
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          if (!snapshot.exists || snapshot.data() == null) {
            return PatientLinkStateObservation(
              exists: false,
              value: PatientLinkState(
                patientId: expectedPatientId,
                phase: PatientLinkPhase.free,
              ),
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          }
          try {
            return PatientLinkStateObservation(
              value: parsePatientLinkState(
                patientId: expectedPatientId,
                data: snapshot.data()!,
                requireResolvedTimestamps: !isFromCache && !hasPendingWrites,
              ),
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          } catch (error) {
            return PatientLinkStateObservation(
              parseError: mapFirestoreLinkError(error),
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          }
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestoreLinkError(error);
        });
  }

  @override
  Stream<LinkRequestListObservation> watchPatientLinkRequests({
    required AuthenticatedIdentity identity,
  }) {
    return _watchLinkRequests(
      field: LinkRequestFields.patientId,
      uid: identity.uid,
    );
  }

  @override
  Stream<LinkRequestListObservation> watchCaretakerLinkRequests({
    required AuthenticatedIdentity identity,
  }) {
    return _watchLinkRequests(
      field: LinkRequestFields.caretakerId,
      uid: identity.uid,
    );
  }

  Stream<LinkRequestListObservation> _watchLinkRequests({
    required String field,
    required String uid,
  }) {
    _requireUidString(uid);
    return _firestore
        .collection(AuthenticatedLinkPaths.linkRequests)
        .where(field, isEqualTo: uid)
        .orderBy(LinkRequestFields.createdAt, descending: true)
        .snapshots(includeMetadataChanges: true)
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          final requireResolved = !isFromCache && !hasPendingWrites;
          final items = <AuthenticatedLinkRequest>[];
          Object? parseError;
          for (final doc in snapshot.docs) {
            try {
              items.add(
                parseAuthenticatedLinkRequest(
                  requestId: doc.id,
                  data: doc.data(),
                  requireResolvedTimestamps: requireResolved,
                ),
              );
            } catch (error) {
              parseError ??= mapFirestoreLinkError(error);
            }
          }
          return LinkRequestListObservation(
            items: List.unmodifiable(items),
            isFromCache: isFromCache,
            hasPendingWrites: hasPendingWrites,
            parseError: parseError,
          );
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestoreLinkError(error);
        });
  }

  @override
  Stream<UnlinkRequestListObservation> watchCaretakerUnlinkRequests({
    required AuthenticatedIdentity identity,
  }) {
    return _watchUnlinkRequests(
      field: UnlinkRequestFields.caretakerId,
      uid: identity.uid,
    );
  }

  @override
  Stream<UnlinkRequestListObservation> watchPatientUnlinkRequests({
    required AuthenticatedIdentity identity,
  }) {
    return _watchUnlinkRequests(
      field: UnlinkRequestFields.patientId,
      uid: identity.uid,
    );
  }

  Stream<UnlinkRequestListObservation> _watchUnlinkRequests({
    required String field,
    required String uid,
  }) {
    _requireUidString(uid);
    return _firestore
        .collection(AuthenticatedLinkPaths.unlinkRequests)
        .where(field, isEqualTo: uid)
        .orderBy(UnlinkRequestFields.createdAt, descending: true)
        .snapshots(includeMetadataChanges: true)
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          final requireResolved = !isFromCache && !hasPendingWrites;
          final items = <AuthenticatedUnlinkRequest>[];
          Object? parseError;
          for (final doc in snapshot.docs) {
            try {
              items.add(
                parseAuthenticatedUnlinkRequest(
                  requestId: doc.id,
                  data: doc.data(),
                  requireResolvedTimestamps: requireResolved,
                ),
              );
            } catch (error) {
              parseError ??= mapFirestoreLinkError(error);
            }
          }
          return UnlinkRequestListObservation(
            items: List.unmodifiable(items),
            isFromCache: isFromCache,
            hasPendingWrites: hasPendingWrites,
            parseError: parseError,
          );
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestoreLinkError(error);
        });
  }

  @override
  Stream<RelationshipListObservation> watchCaretakerActiveRelationships({
    required AuthenticatedIdentity identity,
  }) {
    _requireUid(identity);
    return _firestore
        .collection(AuthenticatedLinkPaths.relationships)
        .where(RelationshipFields.caretakerId, isEqualTo: identity.uid)
        .where(
          RelationshipFields.status,
          isEqualTo: RelationshipStatusWire.active,
        )
        .orderBy(RelationshipFields.establishedAt, descending: true)
        .snapshots(includeMetadataChanges: true)
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          final requireResolved = !isFromCache && !hasPendingWrites;
          final items = <AuthenticatedRelationship>[];
          Object? parseError;
          for (final doc in snapshot.docs) {
            try {
              items.add(
                parseAuthenticatedRelationship(
                  linkId: doc.id,
                  data: doc.data(),
                  requireResolvedTimestamps: requireResolved,
                ),
              );
            } catch (error) {
              parseError ??= mapFirestoreLinkError(error);
            }
          }
          return RelationshipListObservation(
            items: List.unmodifiable(items),
            isFromCache: isFromCache,
            hasPendingWrites: hasPendingWrites,
            parseError: parseError,
          );
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestoreLinkError(error);
        });
  }

  @override
  Future<AuthenticatedLinkRequest> sendLinkRequest({
    required AuthenticatedIdentity identity,
    required String caretakerId,
    required String patientDisplayName,
    required String caretakerDisplayName,
    String? requestId,
  }) async {
    _requireUid(identity);
    final targetCaretakerId = caretakerId.trim();
    final patientName = patientDisplayName.trim();
    final caretakerName = caretakerDisplayName.trim();
    if (targetCaretakerId.isEmpty ||
        patientName.isEmpty ||
        caretakerName.isEmpty) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.unknownCaretaker,
        'Caretaker and display names are required.',
      );
    }

    final id = (requestId == null || requestId.trim().isEmpty)
        ? allocateLinkRequestId(identity: identity)
        : requestId.trim();
    final stateRef = _stateRef(identity.uid);
    final requestRef = _linkRequestRef(id);
    final directoryRef = _directoryRef(targetCaretakerId);

    try {
      // Read order must match Security Rules: do not get() a fresh
      // linkRequests/{id} before it exists (participant get requires
      // resource.data). Idempotent retries read the request only when
      // patientLinkState already points at this pending id.
      final existing = await _firestore.runTransaction((tx) async {
        final stateSnap = await tx.get(stateRef);
        final directorySnap = await tx.get(directoryRef);

        if (!directorySnap.exists || directorySnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownCaretaker,
            'That caretaker is not available in the directory.',
          );
        }

        var pendingMatchesRequest = false;
        if (stateSnap.exists && stateSnap.data() != null) {
          final state = parsePatientLinkState(
            patientId: identity.uid,
            data: stateSnap.data()!,
          );
          if (state.phase == PatientLinkPhase.pendingLink &&
              state.pendingLinkRequestId == id) {
            pendingMatchesRequest = true;
          } else if (state.phase != PatientLinkPhase.free) {
            throw const CaretakerLinkException(
              LinkServiceErrorCode.patientAlreadyPendingOrLinked,
              'Patient already has a pending request or active relationship.',
            );
          }
        }

        if (pendingMatchesRequest) {
          final requestSnap = await tx.get(requestRef);
          if (requestSnap.exists && requestSnap.data() != null) {
            final existingRequest = parseAuthenticatedLinkRequest(
              requestId: id,
              data: requestSnap.data()!,
            );
            if (existingRequest.patientId == identity.uid &&
                existingRequest.caretakerId == targetCaretakerId &&
                existingRequest.status == LinkRequestStatus.pending) {
              return existingRequest;
            }
            throw const CaretakerLinkException(
              LinkServiceErrorCode.patientAlreadyPendingOrLinked,
              'A conflicting link request already exists at this id.',
            );
          }
        }

        tx.set(requestRef, {
          LinkRequestFields.requestId: id,
          LinkRequestFields.patientId: identity.uid,
          LinkRequestFields.caretakerId: targetCaretakerId,
          LinkRequestFields.status: 'pending',
          LinkRequestFields.patientDisplayName: patientName,
          LinkRequestFields.caretakerDisplayName: caretakerName,
          LinkRequestFields.createdAt: FieldValue.serverTimestamp(),
          LinkRequestFields.resolvedAt: null,
        });
        tx.set(stateRef, {
          PatientLinkStateFields.patientId: identity.uid,
          PatientLinkStateFields.phase: PatientLinkPhaseWire.pendingLink,
          PatientLinkStateFields.pendingLinkRequestId: id,
          PatientLinkStateFields.activeLinkId: null,
          PatientLinkStateFields.activeCaretakerId: null,
          PatientLinkStateFields.pendingUnlinkRequestId: null,
          PatientLinkStateFields.updatedAt: FieldValue.serverTimestamp(),
        });
        return null;
      });

      if (existing != null) {
        return existing;
      }
      final saved = await requestRef.get();
      return parseAuthenticatedLinkRequest(requestId: id, data: saved.data()!);
    } catch (error) {
      _logLinkFailure('sendLinkRequest', error);
      throw mapFirestoreLinkError(error);
    }
  }

  @override
  Future<AuthenticatedRelationship> acceptLinkRequest({
    required AuthenticatedIdentity identity,
    required String requestId,
  }) async {
    _requireUid(identity);
    final id = requestId.trim();
    final linkId = AuthenticatedLinkPaths.relationshipIdForRequest(id);
    final requestRef = _linkRequestRef(id);
    final relationshipRef = _relationshipRef(linkId);

    try {
      // Do not get() relationships/{rel_*} before first create — participant
      // get requires resource.data. Idempotent accepts read it only after
      // the request is already accepted.
      final result = await _firestore.runTransaction((tx) async {
        final requestSnap = await tx.get(requestRef);
        if (!requestSnap.exists || requestSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownRequest,
            'Unknown link request.',
          );
        }
        final request = parseAuthenticatedLinkRequest(
          requestId: id,
          data: requestSnap.data()!,
        );
        if (request.caretakerId != identity.uid) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.actorMismatch,
            'Only the addressed caretaker may accept this request.',
          );
        }

        if (request.status == LinkRequestStatus.accepted) {
          final relationshipSnap = await tx.get(relationshipRef);
          if (relationshipSnap.exists && relationshipSnap.data() != null) {
            final rel = parseAuthenticatedRelationship(
              linkId: linkId,
              data: relationshipSnap.data()!,
            );
            if (rel.isActive) {
              return rel;
            }
          }
          throw const CaretakerLinkException(
            LinkServiceErrorCode.relationshipEnded,
            'This link request was accepted earlier and its relationship ended.',
          );
        }
        if (request.status == LinkRequestStatus.rejected) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.conflictingDecision,
            'Link request was already rejected.',
          );
        }

        final stateRef = _stateRef(request.patientId);
        final stateSnap = await tx.get(stateRef);
        if (!stateSnap.exists || stateSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownRequest,
            'Patient link state is missing for this request.',
          );
        }
        final state = parsePatientLinkState(
          patientId: request.patientId,
          data: stateSnap.data()!,
        );
        if (state.phase != PatientLinkPhase.pendingLink ||
            state.pendingLinkRequestId != id) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.patientAlreadyPendingOrLinked,
            'Patient link state no longer matches this pending request.',
          );
        }

        tx.update(requestRef, {
          LinkRequestFields.status: 'accepted',
          LinkRequestFields.resolvedAt: FieldValue.serverTimestamp(),
        });
        tx.set(relationshipRef, {
          RelationshipFields.linkId: linkId,
          RelationshipFields.patientId: request.patientId,
          RelationshipFields.caretakerId: request.caretakerId,
          RelationshipFields.sourceLinkRequestId: id,
          RelationshipFields.status: RelationshipStatusWire.active,
          RelationshipFields.patientDisplayName: request.patientDisplayName,
          RelationshipFields.caretakerDisplayName: request.caretakerDisplayName,
          RelationshipFields.establishedAt: FieldValue.serverTimestamp(),
          RelationshipFields.endedAt: null,
        });
        tx.set(stateRef, {
          PatientLinkStateFields.patientId: request.patientId,
          PatientLinkStateFields.phase: PatientLinkPhaseWire.linked,
          PatientLinkStateFields.pendingLinkRequestId: null,
          PatientLinkStateFields.activeLinkId: linkId,
          PatientLinkStateFields.activeCaretakerId: request.caretakerId,
          PatientLinkStateFields.pendingUnlinkRequestId: null,
          PatientLinkStateFields.updatedAt: FieldValue.serverTimestamp(),
        });
        return null;
      });

      if (result != null) {
        return result;
      }
      final saved = await relationshipRef.get();
      return parseAuthenticatedRelationship(
        linkId: linkId,
        data: saved.data()!,
      );
    } catch (error) {
      _logLinkFailure('acceptLinkRequest', error);
      throw mapFirestoreLinkError(error);
    }
  }

  @override
  Future<AuthenticatedLinkRequest> rejectLinkRequest({
    required AuthenticatedIdentity identity,
    required String requestId,
  }) async {
    _requireUid(identity);
    final id = requestId.trim();
    final requestRef = _linkRequestRef(id);

    try {
      final existing = await _firestore.runTransaction((tx) async {
        final requestSnap = await tx.get(requestRef);
        if (!requestSnap.exists || requestSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownRequest,
            'Unknown link request.',
          );
        }
        final request = parseAuthenticatedLinkRequest(
          requestId: id,
          data: requestSnap.data()!,
        );
        if (request.caretakerId != identity.uid) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.actorMismatch,
            'Only the addressed caretaker may reject this request.',
          );
        }
        if (request.status == LinkRequestStatus.rejected) {
          return request;
        }
        if (request.status == LinkRequestStatus.accepted) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.conflictingDecision,
            'Link request was already accepted.',
          );
        }

        final stateRef = _stateRef(request.patientId);
        final stateSnap = await tx.get(stateRef);
        if (!stateSnap.exists || stateSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownRequest,
            'Patient link state is missing for this request.',
          );
        }

        tx.update(requestRef, {
          LinkRequestFields.status: 'rejected',
          LinkRequestFields.resolvedAt: FieldValue.serverTimestamp(),
        });
        tx.set(stateRef, {
          PatientLinkStateFields.patientId: request.patientId,
          PatientLinkStateFields.phase: PatientLinkPhaseWire.free,
          PatientLinkStateFields.pendingLinkRequestId: null,
          PatientLinkStateFields.activeLinkId: null,
          PatientLinkStateFields.activeCaretakerId: null,
          PatientLinkStateFields.pendingUnlinkRequestId: null,
          PatientLinkStateFields.updatedAt: FieldValue.serverTimestamp(),
        });
        return null;
      });

      if (existing != null) {
        return existing;
      }
      final saved = await requestRef.get();
      return parseAuthenticatedLinkRequest(requestId: id, data: saved.data()!);
    } catch (error) {
      _logLinkFailure('rejectLinkRequest', error);
      throw mapFirestoreLinkError(error);
    }
  }

  @override
  Future<AuthenticatedUnlinkRequest> requestUnlink({
    required AuthenticatedIdentity identity,
    required String patientDisplayName,
    required String caretakerDisplayName,
    String? requestId,
  }) async {
    _requireUid(identity);
    final patientName = patientDisplayName.trim();
    final caretakerName = caretakerDisplayName.trim();
    final id = (requestId == null || requestId.trim().isEmpty)
        ? allocateUnlinkRequestId(identity: identity)
        : requestId.trim();
    final stateRef = _stateRef(identity.uid);
    final unlinkRef = _unlinkRef(id);

    try {
      final existing = await _firestore.runTransaction((tx) async {
        final stateSnap = await tx.get(stateRef);
        if (!stateSnap.exists || stateSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.noActiveRelationship,
            'No active caretaker relationship to unlink.',
          );
        }
        final state = parsePatientLinkState(
          patientId: identity.uid,
          data: stateSnap.data()!,
        );
        if (state.phase == PatientLinkPhase.pendingUnlink &&
            state.pendingUnlinkRequestId != null) {
          final pendingRef = _unlinkRef(state.pendingUnlinkRequestId!);
          final pendingSnap = await tx.get(pendingRef);
          if (pendingSnap.exists && pendingSnap.data() != null) {
            return parseAuthenticatedUnlinkRequest(
              requestId: state.pendingUnlinkRequestId!,
              data: pendingSnap.data()!,
            );
          }
        }
        if (state.phase != PatientLinkPhase.linked ||
            state.activeLinkId == null ||
            state.activeCaretakerId == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.noActiveRelationship,
            'No active caretaker relationship to unlink.',
          );
        }

        final relationshipRef = _relationshipRef(state.activeLinkId!);
        final relationshipSnap = await tx.get(relationshipRef);
        if (!relationshipSnap.exists || relationshipSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.noActiveRelationship,
            'Active relationship document is missing.',
          );
        }
        final relationship = parseAuthenticatedRelationship(
          linkId: state.activeLinkId!,
          data: relationshipSnap.data()!,
        );
        if (!relationship.isActive) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.noActiveRelationship,
            'Relationship is not active.',
          );
        }

        tx.set(unlinkRef, {
          UnlinkRequestFields.requestId: id,
          UnlinkRequestFields.linkId: relationship.linkId,
          UnlinkRequestFields.patientId: identity.uid,
          UnlinkRequestFields.caretakerId: relationship.caretakerId,
          UnlinkRequestFields.status: 'pending',
          UnlinkRequestFields.patientDisplayName: patientName.isEmpty
              ? relationship.patientDisplayName
              : patientName,
          UnlinkRequestFields.caretakerDisplayName: caretakerName.isEmpty
              ? relationship.caretakerDisplayName
              : caretakerName,
          UnlinkRequestFields.createdAt: FieldValue.serverTimestamp(),
          UnlinkRequestFields.resolvedAt: null,
        });
        tx.set(stateRef, {
          PatientLinkStateFields.patientId: identity.uid,
          PatientLinkStateFields.phase: PatientLinkPhaseWire.pendingUnlink,
          PatientLinkStateFields.pendingLinkRequestId: null,
          PatientLinkStateFields.activeLinkId: relationship.linkId,
          PatientLinkStateFields.activeCaretakerId: relationship.caretakerId,
          PatientLinkStateFields.pendingUnlinkRequestId: id,
          PatientLinkStateFields.updatedAt: FieldValue.serverTimestamp(),
        });
        return null;
      });

      if (existing != null) {
        return existing;
      }
      final saved = await unlinkRef.get();
      return parseAuthenticatedUnlinkRequest(
        requestId: id,
        data: saved.data()!,
      );
    } catch (error) {
      _logLinkFailure('requestUnlink', error);
      throw mapFirestoreLinkError(error);
    }
  }

  @override
  Future<AuthenticatedUnlinkRequest> approveUnlink({
    required AuthenticatedIdentity identity,
    required String requestId,
  }) async {
    _requireUid(identity);
    final id = requestId.trim();
    final unlinkRef = _unlinkRef(id);

    try {
      final existing = await _firestore.runTransaction((tx) async {
        final unlinkSnap = await tx.get(unlinkRef);
        if (!unlinkSnap.exists || unlinkSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownRequest,
            'Unknown unlink request.',
          );
        }
        final unlink = parseAuthenticatedUnlinkRequest(
          requestId: id,
          data: unlinkSnap.data()!,
        );
        if (unlink.caretakerId != identity.uid) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.actorMismatch,
            'Only the linked caretaker may approve this unlink request.',
          );
        }
        final relationshipRef = _relationshipRef(unlink.linkId);
        final relationshipSnap = await tx.get(relationshipRef);
        if (unlink.status == UnlinkRequestStatus.approved) {
          return unlink;
        }
        if (unlink.status == UnlinkRequestStatus.rejected) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.conflictingDecision,
            'Unlink request was already rejected.',
          );
        }

        final stateRef = _stateRef(unlink.patientId);
        final stateSnap = await tx.get(stateRef);
        if (!stateSnap.exists || stateSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownRequest,
            'Patient link state is missing for this unlink request.',
          );
        }
        final state = parsePatientLinkState(
          patientId: unlink.patientId,
          data: stateSnap.data()!,
        );
        if (state.phase != PatientLinkPhase.pendingUnlink ||
            state.pendingUnlinkRequestId != id ||
            state.activeLinkId != unlink.linkId) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.relationshipEnded,
            'Unlink request no longer matches the active relationship.',
          );
        }
        if (!relationshipSnap.exists || relationshipSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.noActiveRelationship,
            'Relationship document is missing.',
          );
        }

        tx.update(unlinkRef, {
          UnlinkRequestFields.status: 'approved',
          UnlinkRequestFields.resolvedAt: FieldValue.serverTimestamp(),
        });
        tx.update(relationshipRef, {
          RelationshipFields.status: RelationshipStatusWire.ended,
          RelationshipFields.endedAt: FieldValue.serverTimestamp(),
        });
        tx.set(stateRef, {
          PatientLinkStateFields.patientId: unlink.patientId,
          PatientLinkStateFields.phase: PatientLinkPhaseWire.free,
          PatientLinkStateFields.pendingLinkRequestId: null,
          PatientLinkStateFields.activeLinkId: null,
          PatientLinkStateFields.activeCaretakerId: null,
          PatientLinkStateFields.pendingUnlinkRequestId: null,
          PatientLinkStateFields.updatedAt: FieldValue.serverTimestamp(),
        });
        return null;
      });

      if (existing != null) {
        return existing;
      }
      final saved = await unlinkRef.get();
      return parseAuthenticatedUnlinkRequest(
        requestId: id,
        data: saved.data()!,
      );
    } catch (error) {
      _logLinkFailure('approveUnlink', error);
      throw mapFirestoreLinkError(error);
    }
  }

  @override
  Future<AuthenticatedUnlinkRequest> rejectUnlink({
    required AuthenticatedIdentity identity,
    required String requestId,
  }) async {
    _requireUid(identity);
    final id = requestId.trim();
    final unlinkRef = _unlinkRef(id);

    try {
      final existing = await _firestore.runTransaction((tx) async {
        final unlinkSnap = await tx.get(unlinkRef);
        if (!unlinkSnap.exists || unlinkSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownRequest,
            'Unknown unlink request.',
          );
        }
        final unlink = parseAuthenticatedUnlinkRequest(
          requestId: id,
          data: unlinkSnap.data()!,
        );
        if (unlink.caretakerId != identity.uid) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.actorMismatch,
            'Only the linked caretaker may reject this unlink request.',
          );
        }
        if (unlink.status == UnlinkRequestStatus.rejected) {
          return unlink;
        }
        if (unlink.status == UnlinkRequestStatus.approved) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.conflictingDecision,
            'Unlink request was already approved.',
          );
        }

        final stateRef = _stateRef(unlink.patientId);
        final stateSnap = await tx.get(stateRef);
        if (!stateSnap.exists || stateSnap.data() == null) {
          throw const CaretakerLinkException(
            LinkServiceErrorCode.unknownRequest,
            'Patient link state is missing for this unlink request.',
          );
        }

        tx.update(unlinkRef, {
          UnlinkRequestFields.status: 'rejected',
          UnlinkRequestFields.resolvedAt: FieldValue.serverTimestamp(),
        });
        tx.set(stateRef, {
          PatientLinkStateFields.patientId: unlink.patientId,
          PatientLinkStateFields.phase: PatientLinkPhaseWire.linked,
          PatientLinkStateFields.pendingLinkRequestId: null,
          PatientLinkStateFields.activeLinkId: unlink.linkId,
          PatientLinkStateFields.activeCaretakerId: unlink.caretakerId,
          PatientLinkStateFields.pendingUnlinkRequestId: null,
          PatientLinkStateFields.updatedAt: FieldValue.serverTimestamp(),
        });
        return null;
      });

      if (existing != null) {
        return existing;
      }
      final saved = await unlinkRef.get();
      return parseAuthenticatedUnlinkRequest(
        requestId: id,
        data: saved.data()!,
      );
    } catch (error) {
      _logLinkFailure('rejectUnlink', error);
      throw mapFirestoreLinkError(error);
    }
  }

  void _requireUid(AuthenticatedIdentity identity) {
    _requireUidString(identity.uid);
  }

  void _requireUidString(String uid) {
    if (uid.trim().isEmpty) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.unknownPatient,
        'Authenticated UID is required.',
      );
    }
  }

  /// Developer diagnostics only — never log emails, tokens, or credentials.
  void _logLinkFailure(String operation, Object error) {
    if (!kDebugMode) {
      return;
    }
    if (error is FirebaseException) {
      debugPrint(
        'CaretakerLink/$operation failed: code=${error.code} '
        'plugin=${error.plugin}',
      );
      return;
    }
    if (error is CaretakerLinkException) {
      debugPrint('CaretakerLink/$operation failed: code=${error.code.name}');
      return;
    }
    debugPrint('CaretakerLink/$operation failed: ${error.runtimeType}');
  }
}
