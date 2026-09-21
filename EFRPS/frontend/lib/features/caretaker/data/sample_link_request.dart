/// Fictional patient link-request sample for the caretaker review preview.
///
/// Local mock data only. Not a live request, Firebase record, or reuse of
/// sample caretaker account identities.
class SampleLinkRequest {
  const SampleLinkRequest({
    required this.requestId,
    required this.patientId,
    required this.patientDisplayName,
    required this.patientEmail,
    required this.statusLabel,
  });

  /// Stable mock request identifier.
  final String requestId;

  /// Stable mock patient identifier (not a caretaker account id).
  final String patientId;
  final String patientDisplayName;
  final String patientEmail;

  /// Display-only status for the preview review screen.
  final String statusLabel;
}

/// Single fictional pending request used by the development review preview.
const SampleLinkRequest kSamplePendingLinkRequest = SampleLinkRequest(
  requestId: 'sample-link-request-01',
  patientId: 'sample-patient-01',
  patientDisplayName: 'Fatima Noor',
  patientEmail: 'fatima.noor@example.com',
  statusLabel: 'Pending',
);
