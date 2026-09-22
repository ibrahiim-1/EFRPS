/// Dedicated fictional accounts for the shared in-memory link demo.
///
/// These identities are separate from the independent presentation fixtures
/// under `features/patient/data` and `features/caretaker/data` (for example
/// `sample-caretaker-01` / Fatima Noor / Zainab Khan).
class DemoLinkAccount {
  const DemoLinkAccount({
    required this.id,
    required this.displayName,
    required this.email,
  });

  final String id;
  final String displayName;
  final String email;

  @override
  bool operator ==(Object other) {
    return other is DemoLinkAccount &&
        other.id == id &&
        other.displayName == displayName &&
        other.email == email;
  }

  @override
  int get hashCode => Object.hash(id, displayName, email);
}

/// Fictional patient used by the Patient dashboard development preview.
const DemoLinkAccount kDemoLinkPatient = DemoLinkAccount(
  id: 'demo-patient-bilal',
  displayName: 'Bilal Ahmed',
  email: 'bilal.ahmed.demo@example.com',
);

/// Fictional caretaker represented by the Caretaker dashboard development
/// preview. Link-request decisions in that preview use this account id.
const DemoLinkAccount kDemoPreviewCaretaker = DemoLinkAccount(
  id: 'demo-caretaker-nadia',
  displayName: 'Nadia Khan',
  email: 'nadia.khan.demo@example.com',
);

/// Searchable caretaker directory for the patient manage-links demo.
///
/// Includes [kDemoPreviewCaretaker] plus other registered fictional accounts
/// so patients can request a different caretaker in the in-memory workflow.
const List<DemoLinkAccount> kDemoLinkCaretakers = [
  kDemoPreviewCaretaker,
  DemoLinkAccount(
    id: 'demo-caretaker-farooq',
    displayName: 'Farooq Iqbal',
    email: 'farooq.iqbal.demo@example.com',
  ),
  DemoLinkAccount(
    id: 'demo-caretaker-leila',
    displayName: 'Leila Rahman',
    email: 'leila.rahman.demo@example.com',
  ),
];

/// Looks up a demo caretaker by id, or null when unknown.
DemoLinkAccount? demoCaretakerById(String id) {
  for (final account in kDemoLinkCaretakers) {
    if (account.id == id) {
      return account;
    }
  }
  return null;
}
