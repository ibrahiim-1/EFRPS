/// Fictional sample caretaker accounts for the patient link-request preview.
///
/// These are local mock records only. They are not registered accounts and
/// must not be treated as live directory or Firebase data.
class SampleCaretakerAccount {
  const SampleCaretakerAccount({
    required this.id,
    required this.displayName,
    required this.email,
  });

  /// Stable mock identifier used for selection (not a backend user id).
  final String id;
  final String displayName;
  final String email;
}

/// Local preview directory shown on Manage caretaker links.
const List<SampleCaretakerAccount> kSampleCaretakerAccounts = [
  SampleCaretakerAccount(
    id: 'sample-caretaker-01',
    displayName: 'Amina Hassan',
    email: 'amina.hassan@example.com',
  ),
  SampleCaretakerAccount(
    id: 'sample-caretaker-02',
    displayName: 'Omar Siddiqui',
    email: 'omar.siddiqui@example.com',
  ),
  SampleCaretakerAccount(
    id: 'sample-caretaker-03',
    displayName: 'Sara Malik',
    email: 'sara.malik@example.com',
  ),
];
