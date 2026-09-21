/// Fictional linked-patient summary for the caretaker development preview.
///
/// Independent local mock scenario only. Opening this sample must not populate
/// the empty caretaker dashboard linked-patients list.
class SampleLinkedPatient {
  const SampleLinkedPatient({
    required this.patientId,
    required this.displayName,
    required this.linkStatusLabel,
  });

  /// Stable mock patient identifier.
  final String patientId;
  final String displayName;

  /// Display-only link status for the preview (e.g. Sample link: Active).
  final String linkStatusLabel;
}

/// Single fictional linked patient used by the development summary preview.
const SampleLinkedPatient kSampleLinkedPatient = SampleLinkedPatient(
  patientId: 'sample-patient-linked-01',
  displayName: 'Zainab Khan',
  linkStatusLabel: 'Sample link: Active',
);
