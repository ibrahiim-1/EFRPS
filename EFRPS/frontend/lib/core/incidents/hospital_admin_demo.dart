import 'package:flutter/foundation.dart';

import '../hospital_registration/hospital_registration_models.dart';
import '../hospital_registration/hospital_registration_service.dart';
import 'demo_hospital_incidents.dart';
import 'incident_models.dart';
import 'incident_service.dart';

const kAdminDemoIncidentId = 'DEMO-HOSP-201';

/// Connects the local registration and incident previews for one scenario.
class HospitalAdminDemo extends ChangeNotifier {
  HospitalAdminDemo({
    required HospitalRegistrationService registrations,
    required IncidentService incidents,
  }) : _registrations = registrations,
       _incidents = incidents;

  final HospitalRegistrationService _registrations;
  final IncidentService _incidents;
  HospitalAccount? _assignedHospital;
  String? _assignedRequestId;
  HospitalAccount _selectedHospital = kDemoIncidentHospital;

  HospitalAccount get selectedHospital => _selectedHospital;
  HospitalAccount? get assignedHospital => _assignedHospital;
  String? get assignedRequestId => _assignedRequestId;

  String get selectedStaffAccountId =>
      _selectedHospital == kDemoIncidentHospital
      ? kDemoIncidentStaffAccountId
      : 'demo-staff-${_selectedHospital.hospitalId}';

  void assignIncident({required String adminId, required String requestId}) {
    final request = _registrations.requestDetails(
      actorAdminId: adminId,
      requestId: requestId,
    );
    if (request.status != HospitalRegistrationStatus.approved) {
      throw StateError(
        'Approve the hospital before assigning the demo incident.',
      );
    }
    if (_assignedRequestId == requestId) return;
    if (_assignedRequestId != null) {
      throw StateError('The demo incident is already assigned.');
    }

    final hospital = HospitalAccount(
      hospitalId: 'demo-approved-${request.requestId}',
      displayName: request.details.hospitalName,
      isApproved: true,
    );
    _incidents.registerHospital(hospital);
    _incidents.seedAssignedIncident(
      EmergencyIncident(
        incidentId: kAdminDemoIncidentId,
        patientId: 'demo-patient-hospital-admin',
        patientDisplayName: 'Demo patient',
        emergencyReason: EmergencyIncidentReason.userRequested,
        assignedHospitalId: hospital.hospitalId,
        recordedAt: DateTime.now().toUtc(),
        delivery: NotificationDeliveryInfo.notRecorded,
        responseHistory: const [],
      ),
    );
    _assignedHospital = hospital;
    _assignedRequestId = requestId;
    notifyListeners();
  }

  void selectHospital(String hospitalId) {
    final assigned = _assignedHospital;
    final selected = hospitalId == kDemoIncidentHospital.hospitalId
        ? kDemoIncidentHospital
        : assigned?.hospitalId == hospitalId
        ? assigned
        : null;
    if (selected == null || selected == _selectedHospital) return;
    _selectedHospital = selected;
    notifyListeners();
  }
}
