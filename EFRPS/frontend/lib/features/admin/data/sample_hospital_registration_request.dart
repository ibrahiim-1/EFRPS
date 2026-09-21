/// Fictional hospital registration request for the admin development preview.
///
/// Independent local mock only. It is not sourced from the public hospital
/// registration form, and opening it must not populate any Admin dashboard
/// filter list.
class SampleHospitalRegistrationRequest {
  const SampleHospitalRegistrationRequest({
    required this.requestId,
    required this.hospitalName,
    required this.email,
    required this.address,
    required this.contactNumber,
    required this.statusLabel,
  });

  /// Stable mock request identifier shown in the preview.
  final String requestId;

  final String hospitalName;
  final String email;
  final String address;

  /// Display-only contact value for this preview (may state omission).
  final String contactNumber;

  /// Display-only status (e.g. Pending review).
  final String statusLabel;
}

/// Single fictional request used by the hospital-registration review preview.
const SampleHospitalRegistrationRequest kSampleHospitalRegistrationRequest =
    SampleHospitalRegistrationRequest(
      requestId: 'HREQ-DEMO-001',
      hospitalName: 'Example Hospital',
      email: 'hospital@example.com',
      address: '12 Sample Lane, Demo City',
      contactNumber: 'Not included in this preview',
      statusLabel: 'Pending review',
    );
