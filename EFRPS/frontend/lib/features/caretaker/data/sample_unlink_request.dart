/// Fictional patient unlink-request sample for the caretaker review preview.
///
/// Independent local mock scenario only. Not a live relationship on the empty
/// caretaker dashboard, and not a reuse of sample link-request identities.
class SampleUnlinkRequest {
  const SampleUnlinkRequest({
    required this.requestId,
    required this.patientId,
    required this.linkId,
    required this.patientDisplayName,
    required this.patientEmail,
    required this.relationshipLabel,
    required this.statusLabel,
  });

  /// Stable mock unlink-request identifier.
  final String requestId;

  /// Stable mock patient identifier.
  final String patientId;

  /// Stable mock link identifier for this fictional relationship.
  final String linkId;
  final String patientDisplayName;
  final String patientEmail;

  /// Display-only current relationship state (e.g. Linked).
  final String relationshipLabel;

  /// Display-only unlink-request status (e.g. Pending).
  final String statusLabel;
}

/// Single fictional pending unlink request for the development review preview.
const SampleUnlinkRequest kSamplePendingUnlinkRequest = SampleUnlinkRequest(
  requestId: 'sample-unlink-request-01',
  patientId: 'sample-patient-unlink-01',
  linkId: 'sample-link-01',
  patientDisplayName: 'Hassan Ali',
  patientEmail: 'hassan.ali@example.com',
  relationshipLabel: 'Linked',
  statusLabel: 'Pending',
);
