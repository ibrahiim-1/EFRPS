import 'dart:async';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_observation.dart';
import 'package:efrps_mobile/core/links/authenticated_link_schema.dart';
import 'package:efrps_mobile/core/links/caretaker_link_service.dart';
import 'package:efrps_mobile/core/links/link_models.dart';
import 'package:efrps_mobile/core/links/link_service.dart';

/// In-memory [CaretakerLinkService] mirroring locked MockLinkService rules.
class FakeCaretakerLinkService implements CaretakerLinkService {
  final Map<String, PatientLinkState> states = {};
  final Map<String, AuthenticatedLinkRequest> linkRequests = {};
  final Map<String, AuthenticatedRelationship> relationships = {};
  final Map<String, AuthenticatedUnlinkRequest> unlinkRequests = {};

  final _stateControllers =
      <String, StreamController<PatientLinkStateObservation>>{};
  final _patientLinkControllers =
      <String, StreamController<LinkRequestListObservation>>{};
  final _caretakerLinkControllers =
      <String, StreamController<LinkRequestListObservation>>{};
  final _caretakerUnlinkControllers =
      <String, StreamController<UnlinkRequestListObservation>>{};
  final _patientUnlinkControllers =
      <String, StreamController<UnlinkRequestListObservation>>{};
  final _relationshipControllers =
      <String, StreamController<RelationshipListObservation>>{};

  int _seq = 0;
  Duration? operationDelay;
  Object? failNextMutationWith;

  Future<void> _maybeDelay() async {
    final delay = operationDelay;
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
  }

  void _maybeFailMutation() {
    if (failNextMutationWith != null) {
      final error = failNextMutationWith!;
      failNextMutationWith = null;
      throw error;
    }
  }

  @override
  String allocateLinkRequestId({required AuthenticatedIdentity identity}) {
    _seq += 1;
    return 'link-req-$_seq';
  }

  @override
  String allocateUnlinkRequestId({required AuthenticatedIdentity identity}) {
    _seq += 1;
    return 'unlink-req-$_seq';
  }

  @override
  Stream<PatientLinkStateObservation> watchPatientLinkState({
    required AuthenticatedIdentity identity,
  }) {
    return watchSelectedPatientLinkState(
      identity: identity,
      patientId: identity.uid,
    );
  }

  @override
  Stream<PatientLinkStateObservation> watchSelectedPatientLinkState({
    required AuthenticatedIdentity identity,
    required String patientId,
  }) {
    final trimmed = patientId.trim();
    final controller = _stateControllers.putIfAbsent(
      trimmed,
      () => StreamController<PatientLinkStateObservation>.broadcast(),
    );
    scheduleMicrotask(() => _emitState(trimmed));
    return controller.stream;
  }

  @override
  Stream<LinkRequestListObservation> watchPatientLinkRequests({
    required AuthenticatedIdentity identity,
  }) {
    final controller = _patientLinkControllers.putIfAbsent(
      identity.uid,
      () => StreamController<LinkRequestListObservation>.broadcast(),
    );
    scheduleMicrotask(() => _emitPatientLinks(identity.uid));
    return controller.stream;
  }

  @override
  Stream<LinkRequestListObservation> watchCaretakerLinkRequests({
    required AuthenticatedIdentity identity,
  }) {
    final controller = _caretakerLinkControllers.putIfAbsent(
      identity.uid,
      () => StreamController<LinkRequestListObservation>.broadcast(),
    );
    scheduleMicrotask(() => _emitCaretakerLinks(identity.uid));
    return controller.stream;
  }

  @override
  Stream<UnlinkRequestListObservation> watchCaretakerUnlinkRequests({
    required AuthenticatedIdentity identity,
  }) {
    final controller = _caretakerUnlinkControllers.putIfAbsent(
      identity.uid,
      () => StreamController<UnlinkRequestListObservation>.broadcast(),
    );
    scheduleMicrotask(() => _emitCaretakerUnlinks(identity.uid));
    return controller.stream;
  }

  @override
  Stream<UnlinkRequestListObservation> watchPatientUnlinkRequests({
    required AuthenticatedIdentity identity,
  }) {
    final controller = _patientUnlinkControllers.putIfAbsent(
      identity.uid,
      () => StreamController<UnlinkRequestListObservation>.broadcast(),
    );
    scheduleMicrotask(() => _emitPatientUnlinks(identity.uid));
    return controller.stream;
  }

  @override
  Stream<RelationshipListObservation> watchCaretakerActiveRelationships({
    required AuthenticatedIdentity identity,
  }) {
    final controller = _relationshipControllers.putIfAbsent(
      identity.uid,
      () => StreamController<RelationshipListObservation>.broadcast(),
    );
    scheduleMicrotask(() => _emitRelationships(identity.uid));
    return controller.stream;
  }

