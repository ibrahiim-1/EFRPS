import 'package:flutter/foundation.dart';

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
  });
  HospitalAccount _selectedHospital = kDemoIncidentHospital;

  HospitalAccount get selectedHospital => _selectedHospital;
  HospitalAccount? get assignedHospital => null;
  String? get assignedRequestId => null;

  String get selectedStaffAccountId =>
      _selectedHospital == kDemoIncidentHospital
      ? kDemoIncidentStaffAccountId
      : 'demo-staff-${_selectedHospital.hospitalId}';

  void assignIncident({required String adminId, required String requestId}) {
    throw StateError(
      'Manual incident assignment has been removed. Hospital routing is automatic.',
    );
  }

  void selectHospital(String hospitalId) {
    final assigned = assignedHospital;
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
