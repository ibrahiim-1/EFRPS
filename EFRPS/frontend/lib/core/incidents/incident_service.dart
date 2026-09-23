import 'package:flutter/foundation.dart';

import '../../features/hospital/data/hospital_response_status.dart';
import 'incident_models.dart';

/// Shared hospital emergency-incident workflow operations (FR-26 / FR-27).
///
/// Separate from patient fall-confirmation demos and from caretaker linking.
/// Actor checks are mock business rules, not production authentication.
abstract class IncidentService implements Listenable {
  /// Registers or replaces a fictional hospital account.
  void registerHospital(HospitalAccount account);

  /// Whether [hospitalId] is a registered hospital account.
  bool isKnownHospital(String hospitalId);

  /// Seeds an already-assigned incident. Does not perform nearest-hospital
  /// selection or notification delivery.
  EmergencyIncident seedAssignedIncident(EmergencyIncident incident);

  /// Incidents currently assigned to [actorHospitalId], newest first.
  ///
  /// Requires an approved hospital actor. Returns an immutable list.
  List<EmergencyIncident> incidentsForHospital({
    required String actorHospitalId,
  });

  /// Full incident details when [actorHospitalId] is approved and assigned.
  EmergencyIncident incidentDetails({
    required String actorHospitalId,
    required String incidentId,
  });

  /// Records that authorised hospital staff received [incidentId] for review.
  ///
  /// Idempotent: a repeated acknowledgement keeps the original actor and time.
  /// Does not claim delivery success, dispatch, or change the emergency reason.
  HospitalAcknowledgement acknowledgeIncident({
    required String actorHospitalId,
    required String actorAccountId,
    required String incidentId,
  });

  /// Appends a response-history entry for [incidentId].
  ///
  /// When [status] is [HospitalResponseStatus.acknowledged], this also performs
  /// the same acknowledgement operation (idempotent original actor/time).
  ///
  /// [operationId] deduplicates retries: identical reuse returns the existing
  /// entry; conflicting reuse is rejected. History is append-only.
  ///
  /// Does not invent notification delivery, alter the emergency reason, or
  /// claim that an ambulance was actually dispatched.
  HospitalResponseHistoryEntry addResponseUpdate({
    required String actorHospitalId,
    required String actorAccountId,
    required String incidentId,
    required HospitalResponseStatus status,
    required String operationId,
    String? note,
  });

  /// Releases listeners held by this service.
  void dispose();
}
