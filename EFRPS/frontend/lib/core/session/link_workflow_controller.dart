import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts/account_profile_schema.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import '../auth/auth_models.dart';
import '../links/authenticated_link_models.dart';
import '../links/authenticated_link_observation.dart';
import '../links/caretaker_directory_models.dart';
import '../links/caretaker_directory_service.dart';
import '../links/caretaker_link_service.dart';
import '../links/link_models.dart';
import '../links/link_service.dart';

enum LinkMutationPhase {
  idle,
  saving,
  waitingForConfirmation,
  succeeded,
  failed,
}

/// Ready-gated authenticated caretaker link/unlink workflow.
///
/// Mutations require [AccountSessionReady] with the matching role. Unverified
/// same-UID sessions retain observations but disable mutations. Directory
/// ensure runs when a caretaker becomes Ready; failures surface as
/// [directoryEnsureError] with [retryDirectoryEnsure] rather than implying
/// the caretaker is discoverable.
class LinkWorkflowController extends ChangeNotifier {
  LinkWorkflowController({
    required AccountSessionController accountSession,
    required CaretakerLinkService linkService,
    required CaretakerDirectoryService directoryService,
  }) : _accountSession = accountSession,
       _linkService = linkService,
       _directoryService = directoryService {
    _accountSession.addListener(_onAccountSessionChanged);
    _onAccountSessionChanged();
  }

  final AccountSessionController _accountSession;
  final CaretakerLinkService _linkService;
  final CaretakerDirectoryService _directoryService;

  StreamSubscription<PatientLinkStateObservation>? _stateSub;
  StreamSubscription<LinkRequestListObservation>? _linkRequestsSub;
  StreamSubscription<UnlinkRequestListObservation>? _unlinkRequestsSub;
  StreamSubscription<RelationshipListObservation>? _relationshipsSub;
  StreamSubscription<CaretakerDirectoryEntry?>? _directoryEntrySub;

  String? _watchedUid;
  AccountRole? _watchedRole;
  String? _watchedDirectoryCaretakerId;
  int _sessionGeneration = 0;
  int _mutationId = 0;
  bool _disposed = false;
  bool _ensuringDirectory = false;

  PatientLinkStateObservation? patientStateObservation;
  LinkRequestListObservation? linkRequestsObservation;
  UnlinkRequestListObservation? unlinkRequestsObservation;
  RelationshipListObservation? relationshipsObservation;

  /// Relationship-stream failure; clears prior relationship confirmation.
  Object? relationshipsObservationError;
  Object? observationError;

  /// Live directory projection for the patient's linked/pending caretaker.
  CaretakerDirectoryEntry? linkedCaretakerDirectory;

  List<CaretakerDirectoryEntry> searchResults = const [];
  bool searchLoading = false;
  Object? searchError;

  /// Set when caretaker directory self-heal fails; cleared on success/retry/sign-out.
  Object? directoryEnsureError;
  bool directoryEnsureLoading = false;

  LinkMutationPhase mutationPhase = LinkMutationPhase.idle;
  Object? mutationError;
  String? pendingLinkRequestId;
  String? pendingUnlinkRequestId;

  bool get isMutationInFlight =>
      mutationPhase == LinkMutationPhase.saving ||
      mutationPhase == LinkMutationPhase.waitingForConfirmation;

  bool get canPatientMutate {
    final state = _accountSession.state;
    return state is AccountSessionReady &&
        state.profile.role == AccountRole.patient;
  }

  bool get canCaretakerMutate {
    final state = _accountSession.state;
    return state is AccountSessionReady &&
        state.profile.role == AccountRole.caretaker;
  }

  PatientLinkState get patientState =>
      patientStateObservation?.value ??
      PatientLinkState(
        patientId: _watchedUid ?? '',
        phase: PatientLinkPhase.free,
      );

  List<AuthenticatedLinkRequest> get linkRequests =>
      linkRequestsObservation?.items ?? const [];

  List<AuthenticatedUnlinkRequest> get unlinkRequests =>
      unlinkRequestsObservation?.items ?? const [];

  List<AuthenticatedRelationship> get activeRelationships =>
      relationshipsObservation?.items ?? const [];

