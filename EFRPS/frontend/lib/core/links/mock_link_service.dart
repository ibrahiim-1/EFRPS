import 'package:flutter/foundation.dart';

import 'link_models.dart';
import 'link_service.dart';

/// In-memory [LinkService] for local demos and tests.
///
/// Starts with no relationships or requests. Known accounts must be registered
/// explicitly; independent presentation fixtures are not imported or linked.
///
/// Callers may listen for state changes through [ChangeNotifier]. This is not
/// a mutable global singleton — create and own one instance per app/demo scope.
class MockLinkService extends ChangeNotifier implements LinkService {
  MockLinkService({
    LinkServiceClock? clock,
    LinkServiceIdGenerator? idGenerator,
    Iterable<String> knownPatientIds = const [],
    Iterable<String> knownCaretakerIds = const [],
  }) : _clock = clock ?? DateTime.now,
       _idGenerator = idGenerator ?? _defaultIdGenerator {
    for (final id in knownPatientIds) {
      registerPatient(id);
    }
    for (final id in knownCaretakerIds) {
      registerCaretaker(id);
    }
  }

  final LinkServiceClock _clock;
  final LinkServiceIdGenerator _idGenerator;

  final Set<String> _patients = <String>{};
  final Set<String> _caretakers = <String>{};

  final List<LinkRequest> _linkRequests = <LinkRequest>[];
  final List<CaretakerRelationship> _relationships = <CaretakerRelationship>[];
  final List<UnlinkRequest> _unlinkRequests = <UnlinkRequest>[];

  int _sequence = 0;
  bool _disposed = false;

  static String _defaultIdGenerator(String prefix) {
    return '$prefix-${DateTime.now().microsecondsSinceEpoch}';
  }

  String _nextId(String prefix) {
    _sequence += 1;
    return _idGenerator('$prefix-$_sequence');
  }

