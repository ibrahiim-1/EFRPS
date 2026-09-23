import 'package:flutter/foundation.dart';

import '../../features/hospital/data/hospital_response_status.dart';
import 'incident_models.dart';
import 'incident_service.dart';

/// In-memory [IncidentService] for local demos and tests.
///
/// Starts empty aside from caller-registered hospitals and explicitly seeded
/// assignments. Not a global singleton — create and own one instance per scope.
class MockIncidentService extends ChangeNotifier implements IncidentService {
  MockIncidentService({
    IncidentServiceClock? clock,
    IncidentServiceIdGenerator? idGenerator,
    Iterable<HospitalAccount> hospitals = const [],
    Iterable<EmergencyIncident> seededIncidents = const [],
  }) : _clock = clock ?? DateTime.now,
       _idGenerator = idGenerator ?? _defaultIdGenerator {
    for (final hospital in hospitals) {
      registerHospital(hospital);
    }
    for (final incident in seededIncidents) {
      seedAssignedIncident(incident);
    }
  }

  final IncidentServiceClock _clock;
  final IncidentServiceIdGenerator _idGenerator;

  final Map<String, HospitalAccount> _hospitals = <String, HospitalAccount>{};
  final Map<String, EmergencyIncident> _incidents =
      <String, EmergencyIncident>{};

  /// operationId → history entry (global within this service instance).
  final Map<String, HospitalResponseHistoryEntry> _operations =
      <String, HospitalResponseHistoryEntry>{};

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
      throw StateError('MockIncidentService has been disposed.');
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Never _fail(IncidentServiceErrorCode code, String message) {
    throw IncidentServiceException(code, message);
  }

  HospitalAccount _requireHospital(String hospitalId) {
    final hospital = _hospitals[hospitalId];
    if (hospital == null) {
      _fail(
        IncidentServiceErrorCode.unknownHospital,
        'Unknown hospital account: $hospitalId',
      );
    }
    return hospital;
  }

  HospitalAccount _requireApprovedHospital(String hospitalId) {
    final hospital = _requireHospital(hospitalId);
    if (!hospital.isApproved) {
      _fail(
        IncidentServiceErrorCode.hospitalNotApproved,
        'Hospital account is not approved: $hospitalId',
      );
    }
    return hospital;
  }

  EmergencyIncident _requireIncident(String incidentId) {
    final incident = _incidents[incidentId];
    if (incident == null) {
      _fail(
        IncidentServiceErrorCode.unknownIncident,
        'Unknown incident: $incidentId',
      );
    }
    return incident;
  }

  EmergencyIncident _requireAssignedIncident({
    required String actorHospitalId,
    required String incidentId,
  }) {
    _requireApprovedHospital(actorHospitalId);
    final incident = _requireIncident(incidentId);
    if (incident.assignedHospitalId != actorHospitalId) {
      _fail(
        IncidentServiceErrorCode.notAssignedToHospital,
        'Incident $incidentId is not assigned to hospital $actorHospitalId',
      );
    }
    return incident;
  }

  void _requireActorAccountId(String actorAccountId) {
    final actor = actorAccountId.trim();
    if (actor.isEmpty) {
      _fail(
        IncidentServiceErrorCode.unknownActor,
        'Actor account id is required.',
      );
    }
  }

  String _requireOperationId(String operationId) {
    final id = operationId.trim();
    if (id.isEmpty) {
      _fail(
        IncidentServiceErrorCode.validationFailed,
        'Operation id is required.',
      );
    }
    return id;
  }