  AuthenticatedLinkRequest? get pendingLinkRequest {
    final id = patientState.pendingLinkRequestId;
    if (id == null) {
      return null;
    }
    for (final request in linkRequests) {
      if (request.requestId == id) {
        return request;
      }
    }
    return null;
  }

  AuthenticatedUnlinkRequest? get pendingUnlinkRequest {
    final id = patientState.pendingUnlinkRequestId;
    if (id == null) {
      return null;
    }
    for (final request in unlinkRequests) {
      if (request.requestId == id) {
        return request;
      }
    }
    return null;
  }

  AuthenticatedRelationship? get activeRelationshipForPatient {
    final linkId = patientState.activeLinkId;
    if (linkId == null) {
      return null;
    }
    for (final request in linkRequests) {
      if (request.status == LinkRequestStatus.accepted &&
          'rel_${request.requestId}' == linkId) {
        return AuthenticatedRelationship(
          linkId: linkId,
          patientId: request.patientId,
          caretakerId: request.caretakerId,
          sourceLinkRequestId: request.requestId,
          status: RelationshipStatus.active,
          patientDisplayName: request.patientDisplayName,
          caretakerDisplayName: resolvedCaretakerDisplayName(
            caretakerId: request.caretakerId,
            fallback: request.caretakerDisplayName,
          ),
        );
      }
    }
    final caretakerId = patientState.activeCaretakerId ?? '';
    return AuthenticatedRelationship(
      linkId: linkId,
      patientId: patientState.patientId,
      caretakerId: caretakerId,
      sourceLinkRequestId: '',
      status: RelationshipStatus.active,
      patientDisplayName: '',
      caretakerDisplayName: resolvedCaretakerDisplayName(
        caretakerId: caretakerId,
        fallback: '',
      ),
    );
  }

  /// Prefers the live caretaker directory name over frozen link snapshots.
  String resolvedCaretakerDisplayName({
    required String caretakerId,
    required String fallback,
  }) {
    final id = caretakerId.trim();
    final live = linkedCaretakerDirectory;
    if (id.isNotEmpty &&
        live != null &&
        live.caretakerId == id &&
        live.displayName.trim().isNotEmpty) {
      return live.displayName.trim();
    }
    final trimmedFallback = fallback.trim();
    if (trimmedFallback.isNotEmpty) {
      return trimmedFallback;
    }
    return id;
  }

  String? get _targetLinkedCaretakerId {
    final activeId = patientState.activeCaretakerId?.trim();
    if (activeId != null && activeId.isNotEmpty) {
      return activeId;
    }
    final pendingId = pendingLinkRequest?.caretakerId.trim();
    if (pendingId != null && pendingId.isNotEmpty) {
      return pendingId;
    }
    return null;
  }

  void _onAccountSessionChanged() {
    if (_disposed) {
      return;
    }
    final state = _accountSession.state;
    if (state is AccountSessionReady) {
      _startWatch(state.identity, state.profile.role);
      if (state.profile.role == AccountRole.caretaker) {
        unawaited(_ensureDirectory(state.identity, state.profile.displayName));
      }
      return;
    }
    if (state is AccountSessionProfileUnverified &&
        _watchedUid != null &&
        state.identity.uid == _watchedUid) {
      // Hold existing subscriptions.
      return;
    }
    _stopWatch();
  }

  /// Retries caretaker directory initialization after [directoryEnsureError].
  Future<void> retryDirectoryEnsure() async {
    final state = _accountSession.state;
    if (_disposed ||
        state is! AccountSessionReady ||
        state.profile.role != AccountRole.caretaker) {
      return;
    }
    await _ensureDirectory(state.identity, state.profile.displayName);
  }