  void _ensureNotDisposed() {
    assert(!_disposed);
    if (_disposed) {
      throw StateError('MockLinkService has been disposed.');
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Never _fail(LinkServiceErrorCode code, String message) {
    throw LinkServiceException(code, message);
  }

  void _requirePatient(String patientId) {
    if (!_patients.contains(patientId)) {
      _fail(
        LinkServiceErrorCode.unknownPatient,
        'Unknown patient account: $patientId',
      );
    }
  }

  void _requireCaretaker(String caretakerId) {
    if (!_caretakers.contains(caretakerId)) {
      _fail(
        LinkServiceErrorCode.unknownCaretaker,
        'Unknown caretaker account: $caretakerId',
      );
    }
  }

  LinkRequest _requireLinkRequest(String requestId) {
    for (final request in _linkRequests) {
      if (request.requestId == requestId) {
        return request;
      }
    }
    _fail(
      LinkServiceErrorCode.unknownRequest,
      'Unknown link request: $requestId',
    );
  }

  UnlinkRequest _requireUnlinkRequest(String requestId) {
    for (final request in _unlinkRequests) {
      if (request.requestId == requestId) {
        return request;
      }
    }
    _fail(
      LinkServiceErrorCode.unknownRequest,
      'Unknown unlink request: $requestId',
    );
  }

  CaretakerRelationship? _relationshipForPatient(String patientId) {
    for (final relationship in _relationships) {
      if (relationship.patientId == patientId) {
        return relationship;
      }
    }
    return null;
  }

  LinkRequest? _pendingLinkForPatient(String patientId) {
    for (final request in _linkRequests) {
      if (request.patientId == patientId &&
          request.status == LinkRequestStatus.pending) {
        return request;
      }
    }
    return null;
  }

  UnlinkRequest? _pendingUnlinkForLinkId(String linkId) {
    for (final request in _unlinkRequests) {
      if (request.linkId == linkId &&
          request.status == UnlinkRequestStatus.pending) {
        return request;
      }
    }
    return null;
  }

  List<T> _newestFirstCopy<T>(
    Iterable<T> source,
    DateTime Function(T item) createdAt,
  ) {
    final copy = List<T>.of(source);
    copy.sort((a, b) => createdAt(b).compareTo(createdAt(a)));
    return List<T>.unmodifiable(copy);
  }

  @override
  void registerPatient(String patientId) {
    _ensureNotDisposed();
    final id = patientId.trim();
    if (id.isEmpty) {
      _fail(
        LinkServiceErrorCode.unknownPatient,
        'Patient id must not be empty.',
      );
    }
    if (_caretakers.contains(id)) {
      _fail(
        LinkServiceErrorCode.unknownPatient,
        'Account $id is already registered as a caretaker.',
      );
    }
    _patients.add(id);
  }

  @override
  void registerCaretaker(String caretakerId) {
    _ensureNotDisposed();
    final id = caretakerId.trim();
    if (id.isEmpty) {
      _fail(
        LinkServiceErrorCode.unknownCaretaker,
        'Caretaker id must not be empty.',
      );
    }
    if (_patients.contains(id)) {
      _fail(
        LinkServiceErrorCode.unknownCaretaker,
        'Account $id is already registered as a patient.',
      );
    }
    _caretakers.add(id);
  }

  @override
  bool isKnownPatient(String patientId) => _patients.contains(patientId);

  @override
  bool isKnownCaretaker(String caretakerId) =>
      _caretakers.contains(caretakerId);

  @override
  LinkRequest sendLinkRequest({
    required String actorPatientId,
    required String caretakerId,
  }) {
    _ensureNotDisposed();
    _requirePatient(actorPatientId);
    _requireCaretaker(caretakerId);

    if (_pendingLinkForPatient(actorPatientId) != null ||
        _relationshipForPatient(actorPatientId) != null) {
      _fail(
        LinkServiceErrorCode.patientAlreadyPendingOrLinked,
        'Patient $actorPatientId already has a pending request or active '
        'caretaker relationship.',
      );
    }

    final request = LinkRequest(
      requestId: _nextId('link-req'),
      patientId: actorPatientId,
      caretakerId: caretakerId,
      status: LinkRequestStatus.pending,
      createdAt: _clock(),
    );
    _linkRequests.add(request);
    _notify();
    return request;
  }

  @override
  CaretakerRelationship acceptLinkRequest({
    required String actorCaretakerId,
    required String requestId,
  }) {
    _ensureNotDisposed();
    _requireCaretaker(actorCaretakerId);
    final request = _requireLinkRequest(requestId);

    if (request.caretakerId != actorCaretakerId) {
      _fail(
        LinkServiceErrorCode.actorMismatch,
        'Only the addressed caretaker may decide request $requestId.',
      );
    }

    if (request.status == LinkRequestStatus.accepted) {
      for (final relationship in _relationships) {
        if (relationship.sourceLinkRequestId == requestId) {
          return relationship;
        }
      }
      // Accepted in history but relationship later ended — still idempotent
      // for the request decision itself; recreate is not allowed.
      _fail(
        LinkServiceErrorCode.relationshipEnded,
        'Link request $requestId was accepted earlier and its relationship '
        'has ended.',
      );
    }

    if (request.status == LinkRequestStatus.rejected) {
      _fail(
        LinkServiceErrorCode.conflictingDecision,
        'Link request $requestId was already rejected.',
      );
    }

    // Guard against racing a second pending request if state was mutated
    // outside the normal path; patient must still be free.
    if (_relationshipForPatient(request.patientId) != null) {
      _fail(
        LinkServiceErrorCode.patientAlreadyPendingOrLinked,
        'Patient ${request.patientId} already has an active relationship.',
      );
    }

    final now = _clock();
    final index = _linkRequests.indexWhere(
      (item) => item.requestId == requestId,
    );
    final resolved = request.copyWith(
      status: LinkRequestStatus.accepted,
      resolvedAt: now,
    );
    _linkRequests[index] = resolved;

    final relationship = CaretakerRelationship(
      linkId: _nextId('link'),
      patientId: request.patientId,
      caretakerId: request.caretakerId,
      establishedAt: now,
      sourceLinkRequestId: requestId,
    );
    _relationships.add(relationship);
    _notify();
    return relationship;
  }

  @override
  LinkRequest rejectLinkRequest({
    required String actorCaretakerId,
    required String requestId,
  }) {
    _ensureNotDisposed();
    _requireCaretaker(actorCaretakerId);
    final request = _requireLinkRequest(requestId);

    if (request.caretakerId != actorCaretakerId) {
      _fail(
        LinkServiceErrorCode.actorMismatch,
        'Only the addressed caretaker may decide request $requestId.',
      );
    }

    if (request.status == LinkRequestStatus.rejected) {
      return request;
    }

    if (request.status == LinkRequestStatus.accepted) {
      _fail(
        LinkServiceErrorCode.conflictingDecision,
        'Link request $requestId was already accepted.',
      );
    }

    final index = _linkRequests.indexWhere(
      (item) => item.requestId == requestId,
    );
    final resolved = request.copyWith(
      status: LinkRequestStatus.rejected,
      resolvedAt: _clock(),
    );
    _linkRequests[index] = resolved;
    _notify();
    return resolved;
  }

  @override
  UnlinkRequest requestUnlink({required String actorPatientId}) {
    _ensureNotDisposed();
    _requirePatient(actorPatientId);

    final relationship = _relationshipForPatient(actorPatientId);
    if (relationship == null) {
      _fail(
        LinkServiceErrorCode.noActiveRelationship,
        'Patient $actorPatientId has no active caretaker relationship.',
      );
    }

    final existing = _pendingUnlinkForLinkId(relationship.linkId);
    if (existing != null) {
      // Duplicate unlink request while one is pending: return the pending one.
      return existing;
    }

    final request = UnlinkRequest(
      requestId: _nextId('unlink-req'),
      linkId: relationship.linkId,
      patientId: relationship.patientId,
      caretakerId: relationship.caretakerId,
      status: UnlinkRequestStatus.pending,
      createdAt: _clock(),
    );
    _unlinkRequests.add(request);
    _notify();
    return request;
  }

  @override
  UnlinkRequest approveUnlink({
    required String actorCaretakerId,
    required String requestId,
  }) {
    _ensureNotDisposed();
    _requireCaretaker(actorCaretakerId);
    final request = _requireUnlinkRequest(requestId);

    if (request.caretakerId != actorCaretakerId) {
      _fail(
        LinkServiceErrorCode.actorMismatch,
        'Only the linked caretaker may decide unlink request $requestId.',
      );
    }

    if (request.status == UnlinkRequestStatus.approved) {
      return request;
    }

    if (request.status == UnlinkRequestStatus.rejected) {
      _fail(
        LinkServiceErrorCode.conflictingDecision,
        'Unlink request $requestId was already rejected.',
      );
    }

    final now = _clock();
    final index = _unlinkRequests.indexWhere(
      (item) => item.requestId == requestId,
    );
    final resolved = request.copyWith(
      status: UnlinkRequestStatus.approved,
      resolvedAt: now,
    );
    _unlinkRequests[index] = resolved;
    _relationships.removeWhere((item) => item.linkId == request.linkId);
    _notify();
    return resolved;
  }

  @override
  UnlinkRequest rejectUnlink({
    required String actorCaretakerId,
    required String requestId,
  }) {
    _ensureNotDisposed();
    _requireCaretaker(actorCaretakerId);
    final request = _requireUnlinkRequest(requestId);

    if (request.caretakerId != actorCaretakerId) {
      _fail(
        LinkServiceErrorCode.actorMismatch,
        'Only the linked caretaker may decide unlink request $requestId.',
      );
    }

    if (request.status == UnlinkRequestStatus.rejected) {
      return request;
    }

    if (request.status == UnlinkRequestStatus.approved) {
      _fail(
        LinkServiceErrorCode.conflictingDecision,
        'Unlink request $requestId was already approved.',
      );
    }

    final index = _unlinkRequests.indexWhere(
      (item) => item.requestId == requestId,
    );
    final resolved = request.copyWith(
      status: UnlinkRequestStatus.rejected,
      resolvedAt: _clock(),
    );
    _unlinkRequests[index] = resolved;
    _notify();
    return resolved;
  }

  @override
  CaretakerRelationship? activeRelationshipForPatient(String patientId) {
    return _relationshipForPatient(patientId);
  }

  @override
  List<CaretakerRelationship> activeRelationshipsForCaretaker(
    String caretakerId,
  ) {
    return List<CaretakerRelationship>.unmodifiable(
      _relationships.where((item) => item.caretakerId == caretakerId),
    );
  }

  @override
  UnlinkRequest? pendingUnlinkForLink(String linkId) {
    return _pendingUnlinkForLinkId(linkId);
  }

  @override
  UnlinkRequest? pendingUnlinkForPatient(String patientId) {
    final relationship = _relationshipForPatient(patientId);
    if (relationship == null) {
      return null;
    }
    return _pendingUnlinkForLinkId(relationship.linkId);
  }

  @override
  LinkRequest? pendingLinkRequestForPatient(String patientId) {
    return _pendingLinkForPatient(patientId);
  }

  @override
  List<LinkRequest> linkRequestsForCaretaker(String caretakerId) {
    return _newestFirstCopy(
      _linkRequests.where((item) => item.caretakerId == caretakerId),
      (item) => item.createdAt,
    );
  }

  @override
  List<UnlinkRequest> unlinkRequestsForCaretaker(String caretakerId) {
    return _newestFirstCopy(
      _unlinkRequests.where((item) => item.caretakerId == caretakerId),
      (item) => item.createdAt,
    );
  }

  @override
  List<LinkRequest> linkRequestHistoryForPatient(String patientId) {
    return _newestFirstCopy(
      _linkRequests.where((item) => item.patientId == patientId),
      (item) => item.createdAt,
    );
  }

  @override
  List<UnlinkRequest> unlinkRequestHistoryForPatient(String patientId) {
    return _newestFirstCopy(
      _unlinkRequests.where((item) => item.patientId == patientId),
      (item) => item.createdAt,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
