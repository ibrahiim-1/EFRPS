/// Fictional hospital emergency incident for the development preview.
///
/// Independent local mock scenario only. Opening this sample must not populate
/// the empty hospital dashboard assigned-incidents list.
///
/// [emergencyReasonCode] uses frozen runtime terminology and must stay
/// separate from notification delivery and hospital acknowledgement state.
class SampleEmergencyIncident {
  const SampleEmergencyIncident({
    required this.incidentId,
    required this.patientId,
    required this.patientDisplayName,
    required this.emergencyReasonCode,
  });

  /// Stable mock incident identifier shown in the preview.
  final String incidentId;

  /// Stable mock patient identifier (not shown as a live record).
  final String patientId;

  final String patientDisplayName;

  /// Frozen runtime emergency reason (e.g. EMERGENCY_USER_REQUESTED).
  final String emergencyReasonCode;
}

/// Single fictional incident used by the hospital emergency-details preview.
const SampleEmergencyIncident kSampleEmergencyIncident =
    SampleEmergencyIncident(
      incidentId: 'DEMO-001',
      patientId: 'sample-patient-hospital-01',
      patientDisplayName: 'Example Patient',
      emergencyReasonCode: 'EMERGENCY_USER_REQUESTED',
    );
