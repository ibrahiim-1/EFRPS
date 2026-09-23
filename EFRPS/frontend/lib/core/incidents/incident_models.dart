import '../../features/hospital/data/hospital_response_status.dart';

/// Clock and ID hooks for deterministic incident-service tests.
typedef IncidentServiceClock = DateTime Function();
typedef IncidentServiceIdGenerator = String Function(String prefix);

/// Frozen emergency-decision reasons that may be assigned to a hospital.
///
/// Codes match the Python fall-event contract. Dismissed possible falls are
/// not hospital assignments and are not represented here.
enum EmergencyIncidentReason {
  userRequested('EMERGENCY_USER_REQUESTED'),
  noResponse('EMERGENCY_NO_RESPONSE');

  const EmergencyIncidentReason(this.code);

  /// Runtime status code (not a hospital response label).
  final String code;

  static EmergencyIncidentReason fromCode(String code) {
    for (final value in EmergencyIncidentReason.values) {
      if (value.code == code) {
        return value;
      }
    }
    throw ArgumentError('Unsupported emergency reason code: $code');
  }
}

/// Notification delivery evidence for an incident (FR-27).
///
/// Remains [unknown] / not recorded unless evidence is supplied explicitly.
/// Acknowledgement and response updates must not invent delivery success.
enum NotificationDeliveryState {
  /// No delivery evidence has been supplied for this demo record.
  unknown,

  /// A submission was recorded; confirmation is still unavailable.
  submittedUnconfirmed,

  /// An explicit failure result was recorded.
  submissionFailed,
}

/// Immutable notification delivery snapshot.
class NotificationDeliveryInfo {
  const NotificationDeliveryInfo({
    required this.state,
    this.recordedAt,
    this.detail,
  });

  final NotificationDeliveryState state;

  /// Optional time associated with the recorded delivery evidence.
  final DateTime? recordedAt;

  /// Optional non-assertive detail (must not claim assistance succeeded).
  final String? detail;

  static const NotificationDeliveryInfo notRecorded = NotificationDeliveryInfo(
    state: NotificationDeliveryState.unknown,
  );
}

/// Hospital staff acknowledgement that an assigned incident was received.
///
/// Does not record dispatch, treatment, or notification delivery (FR-26/27).
class HospitalAcknowledgement {
  const HospitalAcknowledgement({
    required this.actorAccountId,
    required this.hospitalId,
    required this.recordedAt,
  });

  final String actorAccountId;
  final String hospitalId;
  final DateTime recordedAt;
}

/// One append-only hospital response-history entry (FR-26).
class HospitalResponseHistoryEntry {
  const HospitalResponseHistoryEntry({
    required this.entryId,
    required this.operationId,
    required this.incidentId,
    required this.hospitalId,
    required this.actorAccountId,
    required this.status,
    required this.recordedAt,
    this.note,
  });

  final String entryId;

  /// Client-supplied operation/request id used for retry deduplication.
  final String operationId;

  final String incidentId;
  final String hospitalId;
  final String actorAccountId;

  /// Reuses [HospitalResponseStatus] labels — not Python fall-event states.
  final HospitalResponseStatus status;

  final DateTime recordedAt;
  final String? note;
}

/// Immutable emergency incident assigned to one hospital for response work.
class EmergencyIncident {
  const EmergencyIncident({
    required this.incidentId,
    required this.patientId,
    required this.patientDisplayName,
    required this.emergencyReason,
    required this.assignedHospitalId,
    required this.recordedAt,
    required this.delivery,
    required this.responseHistory,
    this.acknowledgement,
  });

  final String incidentId;
  final String patientId;
  final String patientDisplayName;
  final EmergencyIncidentReason emergencyReason;
  final String assignedHospitalId;

  /// Recorded incident/event time (synthetic for demo seeds).
  final DateTime recordedAt;

  final NotificationDeliveryInfo delivery;
  final HospitalAcknowledgement? acknowledgement;
  final List<HospitalResponseHistoryEntry> responseHistory;

  EmergencyIncident copyWith({
    NotificationDeliveryInfo? delivery,
    HospitalAcknowledgement? acknowledgement,
    bool clearAcknowledgement = false,
    List<HospitalResponseHistoryEntry>? responseHistory,
  }) {
    return EmergencyIncident(
      incidentId: incidentId,
      patientId: patientId,
      patientDisplayName: patientDisplayName,
      emergencyReason: emergencyReason,
      assignedHospitalId: assignedHospitalId,
      recordedAt: recordedAt,
      delivery: delivery ?? this.delivery,
      acknowledgement: clearAcknowledgement
          ? null
          : (acknowledgement ?? this.acknowledgement),
      responseHistory: responseHistory ?? this.responseHistory,
    );
  }
}

/// Registered fictional hospital account for the mock incident demo.
class HospitalAccount {
  const HospitalAccount({
    required this.hospitalId,
    required this.displayName,
    required this.isApproved,
  });

  final String hospitalId;
  final String displayName;

  /// Only approved hospital accounts may inspect or mutate assigned incidents.
  final bool isApproved;
}

/// Typed failure from [IncidentService] mutations and scoped reads.
enum IncidentServiceErrorCode {
  unknownHospital,
  hospitalNotApproved,
  unknownIncident,
  notAssignedToHospital,
  unknownActor,
  conflictingOperation,
  validationFailed,
}

class IncidentServiceException implements Exception {
  const IncidentServiceException(this.code, this.message);

  final IncidentServiceErrorCode code;
  final String message;

  @override
  String toString() => 'IncidentServiceException($code): $message';
}