  Future<void> _ensureDirectory(
    AuthenticatedIdentity identity,
    String displayName,
  ) async {
    if (_ensuringDirectory || _disposed) {
      return;
    }
    _ensuringDirectory = true;
    directoryEnsureLoading = true;
    directoryEnsureError = null;
    notifyListeners();
    try {
      await _directoryService.ensureOwnDirectoryEntry(
        identity: identity,
        displayName: displayName,
      );
      if (_disposed) {
        return;
      }
      directoryEnsureError = null;
    } catch (error) {
      if (_disposed) {
        return;
      }
      directoryEnsureError = error;
    } finally {
      _ensuringDirectory = false;
      directoryEnsureLoading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  void _startWatch(AuthenticatedIdentity identity, AccountRole role) {
    if (_watchedUid == identity.uid && _watchedRole == role) {
      return;
    }
    _stopWatch();
    _watchedUid = identity.uid;
    _watchedRole = role;
    final generation = ++_sessionGeneration;
    observationError = null;
    relationshipsObservationError = null;

    if (role == AccountRole.patient) {
      _stateSub = _linkService
          .watchPatientLinkState(identity: identity)
          .listen(
            (observation) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              patientStateObservation = observation;
              _syncLinkedCaretakerDirectoryWatch();
              notifyListeners();
            },
            onError: (Object error) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              observationError = error;
              notifyListeners();
            },
          );
      _linkRequestsSub = _linkService
          .watchPatientLinkRequests(identity: identity)
          .listen(
            (observation) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              linkRequestsObservation = observation;
              _syncLinkedCaretakerDirectoryWatch();
              notifyListeners();
            },
            onError: (Object error) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              observationError = error;
              notifyListeners();
            },
          );
      _unlinkRequestsSub = _linkService
          .watchPatientUnlinkRequests(identity: identity)
          .listen(
            (observation) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              unlinkRequestsObservation = observation;
              notifyListeners();
            },
            onError: (Object error) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              observationError = error;
              notifyListeners();
            },
          );
      _syncLinkedCaretakerDirectoryWatch();
    } else if (role == AccountRole.caretaker) {
      _linkRequestsSub = _linkService
          .watchCaretakerLinkRequests(identity: identity)
          .listen(
            (observation) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              linkRequestsObservation = observation;
              notifyListeners();
            },
            onError: (Object error) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              observationError = error;
              notifyListeners();
            },
          );
      _unlinkRequestsSub = _linkService
          .watchCaretakerUnlinkRequests(identity: identity)
          .listen(
            (observation) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              unlinkRequestsObservation = observation;
              notifyListeners();
            },
            onError: (Object error) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              observationError = error;
              notifyListeners();
            },
          );
      _relationshipsSub = _linkService
          .watchCaretakerActiveRelationships(identity: identity)
          .listen(
            (observation) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              relationshipsObservationError = null;
              relationshipsObservation = observation;
              notifyListeners();
            },
            onError: (Object error) {
              if (_disposed || generation != _sessionGeneration) {
                return;
              }
              // Invalidate any prior confirmation; recovery needs a fresh
              // server-confirmed relationship observation.
              relationshipsObservation = null;
              relationshipsObservationError = error;
              observationError = error;
              notifyListeners();
            },
          );
    }
    notifyListeners();
  }

  void _stopWatch() {
    _stateSub?.cancel();
    _linkRequestsSub?.cancel();
    _unlinkRequestsSub?.cancel();
    _relationshipsSub?.cancel();
    _stateSub = null;
    _linkRequestsSub = null;
    _unlinkRequestsSub = null;
    _relationshipsSub = null;
    _stopDirectoryWatch();
    _watchedUid = null;
    _watchedRole = null;
    patientStateObservation = null;
    linkRequestsObservation = null;
    unlinkRequestsObservation = null;
    relationshipsObservation = null;
    relationshipsObservationError = null;
    observationError = null;
    searchResults = const [];
    searchError = null;
    directoryEnsureError = null;
    directoryEnsureLoading = false;
  }

  void _stopDirectoryWatch() {
    _directoryEntrySub?.cancel();
    _directoryEntrySub = null;
    _watchedDirectoryCaretakerId = null;
    linkedCaretakerDirectory = null;
  }

  void _syncLinkedCaretakerDirectoryWatch() {
    if (_disposed) {
      return;
    }
    final state = _accountSession.state;
    if (state is! AccountSessionReady ||
        state.profile.role != AccountRole.patient ||
        _watchedRole != AccountRole.patient) {
      _stopDirectoryWatch();
      return;
    }
    final target = _targetLinkedCaretakerId;
    if (target == null) {
      _stopDirectoryWatch();
      return;
    }
    if (_watchedDirectoryCaretakerId == target && _directoryEntrySub != null) {
      return;
    }

    _directoryEntrySub?.cancel();
    _directoryEntrySub = null;
    linkedCaretakerDirectory = null;
    _watchedDirectoryCaretakerId = target;
    final generation = _sessionGeneration;
    final uid = state.identity.uid;
    _directoryEntrySub = _directoryService
        .watchDirectoryEntry(identity: state.identity, caretakerId: target)
        .listen(
          (entry) {
            if (_disposed ||
                generation != _sessionGeneration ||
                _watchedUid != uid ||
                _watchedDirectoryCaretakerId != target) {
              return;
            }
            linkedCaretakerDirectory = entry;
            notifyListeners();
          },
          onError: (Object error) {
            if (_disposed ||
                generation != _sessionGeneration ||
                _watchedUid != uid) {
              return;
            }
            // Keep frozen snapshot names if directory watch fails.
            linkedCaretakerDirectory = null;
            notifyListeners();
          },
        );
  }

  Future<void> searchCaretakers(String query) async {
    final state = _accountSession.state;
    if (state is! AccountSessionReady || _disposed) {
      return;
    }
    searchLoading = true;
    searchError = null;
    notifyListeners();
    try {
      searchResults = await _directoryService.searchCaretakers(
        identity: state.identity,
        query: query,
      );
    } catch (error) {
      searchError = error;
      searchResults = const [];
    } finally {
      searchLoading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<void> sendLinkRequest({
    required String caretakerId,
    required String caretakerDisplayName,
  }) async {
    final state = _accountSession.state;
    if (_disposed || isMutationInFlight || !canPatientMutate) {
      if (!canPatientMutate) {
        mutationError = const CaretakerLinkException(
          LinkServiceErrorCode.actorMismatch,
          'Link requests require a confirmed patient session.',
        );
        mutationPhase = LinkMutationPhase.failed;
        notifyListeners();
      }
      return;
    }
    final ready = state as AccountSessionReady;
    pendingLinkRequestId ??= _linkService.allocateLinkRequestId(
      identity: ready.identity,
    );
    final operationId = ++_mutationId;
    mutationPhase = LinkMutationPhase.saving;
    mutationError = null;
    notifyListeners();

    try {
      final request = await _linkService.sendLinkRequest(
        identity: ready.identity,
        caretakerId: caretakerId,
        patientDisplayName: ready.profile.displayName,
        caretakerDisplayName: caretakerDisplayName,
        requestId: pendingLinkRequestId,
      );
      if (_disposed || operationId != _mutationId) {
        return;
      }
      mutationPhase = LinkMutationPhase.waitingForConfirmation;
      notifyListeners();
      await _waitForPatientPhase(
        PatientLinkPhase.pendingLink,
        pendingRequestId: request.requestId,
      );
      if (_disposed || operationId != _mutationId) {
        return;
      }
      pendingLinkRequestId = null;
      mutationPhase = LinkMutationPhase.succeeded;
      notifyListeners();
    } catch (error) {
      if (_disposed || operationId != _mutationId) {
        return;
      }
      mutationError = error;
      mutationPhase = LinkMutationPhase.failed;
      notifyListeners();
    }
  }

  Future<void> requestUnlink() async {
    final state = _accountSession.state;
    if (_disposed || isMutationInFlight || !canPatientMutate) {
      return;
    }
    final ready = state as AccountSessionReady;
    final active = activeRelationshipForPatient;
    pendingUnlinkRequestId ??= _linkService.allocateUnlinkRequestId(
      identity: ready.identity,
    );
    final operationId = ++_mutationId;
    mutationPhase = LinkMutationPhase.saving;
    mutationError = null;
    notifyListeners();
    try {
      await _linkService.requestUnlink(
        identity: ready.identity,
        patientDisplayName: ready.profile.displayName,
        caretakerDisplayName: active?.caretakerDisplayName ?? '',
        requestId: pendingUnlinkRequestId,
      );
      if (_disposed || operationId != _mutationId) {
        return;
      }
      mutationPhase = LinkMutationPhase.waitingForConfirmation;
      notifyListeners();
      await _waitForPatientPhase(PatientLinkPhase.pendingUnlink);
      if (_disposed || operationId != _mutationId) {
        return;
      }
      pendingUnlinkRequestId = null;
      mutationPhase = LinkMutationPhase.succeeded;
      notifyListeners();
    } catch (error) {
      if (_disposed || operationId != _mutationId) {
        return;
      }
      mutationError = error;
      mutationPhase = LinkMutationPhase.failed;
      notifyListeners();
    }
  }

  Future<void> acceptLinkRequest(String requestId) async {
    await _caretakerDecide(
      () => _linkService.acceptLinkRequest(
        identity: (_accountSession.state as AccountSessionReady).identity,
        requestId: requestId,
      ),
      successWhen: () => linkRequests.any(
        (item) =>
            item.requestId == requestId &&
            item.status == LinkRequestStatus.accepted,
      ),
    );
  }

  Future<void> rejectLinkRequest(String requestId) async {
    await _caretakerDecide(
      () => _linkService.rejectLinkRequest(
        identity: (_accountSession.state as AccountSessionReady).identity,
        requestId: requestId,
      ),
      successWhen: () => linkRequests.any(
        (item) =>
            item.requestId == requestId &&
            item.status == LinkRequestStatus.rejected,
      ),
    );
  }

  Future<void> approveUnlink(String requestId) async {
    await _caretakerDecide(
      () => _linkService.approveUnlink(
        identity: (_accountSession.state as AccountSessionReady).identity,
        requestId: requestId,
      ),
      successWhen: () => unlinkRequests.any(
        (item) =>
            item.requestId == requestId &&
            item.status == UnlinkRequestStatus.approved,
      ),
    );
  }

  Future<void> rejectUnlink(String requestId) async {
    await _caretakerDecide(
      () => _linkService.rejectUnlink(
        identity: (_accountSession.state as AccountSessionReady).identity,
        requestId: requestId,
      ),
      successWhen: () => unlinkRequests.any(
        (item) =>
            item.requestId == requestId &&
            item.status == UnlinkRequestStatus.rejected,
      ),
    );
  }

  Future<void> _caretakerDecide(
    Future<Object?> Function() action, {
    required bool Function() successWhen,
  }) async {
    if (_disposed || isMutationInFlight || !canCaretakerMutate) {
      return;
    }
    final operationId = ++_mutationId;
    mutationPhase = LinkMutationPhase.saving;
    mutationError = null;
    notifyListeners();
    try {
      await action();
      if (_disposed || operationId != _mutationId) {
        return;
      }
      mutationPhase = LinkMutationPhase.waitingForConfirmation;
      notifyListeners();
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while (DateTime.now().isBefore(deadline)) {
        if (successWhen()) {
          mutationPhase = LinkMutationPhase.succeeded;
          notifyListeners();
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (_disposed || operationId != _mutationId) {
          return;
        }
      }
      mutationPhase = LinkMutationPhase.succeeded;
      notifyListeners();
    } catch (error) {
      if (_disposed || operationId != _mutationId) {
        return;
      }
      mutationError = error;
      mutationPhase = LinkMutationPhase.failed;
      notifyListeners();
    }
  }

  Future<void> _waitForPatientPhase(
    PatientLinkPhase phase, {
    String? pendingRequestId,
  }) async {
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (DateTime.now().isBefore(deadline)) {
      final observation = patientStateObservation;
      final state = observation?.value;
      if (observation != null &&
          observation.isServerConfirmed &&
          state != null &&
          state.phase == phase &&
          (pendingRequestId == null ||
              state.pendingLinkRequestId == pendingRequestId)) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_disposed) {
        return;
      }
    }
  }

  void acknowledgeResult() {
    if (mutationPhase == LinkMutationPhase.succeeded ||
        mutationPhase == LinkMutationPhase.failed) {
      mutationPhase = LinkMutationPhase.idle;
      mutationError = null;
      notifyListeners();
    }
  }

  void clearAfterSignOutOrSwitch() {
    _sessionGeneration += 1;
    _mutationId += 1;
    _stopWatch();
    mutationPhase = LinkMutationPhase.idle;
    mutationError = null;
    pendingLinkRequestId = null;
    pendingUnlinkRequestId = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _accountSession.removeListener(_onAccountSessionChanged);
    _stopWatch();
    super.dispose();
  }
}
