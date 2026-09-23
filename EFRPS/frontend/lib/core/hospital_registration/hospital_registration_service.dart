import 'package:flutter/foundation.dart';

import 'hospital_registration_models.dart';

/// Shared hospital-registration request workflow (FR-01 / FR-03, Figure 4.14).
///
/// Registration approval is separate from authentication, credential
/// provisioning, [IncidentService] hospital accounts, and hospital response
/// status. Actor checks are mock business rules, not production auth.
abstract class HospitalRegistrationService implements Listenable {
  /// Registers a known fictional administrator for later actor checks.
  ///
  /// There is no public Admin registration flow. Unknown admins cannot list,
  /// inspect, or decide requests.
  void registerAdmin(String adminId);

  /// Whether [adminId] is a registered fictional administrator.
  bool isKnownAdmin(String adminId);

  /// Submits a hospital registration request for administrator review.
  ///
  /// [operationId] deduplicates retries: an identical reuse returns the
  /// original request; reuse with different submitted details is rejected.
  ///
  /// Does not create credentials, send email, verify authenticity, or alter
  /// incident-service hospital accounts.
  HospitalRegistrationRequest submitRegistrationRequest({
    required String operationId,
    required String hospitalName,
    required String officialEmail,
    required String contactNumber,
    required String address,
  });

  /// Registration requests visible to [actorAdminId], optionally filtered.
  ///
  /// Newest submissions first. Returns an immutable list.
  List<HospitalRegistrationRequest> requestsForAdmin({
    required String actorAdminId,
    HospitalRegistrationStatus? status,
  });

  /// Full request details when [actorAdminId] is a known administrator.
  HospitalRegistrationRequest requestDetails({
    required String actorAdminId,
    required String requestId,
  });

  /// Approves [requestId]. Records the deciding admin, time, and optional note.
  ///
  /// [operationId] deduplicates retries. A repeated identical decision
  /// preserves the original result, actor, time, and note. An opposite
  /// decision or conflicting retry is rejected.
  ///
  /// Changes registration-request state only — does not provision accounts or
  /// assign incidents.
  HospitalRegistrationRequest approveRequest({
    required String actorAdminId,
    required String requestId,
    required String operationId,
    String? reviewNote,
  });

  /// Rejects [requestId]. Same idempotency and conflict rules as approval.
  HospitalRegistrationRequest rejectRequest({
    required String actorAdminId,
    required String requestId,
    required String operationId,
    String? reviewNote,
  });

  /// Releases listeners held by this service.
  void dispose();
}
