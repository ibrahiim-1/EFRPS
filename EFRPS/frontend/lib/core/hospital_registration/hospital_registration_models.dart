/// Clock and ID hooks for deterministic hospital-registration tests.
typedef HospitalRegistrationServiceClock = DateTime Function();
typedef HospitalRegistrationServiceIdGenerator = String Function(String prefix);

/// Lifecycle of a hospital registration request (Figure 4.14).
///
/// Separate from [HospitalAccount.isApproved] on the incident workflow and
/// from authentication / credential provisioning.
enum HospitalRegistrationStatus { pending, approved, rejected }

/// Failure codes for demo hospital-registration workflow rules.
///
/// Mock business rules only — not production authentication or security.
enum HospitalRegistrationServiceErrorCode {
  unknownAdmin,
  unknownRequest,
  validationFailed,
  conflictingOperation,
  conflictingDecision,
}

/// Thrown when a registration-service operation violates a workflow rule.
class HospitalRegistrationServiceException implements Exception {
  const HospitalRegistrationServiceException(this.code, this.message);

  final HospitalRegistrationServiceErrorCode code;
  final String message;

  @override
  String toString() => 'HospitalRegistrationServiceException($code): $message';
}

/// Submitted hospital details matching Figure 4.8(c) / the registration form.
class HospitalRegistrationDetails {
  const HospitalRegistrationDetails({
    required this.hospitalName,
    required this.officialEmail,
    required this.contactNumber,
    required this.address,
  });

  final String hospitalName;
  final String officialEmail;
  final String contactNumber;
  final String address;

  @override
  bool operator ==(Object other) {
    return other is HospitalRegistrationDetails &&
        other.hospitalName == hospitalName &&
        other.officialEmail == officialEmail &&
        other.contactNumber == contactNumber &&
        other.address == address;
  }

  @override
  int get hashCode =>
      Object.hash(hospitalName, officialEmail, contactNumber, address);
}

/// Recorded administrator decision for a resolved registration request.
class HospitalRegistrationDecision {
  const HospitalRegistrationDecision({
    required this.operationId,
    required this.status,
    required this.actorAdminId,
    required this.decidedAt,
    this.reviewNote,
  });

  /// Client-supplied operation id used for decision retry deduplication.
  final String operationId;

  /// Must be [HospitalRegistrationStatus.approved] or
  /// [HospitalRegistrationStatus.rejected].
  final HospitalRegistrationStatus status;

  final String actorAdminId;
  final DateTime decidedAt;

  /// Optional review note recorded with the decision (Figure 4.14(b)).
  final String? reviewNote;

  @override
  bool operator ==(Object other) {
    return other is HospitalRegistrationDecision &&
        other.operationId == operationId &&
        other.status == status &&
        other.actorAdminId == actorAdminId &&
        other.decidedAt == decidedAt &&
        other.reviewNote == reviewNote;
  }

  @override
  int get hashCode =>
      Object.hash(operationId, status, actorAdminId, decidedAt, reviewNote);
}

/// Immutable hospital registration request retained for administrator review.
class HospitalRegistrationRequest {
  const HospitalRegistrationRequest({
    required this.requestId,
    required this.submissionOperationId,
    required this.details,
    required this.submittedAt,
    required this.status,
    this.decision,
  });

  final String requestId;

  /// Client-supplied operation id used for submission retry deduplication.
  final String submissionOperationId;

  final HospitalRegistrationDetails details;
  final DateTime submittedAt;
  final HospitalRegistrationStatus status;

  /// Present once the request is approved or rejected.
  final HospitalRegistrationDecision? decision;

  String? get decidingAdminId => decision?.actorAdminId;

  DateTime? get decidedAt => decision?.decidedAt;

  String? get reviewNote => decision?.reviewNote;
}

/// Field validation aligned with [HospitalRegistrationScreen].
///
/// Returns an error message, or null when the value is acceptable.
class HospitalRegistrationFieldValidation {
  HospitalRegistrationFieldValidation._();

  static final RegExp emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  static final RegExp contactAllowed = RegExp(r'^\+?[\d\s()\-]+$');

  static String? hospitalName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) {
      return 'Hospital name is required.';
    }
    return null;
  }

  static String? officialEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) {
      return 'Official email address is required.';
    }
    if (!emailPattern.hasMatch(email)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  static String? contactNumber(String? value) {
    final contact = value?.trim() ?? '';
    if (contact.isEmpty) {
      return 'Contact number is required.';
    }
    if (!contactAllowed.hasMatch(contact)) {
      return 'Enter a valid contact number.';
    }
    final digitCount = contact.replaceAll(RegExp(r'\D'), '').length;
    if (digitCount < 7 || digitCount > 15) {
      return 'Enter a contact number with 7 to 15 digits.';
    }
    return null;
  }

  static String? address(String? value) {
    final address = value?.trim() ?? '';
    if (address.isEmpty) {
      return 'Hospital address is required.';
    }
    return null;
  }
}

/// Fictional administrator identity for mock actor checks.
///
/// Administrators are registered explicitly on the mock service. There is no
/// public Admin registration flow in this foundation.
class DemoAdminAccount {
  const DemoAdminAccount({
    required this.id,
    required this.displayName,
    required this.email,
  });

  final String id;
  final String displayName;
  final String email;
}

/// Preview administrator used by future Admin dashboard wiring.
const DemoAdminAccount kDemoPreviewAdmin = DemoAdminAccount(
  id: 'demo-admin-sara',
  displayName: 'Sara Malik',
  email: 'sara.malik.demo@example.com',
);

/// Additional fictional admin available for multi-actor mock checks.
const DemoAdminAccount kDemoSecondaryAdmin = DemoAdminAccount(
  id: 'demo-admin-imran',
  displayName: 'Imran Qureshi',
  email: 'imran.qureshi.demo@example.com',
);

/// Registered fictional administrators for the hospital-registration mock.
const List<DemoAdminAccount> kDemoAdminAccounts = [
  kDemoPreviewAdmin,
  kDemoSecondaryAdmin,
];
