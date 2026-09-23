import 'incident_models.dart';

/// Fictional approved hospital for the shared in-memory incident demo.
///
/// Separate from the independent `DEMO-001` / Example Patient presentation
/// fixture under `features/hospital/data`.
const HospitalAccount kDemoIncidentHospital = HospitalAccount(
  hospitalId: 'demo-hospital-riverside',
  displayName: 'Riverside Care Hospital',
  isApproved: true,
);

/// Staff actor id used by the hospital development preview (account id only).
const String kDemoIncidentStaffAccountId = 'demo-hospital-staff-riverside';

/// Synthetic help-requested incident assigned to [kDemoIncidentHospital].
final EmergencyIncident kDemoIncidentHelpRequested = EmergencyIncident(
  incidentId: 'DEMO-HOSP-101',
  patientId: 'demo-incident-patient-amina',
  patientDisplayName: 'Amina Shah',
  emergencyReason: EmergencyIncidentReason.userRequested,
  assignedHospitalId: kDemoIncidentHospital.hospitalId,
  recordedAt: DateTime.utc(2026, 9, 22, 9, 15),
  delivery: NotificationDeliveryInfo.notRecorded,
  responseHistory: const [],
);

/// Synthetic no-response incident assigned to [kDemoIncidentHospital].
final EmergencyIncident kDemoIncidentNoResponse = EmergencyIncident(
  incidentId: 'DEMO-HOSP-102',
  patientId: 'demo-incident-patient-omar',
  patientDisplayName: 'Omar Farid',
  emergencyReason: EmergencyIncidentReason.noResponse,
  assignedHospitalId: kDemoIncidentHospital.hospitalId,
  recordedAt: DateTime.utc(2026, 9, 22, 10, 40),
  delivery: NotificationDeliveryInfo.notRecorded,
  responseHistory: const [],
);

/// Explicitly seeded demo incidents (synthetic provenance only).
List<EmergencyIncident> get kDemoSeededIncidents => [
  kDemoIncidentHelpRequested,
  kDemoIncidentNoResponse,
];
