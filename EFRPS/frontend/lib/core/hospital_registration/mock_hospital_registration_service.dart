import 'package:flutter/foundation.dart';

import 'hospital_registration_models.dart';
import 'hospital_registration_service.dart';

/// In-memory [HospitalRegistrationService] for local demos and tests.
///
/// Starts empty aside from caller-registered administrators. Does not seed
/// independent sample fixtures (for example `HREQ-DEMO-001`). Not a global
/// singleton — create and own one instance per scope.
///
/// The report (FR-01 / FR-03, UC-01, Figure 4.14) does not specify permanent
/// email uniqueness or resubmission rejection policies. This mock therefore
/// does not invent those rules: distinct submission operation IDs may create
/// distinct pending requests even when emails match.
class MockHospitalRegistrationService extends ChangeNotifier
    implements HospitalRegistrationService {
  MockHospitalRegistrationService({
    HospitalRegistrationServiceClock? clock,
    HospitalRegistrationServiceIdGenerator? idGenerator,
    Iterable<String> knownAdminIds = const [],
  }) : _clock = clock ?? DateTime.now,
       _idGenerator = idGenerator ?? _defaultIdGenerator {
    for (final adminId in knownAdminIds) {
      registerAdmin(adminId);
    }
  }

  final HospitalRegistrationServiceClock _clock;
  final HospitalRegistrationServiceIdGenerator _idGenerator;

  final Set<String> _admins = <String>{};
  final Map<String, HospitalRegistrationRequest> _requests =
      <String, HospitalRegistrationRequest>{};

  /// submissionOperationId → requestId
  final Map<String, String> _submissionOperations = <String, String>{};

  /// decisionOperationId → requestId
  final Map<String, String> _decisionOperations = <String, String>{};

  /// Insertion order for newest-first listing.
  final List<String> _requestOrder = <String>[];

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
      throw StateError('MockHospitalRegistrationService has been disposed.');
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Never _fail(HospitalRegistrationServiceErrorCode code, String message) {
    throw HospitalRegistrationServiceException(code, message);
  }

  String _requireOperationId(String operationId) {
    final id = operationId.trim();
    if (id.isEmpty) {
      _fail(
        HospitalRegistrationServiceErrorCode.validationFailed,
        'Operation id is required.',
      );
    }
    return id;
  }

  void _requireAdmin(String actorAdminId) {
    final id = actorAdminId.trim();
    if (id.isEmpty || !_admins.contains(id)) {
      _fail(
        HospitalRegistrationServiceErrorCode.unknownAdmin,
        'Unknown administrator account: $actorAdminId',
      );
    }
  }

  HospitalRegistrationRequest _requireRequest(String requestId) {
    final request = _requests[requestId];
    if (request == null) {
      _fail(
        HospitalRegistrationServiceErrorCode.unknownRequest,
        'Unknown registration request: $requestId',
      );
    }
    return request;
  }

  String? _normalizeNote(String? note) {
    if (note == null) {
      return null;
    }
    final trimmed = note.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  HospitalRegistrationDetails _validatedDetails({
    required String hospitalName,
    required String officialEmail,
    required String contactNumber,
    required String address,
  }) {
    final nameError = HospitalRegistrationFieldValidation.hospitalName(
      hospitalName,
    );
    if (nameError != null) {
      _fail(HospitalRegistrationServiceErrorCode.validationFailed, nameError);
    }
    final emailError = HospitalRegistrationFieldValidation.officialEmail(
      officialEmail,
    );
    if (emailError != null) {
      _fail(HospitalRegistrationServiceErrorCode.validationFailed, emailError);
    }
    final contactError = HospitalRegistrationFieldValidation.contactNumber(
      contactNumber,
    );
    if (contactError != null) {
      _fail(
        HospitalRegistrationServiceErrorCode.validationFailed,
        contactError,
      );
    }
    final addressError = HospitalRegistrationFieldValidation.address(address);
    if (addressError != null) {
      _fail(
        HospitalRegistrationServiceErrorCode.validationFailed,
        addressError,
      );
    }

    return HospitalRegistrationDetails(
      hospitalName: hospitalName.trim(),
      officialEmail: officialEmail.trim(),
      contactNumber: contactNumber.trim(),
      address: address.trim(),
    );
  }

  HospitalRegistrationRequest _snapshot(HospitalRegistrationRequest request) {
    return HospitalRegistrationRequest(
      requestId: request.requestId,
      submissionOperationId: request.submissionOperationId,
      details: request.details,
      submittedAt: request.submittedAt,
      status: request.status,
      decision: request.decision,
    );
  }

  bool _sameDecisionPayload({
    required HospitalRegistrationDecision existing,
    required HospitalRegistrationStatus status,
    required String actorAdminId,
    required String? reviewNote,
  }) {
    return existing.status == status &&
        existing.actorAdminId == actorAdminId &&
        existing.reviewNote == reviewNote;
  }

  HospitalRegistrationRequest _decide({
    required String actorAdminId,
    required String requestId,
    required String operationId,
    required HospitalRegistrationStatus status,
    String? reviewNote,
  }) {
    _ensureNotDisposed();
    assert(
      status == HospitalRegistrationStatus.approved ||
          status == HospitalRegistrationStatus.rejected,
    );

    final adminId = actorAdminId.trim();
    _requireAdmin(adminId);
    final opId = _requireOperationId(operationId);
    final note = _normalizeNote(reviewNote);
    final current = _requireRequest(requestId);

    final existingOpRequestId = _decisionOperations[opId];
    if (existingOpRequestId != null) {
      final existingRequest = _requireRequest(existingOpRequestId);
      final existingDecision = existingRequest.decision;
      if (existingDecision == null) {
        _fail(
          HospitalRegistrationServiceErrorCode.conflictingOperation,
          'Operation id $opId is already associated with an unresolved request.',
        );
      }
      if (existingOpRequestId != requestId ||
          !_sameDecisionPayload(
            existing: existingDecision,
            status: status,
            actorAdminId: adminId,
            reviewNote: note,
          )) {
        _fail(
          HospitalRegistrationServiceErrorCode.conflictingOperation,
          'Operation id $opId was already used with a different decision payload.',
        );
      }
      // Identical decision retry — preserve original result, actor, time, note.
      return _snapshot(existingRequest);
    }

    if (current.decision != null) {
      if (_sameDecisionPayload(
        existing: current.decision!,
        status: status,
        actorAdminId: adminId,
        reviewNote: note,
      )) {
        // Repeated identical decision without a stored operation alias —
        // preserve originals and remember this operation id.
        _decisionOperations[opId] = current.requestId;
        return _snapshot(current);
      }
      _fail(
        HospitalRegistrationServiceErrorCode.conflictingDecision,
        'Registration request $requestId is already ${current.status.name}.',
      );
    }

    final decision = HospitalRegistrationDecision(
      operationId: opId,
      status: status,
      actorAdminId: adminId,
      decidedAt: _clock(),
      reviewNote: note,
    );
    final updated = HospitalRegistrationRequest(
      requestId: current.requestId,
      submissionOperationId: current.submissionOperationId,
      details: current.details,
      submittedAt: current.submittedAt,
      status: status,
      decision: decision,
    );
    _requests[requestId] = updated;
    _decisionOperations[opId] = requestId;
    _notify();
    return _snapshot(updated);
  }

  @override
  void registerAdmin(String adminId) {
    _ensureNotDisposed();
    final id = adminId.trim();
    if (id.isEmpty) {
      _fail(
        HospitalRegistrationServiceErrorCode.validationFailed,
        'Administrator id is required.',
      );
    }
    _admins.add(id);
    _notify();
  }

  @override
  bool isKnownAdmin(String adminId) {
    _ensureNotDisposed();
    return _admins.contains(adminId.trim());
  }

  @override
  HospitalRegistrationRequest submitRegistrationRequest({
    required String operationId,
    required String hospitalName,
    required String officialEmail,
    required String contactNumber,
    required String address,
  }) {
    _ensureNotDisposed();
    final opId = _requireOperationId(operationId);
    final details = _validatedDetails(
      hospitalName: hospitalName,
      officialEmail: officialEmail,
      contactNumber: contactNumber,
      address: address,
    );

    final existingRequestId = _submissionOperations[opId];
    if (existingRequestId != null) {
      final existing = _requireRequest(existingRequestId);
      if (existing.details != details) {
        _fail(
          HospitalRegistrationServiceErrorCode.conflictingOperation,
          'Operation id $opId was already used with different submitted details.',
        );
      }
      return _snapshot(existing);
    }

    final request = HospitalRegistrationRequest(
      requestId: _nextId('hreq'),
      submissionOperationId: opId,
      details: details,
      submittedAt: _clock(),
      status: HospitalRegistrationStatus.pending,
    );
    _requests[request.requestId] = request;
    _submissionOperations[opId] = request.requestId;
    _requestOrder.add(request.requestId);
    _notify();
    return _snapshot(request);
  }

  @override
  List<HospitalRegistrationRequest> requestsForAdmin({
    required String actorAdminId,
    HospitalRegistrationStatus? status,
  }) {
    _ensureNotDisposed();
    _requireAdmin(actorAdminId);
    final matches = <HospitalRegistrationRequest>[];
    for (var i = _requestOrder.length - 1; i >= 0; i--) {
      final request = _requests[_requestOrder[i]]!;
      if (status == null || request.status == status) {
        matches.add(_snapshot(request));
      }
    }
    return List<HospitalRegistrationRequest>.unmodifiable(matches);
  }

  @override
  HospitalRegistrationRequest requestDetails({
    required String actorAdminId,
    required String requestId,
  }) {
    _ensureNotDisposed();
    _requireAdmin(actorAdminId);
    return _snapshot(_requireRequest(requestId));
  }

  @override
  HospitalRegistrationRequest approveRequest({
    required String actorAdminId,
    required String requestId,
    required String operationId,
    String? reviewNote,
  }) {
    return _decide(
      actorAdminId: actorAdminId,
      requestId: requestId,
      operationId: operationId,
      status: HospitalRegistrationStatus.approved,
      reviewNote: reviewNote,
    );
  }

  @override
  HospitalRegistrationRequest rejectRequest({
    required String actorAdminId,
    required String requestId,
    required String operationId,
    String? reviewNote,
  }) {
    return _decide(
      actorAdminId: actorAdminId,
      requestId: requestId,
      operationId: operationId,
      status: HospitalRegistrationStatus.rejected,
      reviewNote: reviewNote,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