  String? _normalizeNote(String? note) {
    if (note == null) {
      return null;
    }
    final trimmed = note.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  EmergencyIncident _snapshot(EmergencyIncident incident) {
    return EmergencyIncident(
      incidentId: incident.incidentId,
      patientId: incident.patientId,
      patientDisplayName: incident.patientDisplayName,
      emergencyReason: incident.emergencyReason,
      assignedHospitalId: incident.assignedHospitalId,
      recordedAt: incident.recordedAt,
      delivery: incident.delivery,
      acknowledgement: incident.acknowledgement,
      responseHistory: List<HospitalResponseHistoryEntry>.unmodifiable(
        List<HospitalResponseHistoryEntry>.from(incident.responseHistory),
      ),
    );
  }

  @override
  void registerHospital(HospitalAccount account) {
    _ensureNotDisposed();
    _hospitals[account.hospitalId] = account;
    _notify();
  }

  @override
  bool isKnownHospital(String hospitalId) {
    _ensureNotDisposed();
    return _hospitals.containsKey(hospitalId);
  }

  @override
  EmergencyIncident seedAssignedIncident(EmergencyIncident incident) {
    _ensureNotDisposed();
    _requireHospital(incident.assignedHospitalId);
    final stored = _snapshot(incident);
    _incidents[incident.incidentId] = stored;
    for (final entry in stored.responseHistory) {
      _operations[entry.operationId] = entry;
    }
    _notify();
    return _snapshot(stored);
  }

  @override
  List<EmergencyIncident> incidentsForHospital({
    required String actorHospitalId,
  }) {
    _ensureNotDisposed();
    _requireApprovedHospital(actorHospitalId);
    final matches = _incidents.values
        .where((incident) => incident.assignedHospitalId == actorHospitalId)
        .map(_snapshot)
        .toList(growable: false);
    // Newest first by last response/ack time when available; otherwise stable
    // insertion order reversed via incident id map iteration is not ordered.
    // Prefer acknowledgement/response timestamps when present.
    final sorted = List<EmergencyIncident>.from(matches)
      ..sort((a, b) {
        final aTime = _activityTime(a);
        final bTime = _activityTime(b);
        return bTime.compareTo(aTime);
      });
    return List<EmergencyIncident>.unmodifiable(sorted);
  }

  DateTime _activityTime(EmergencyIncident incident) {
    DateTime latest = incident.recordedAt;
    final ack = incident.acknowledgement;
    if (ack != null && ack.recordedAt.isAfter(latest)) {
      latest = ack.recordedAt;
    }
    for (final entry in incident.responseHistory) {
      if (entry.recordedAt.isAfter(latest)) {
        latest = entry.recordedAt;
      }
    }
    final deliveryAt = incident.delivery.recordedAt;
    if (deliveryAt != null && deliveryAt.isAfter(latest)) {
      latest = deliveryAt;
    }
    return latest;
  }

  @override
  EmergencyIncident incidentDetails({
    required String actorHospitalId,
    required String incidentId,
  }) {
    _ensureNotDisposed();
    return _snapshot(
      _requireAssignedIncident(
        actorHospitalId: actorHospitalId,
        incidentId: incidentId,
      ),
    );
  }

  @override
  HospitalAcknowledgement acknowledgeIncident({
    required String actorHospitalId,
    required String actorAccountId,
    required String incidentId,
  }) {
    _ensureNotDisposed();
    _requireActorAccountId(actorAccountId);
    final incident = _requireAssignedIncident(
      actorHospitalId: actorHospitalId,
      incidentId: incidentId,
    );

    final existing = incident.acknowledgement;
    if (existing != null) {
      return existing;
    }

    final acknowledgement = HospitalAcknowledgement(
      actorAccountId: actorAccountId.trim(),
      hospitalId: actorHospitalId,
      recordedAt: _clock(),
    );
    _incidents[incidentId] = incident.copyWith(
      acknowledgement: acknowledgement,
      responseHistory: List<HospitalResponseHistoryEntry>.unmodifiable(
        incident.responseHistory,
      ),
    );
    _notify();
    return acknowledgement;
  }

  bool _sameResponsePayload({
    required HospitalResponseHistoryEntry existing,
    required String actorHospitalId,
    required String actorAccountId,
    required String incidentId,
    required HospitalResponseStatus status,
    required String? note,
  }) {
    return existing.hospitalId == actorHospitalId &&
        existing.actorAccountId == actorAccountId.trim() &&
        existing.incidentId == incidentId &&
        existing.status == status &&
        existing.note == note;
  }

  @override
  HospitalResponseHistoryEntry addResponseUpdate({
    required String actorHospitalId,
    required String actorAccountId,
    required String incidentId,
    required HospitalResponseStatus status,
    required String operationId,
    String? note,
  }) {
    _ensureNotDisposed();
    _requireActorAccountId(actorAccountId);
    final opId = _requireOperationId(operationId);
    final normalizedNote = _normalizeNote(note);

    _requireAssignedIncident(
      actorHospitalId: actorHospitalId,
      incidentId: incidentId,
    );

    final existingOp = _operations[opId];
    if (existingOp != null) {
      if (_sameResponsePayload(
        existing: existingOp,
        actorHospitalId: actorHospitalId,
        actorAccountId: actorAccountId,
        incidentId: incidentId,
        status: status,
        note: normalizedNote,
      )) {
        // Retry of an identical submission — also refresh acknowledgement
        // semantics when status is Acknowledged, without changing originals.
        if (status == HospitalResponseStatus.acknowledged) {
          acknowledgeIncident(
            actorHospitalId: actorHospitalId,
            actorAccountId: actorAccountId,
            incidentId: incidentId,
          );
        }
        return existingOp;
      }
      _fail(
        IncidentServiceErrorCode.conflictingOperation,
        'Operation id $opId was already used with a different response payload.',
      );
    }

    // "Acknowledged" response option shares the acknowledgement operation.
    if (status == HospitalResponseStatus.acknowledged) {
      acknowledgeIncident(
        actorHospitalId: actorHospitalId,
        actorAccountId: actorAccountId,
        incidentId: incidentId,
      );
    }

    // Re-read after possible acknowledgement mutation.
    final current = _requireIncident(incidentId);
    final entry = HospitalResponseHistoryEntry(
      entryId: _nextId('response'),
      operationId: opId,
      incidentId: incidentId,
      hospitalId: actorHospitalId,
      actorAccountId: actorAccountId.trim(),
      status: status,
      recordedAt: _clock(),
      note: normalizedNote,
    );

    final history = List<HospitalResponseHistoryEntry>.from(
      current.responseHistory,
    )..add(entry);

    _incidents[incidentId] = current.copyWith(
      responseHistory: List<HospitalResponseHistoryEntry>.unmodifiable(history),
    );
    _operations[opId] = entry;
    _notify();
    return entry;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