  @override
  Future<AuthenticatedLinkRequest> sendLinkRequest({
    required AuthenticatedIdentity identity,
    required String caretakerId,
    required String patientDisplayName,
    required String caretakerDisplayName,
    String? requestId,
  }) async {
    await _maybeDelay();
    _maybeFailMutation();
    final state = states[identity.uid];
    if (state != null && state.phase != PatientLinkPhase.free) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.patientAlreadyPendingOrLinked,
        'Patient already pending or linked.',
      );
    }
    final id = requestId?.trim().isNotEmpty == true
        ? requestId!.trim()
        : allocateLinkRequestId(identity: identity);
    final request = AuthenticatedLinkRequest(
      requestId: id,
      patientId: identity.uid,
      caretakerId: caretakerId,
      status: LinkRequestStatus.pending,
      patientDisplayName: patientDisplayName,
      caretakerDisplayName: caretakerDisplayName,
      createdAt: DateTime.utc(2026, 1, 1),
    );
    linkRequests[id] = request;
    states[identity.uid] = PatientLinkState(
      patientId: identity.uid,
      phase: PatientLinkPhase.pendingLink,
      pendingLinkRequestId: id,
      updatedAt: DateTime.utc(2026, 1, 1),
    );
    _notifyAll(identity.uid, caretakerId);
    return request;
  }

  @override
  Future<AuthenticatedRelationship> acceptLinkRequest({
    required AuthenticatedIdentity identity,
    required String requestId,
  }) async {
    final request = linkRequests[requestId];
    if (request == null) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.unknownRequest,
        'Unknown request',
      );
    }
    if (request.caretakerId != identity.uid) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.actorMismatch,
        'Actor mismatch',
      );
    }
    final linkId = AuthenticatedLinkPaths.relationshipIdForRequest(requestId);
    if (request.status == LinkRequestStatus.accepted) {
      final existing = relationships[linkId];
      if (existing != null && existing.isActive) {
        return existing;
      }
      throw const CaretakerLinkException(
        LinkServiceErrorCode.relationshipEnded,
        'Relationship ended',
      );
    }
    if (request.status == LinkRequestStatus.rejected) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.conflictingDecision,
        'Already rejected',
      );
    }
    final relationship = AuthenticatedRelationship(
      linkId: linkId,
      patientId: request.patientId,
      caretakerId: request.caretakerId,
      sourceLinkRequestId: requestId,
      status: RelationshipStatus.active,
      patientDisplayName: request.patientDisplayName,
      caretakerDisplayName: request.caretakerDisplayName,
      establishedAt: DateTime.utc(2026, 1, 2),
    );
    linkRequests[requestId] = AuthenticatedLinkRequest(
      requestId: request.requestId,
      patientId: request.patientId,
      caretakerId: request.caretakerId,
      status: LinkRequestStatus.accepted,
      patientDisplayName: request.patientDisplayName,
      caretakerDisplayName: request.caretakerDisplayName,
      createdAt: request.createdAt,
      resolvedAt: DateTime.utc(2026, 1, 2),
    );
    relationships[linkId] = relationship;
    states[request.patientId] = PatientLinkState(
      patientId: request.patientId,
      phase: PatientLinkPhase.linked,
      activeLinkId: linkId,
      activeCaretakerId: request.caretakerId,
      updatedAt: DateTime.utc(2026, 1, 2),
    );
    _notifyAll(request.patientId, request.caretakerId);
    return relationship;
  }

  @override
  Future<AuthenticatedLinkRequest> rejectLinkRequest({
    required AuthenticatedIdentity identity,
    required String requestId,
  }) async {
    final request = linkRequests[requestId];
    if (request == null) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.unknownRequest,
        'Unknown request',
      );
    }
    if (request.caretakerId != identity.uid) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.actorMismatch,
        'Actor mismatch',
      );
    }
    if (request.status == LinkRequestStatus.rejected) {
      return request;
    }
    if (request.status == LinkRequestStatus.accepted) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.conflictingDecision,
        'Already accepted',
      );
    }
    final rejected = AuthenticatedLinkRequest(
      requestId: request.requestId,
      patientId: request.patientId,
      caretakerId: request.caretakerId,
      status: LinkRequestStatus.rejected,
      patientDisplayName: request.patientDisplayName,
      caretakerDisplayName: request.caretakerDisplayName,
      createdAt: request.createdAt,
      resolvedAt: DateTime.utc(2026, 1, 2),
    );
    linkRequests[requestId] = rejected;
    states[request.patientId] = PatientLinkState(
      patientId: request.patientId,
      phase: PatientLinkPhase.free,
      updatedAt: DateTime.utc(2026, 1, 2),
    );
    _notifyAll(request.patientId, request.caretakerId);
    return rejected;
  }

  @override
  Future<AuthenticatedUnlinkRequest> requestUnlink({
    required AuthenticatedIdentity identity,
    required String patientDisplayName,
    required String caretakerDisplayName,
    String? requestId,
  }) async {
    final state = states[identity.uid];
    if (state?.phase == PatientLinkPhase.pendingUnlink &&
        state?.pendingUnlinkRequestId != null) {
      return unlinkRequests[state!.pendingUnlinkRequestId!]!;
    }
    if (state == null ||
        state.phase != PatientLinkPhase.linked ||
        state.activeLinkId == null ||
        state.activeCaretakerId == null) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.noActiveRelationship,
        'No active relationship',
      );
    }
    final id = requestId?.trim().isNotEmpty == true
        ? requestId!.trim()
        : allocateUnlinkRequestId(identity: identity);
    final rel = relationships[state.activeLinkId!]!;
    final unlink = AuthenticatedUnlinkRequest(
      requestId: id,
      linkId: rel.linkId,
      patientId: identity.uid,
      caretakerId: rel.caretakerId,
      status: UnlinkRequestStatus.pending,
      patientDisplayName: patientDisplayName,
      caretakerDisplayName: caretakerDisplayName,
      createdAt: DateTime.utc(2026, 1, 3),
    );
    unlinkRequests[id] = unlink;
    states[identity.uid] = PatientLinkState(
      patientId: identity.uid,
      phase: PatientLinkPhase.pendingUnlink,
      activeLinkId: rel.linkId,
      activeCaretakerId: rel.caretakerId,
      pendingUnlinkRequestId: id,
      updatedAt: DateTime.utc(2026, 1, 3),
    );
    _notifyAll(identity.uid, rel.caretakerId);
    return unlink;
  }

  @override
  Future<AuthenticatedUnlinkRequest> approveUnlink({
    required AuthenticatedIdentity identity,
    required String requestId,
  }) async {
    final unlink = unlinkRequests[requestId];
    if (unlink == null) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.unknownRequest,
        'Unknown unlink',
      );
    }
    if (unlink.caretakerId != identity.uid) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.actorMismatch,
        'Actor mismatch',
      );
    }
    if (unlink.status == UnlinkRequestStatus.approved) {
      return unlink;
    }
    if (unlink.status == UnlinkRequestStatus.rejected) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.conflictingDecision,
        'Already rejected',
      );
    }
    final approved = AuthenticatedUnlinkRequest(
      requestId: unlink.requestId,
      linkId: unlink.linkId,
      patientId: unlink.patientId,
      caretakerId: unlink.caretakerId,
      status: UnlinkRequestStatus.approved,
      patientDisplayName: unlink.patientDisplayName,
      caretakerDisplayName: unlink.caretakerDisplayName,
      createdAt: unlink.createdAt,
      resolvedAt: DateTime.utc(2026, 1, 4),
    );
    unlinkRequests[requestId] = approved;
    final rel = relationships[unlink.linkId]!;
    relationships[unlink.linkId] = AuthenticatedRelationship(
      linkId: rel.linkId,
      patientId: rel.patientId,
      caretakerId: rel.caretakerId,
      sourceLinkRequestId: rel.sourceLinkRequestId,
      status: RelationshipStatus.ended,
      patientDisplayName: rel.patientDisplayName,
      caretakerDisplayName: rel.caretakerDisplayName,
      establishedAt: rel.establishedAt,
      endedAt: DateTime.utc(2026, 1, 4),
    );
    states[unlink.patientId] = PatientLinkState(
      patientId: unlink.patientId,
      phase: PatientLinkPhase.free,
      updatedAt: DateTime.utc(2026, 1, 4),
    );
    _notifyAll(unlink.patientId, unlink.caretakerId);
    return approved;
  }

  @override
  Future<AuthenticatedUnlinkRequest> rejectUnlink({
    required AuthenticatedIdentity identity,
    required String requestId,
  }) async {
    final unlink = unlinkRequests[requestId];
    if (unlink == null) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.unknownRequest,
        'Unknown unlink',
      );
    }
    if (unlink.caretakerId != identity.uid) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.actorMismatch,
        'Actor mismatch',
      );
    }
    if (unlink.status == UnlinkRequestStatus.rejected) {
      return unlink;
    }
    if (unlink.status == UnlinkRequestStatus.approved) {
      throw const CaretakerLinkException(
        LinkServiceErrorCode.conflictingDecision,
        'Already approved',
      );
    }
    final rejected = AuthenticatedUnlinkRequest(
      requestId: unlink.requestId,
      linkId: unlink.linkId,
      patientId: unlink.patientId,
      caretakerId: unlink.caretakerId,
      status: UnlinkRequestStatus.rejected,
      patientDisplayName: unlink.patientDisplayName,
      caretakerDisplayName: unlink.caretakerDisplayName,
      createdAt: unlink.createdAt,
      resolvedAt: DateTime.utc(2026, 1, 4),
    );
    unlinkRequests[requestId] = rejected;
    states[unlink.patientId] = PatientLinkState(
      patientId: unlink.patientId,
      phase: PatientLinkPhase.linked,
      activeLinkId: unlink.linkId,
      activeCaretakerId: unlink.caretakerId,
      updatedAt: DateTime.utc(2026, 1, 4),
    );
    _notifyAll(unlink.patientId, unlink.caretakerId);
    return rejected;
  }

  void _notifyAll(String patientId, String caretakerId) {
    _emitState(patientId);
    _emitPatientLinks(patientId);
    _emitCaretakerLinks(caretakerId);
    _emitPatientUnlinks(patientId);
    _emitCaretakerUnlinks(caretakerId);
    _emitRelationships(caretakerId);
  }

  void _emitState(String uid) {
    final controller = _stateControllers[uid];
    if (controller == null || controller.isClosed) {
      return;
    }
    final state =
        states[uid] ??
        PatientLinkState(patientId: uid, phase: PatientLinkPhase.free);
    controller.add(
      PatientLinkStateObservation(
        value: state,
        exists: states.containsKey(uid),
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
  }

  void _emitPatientLinks(String uid) {
    final controller = _patientLinkControllers[uid];
    if (controller == null || controller.isClosed) {
      return;
    }
    final items = linkRequests.values
        .where((item) => item.patientId == uid)
        .toList(growable: false);
    controller.add(
      LinkRequestListObservation(
        items: items,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
  }

  void _emitCaretakerLinks(String uid) {
    final controller = _caretakerLinkControllers[uid];
    if (controller == null || controller.isClosed) {
      return;
    }
    final items = linkRequests.values
        .where((item) => item.caretakerId == uid)
        .toList(growable: false);
    controller.add(
      LinkRequestListObservation(
        items: items,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
  }

  void _emitPatientUnlinks(String uid) {
    final controller = _patientUnlinkControllers[uid];
    if (controller == null || controller.isClosed) {
      return;
    }
    final items = unlinkRequests.values
        .where((item) => item.patientId == uid)
        .toList(growable: false);
    controller.add(
      UnlinkRequestListObservation(
        items: items,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
  }

  void _emitCaretakerUnlinks(String uid) {
    final controller = _caretakerUnlinkControllers[uid];
    if (controller == null || controller.isClosed) {
      return;
    }
    final items = unlinkRequests.values
        .where((item) => item.caretakerId == uid)
        .toList(growable: false);
    controller.add(
      UnlinkRequestListObservation(
        items: items,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
  }

  void _emitRelationships(String uid) {
    final controller = _relationshipControllers[uid];
    if (controller == null || controller.isClosed) {
      return;
    }
    final items = relationships.values
        .where((item) => item.caretakerId == uid && item.isActive)
        .toList(growable: false);
    controller.add(
      RelationshipListObservation(
        items: items,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
  }

  /// Test helper: re-push current relationship list for [caretakerId].
  void emitRelationshipsNow(String caretakerId) =>
      _emitRelationships(caretakerId);

  /// Test helper: re-push current link state for [patientId].
  void emitStateNow(String patientId) => _emitState(patientId);

  /// Test helper: push an arbitrary relationship list observation.
  void emitRelationshipsObservation(
    String caretakerId,
    RelationshipListObservation observation,
  ) {
    final controller = _relationshipControllers.putIfAbsent(
      caretakerId,
      () => StreamController<RelationshipListObservation>.broadcast(),
    );
    controller.add(observation);
  }

  /// Test helper: fail the caretaker relationships stream.
  void emitRelationshipsError(String caretakerId, Object error) {
    final controller = _relationshipControllers.putIfAbsent(
      caretakerId,
      () => StreamController<RelationshipListObservation>.broadcast(),
    );
    controller.addError(error);
  }

  /// Test helper: push an arbitrary selected-patient link-state observation.
  void emitStateObservation(
    String patientId,
    PatientLinkStateObservation observation,
  ) {
    final controller = _stateControllers.putIfAbsent(
      patientId,
      () => StreamController<PatientLinkStateObservation>.broadcast(),
    );
    controller.add(observation);
  }
}
