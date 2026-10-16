/// Sanitized registration-bridge failure.
///
/// [toString] is the code name only. It must not include bearer tokens,
/// registration tokens, response bodies, or request URLs.
enum PushRegistrationFailureCode {
  unauthenticated,
  identityChanged,
  profileIneligible,
  ownershipConflict,
  versionConflict,
  unavailable,
  timeout,
  malformedResponse,
  invalidConfiguration,
  cleanupUnavailable,
  redirectRefused,
  invalidArgument,
}

class PushRegistrationFailure implements Exception {
  const PushRegistrationFailure(this.code);

  final PushRegistrationFailureCode code;

  @override
  String toString() => 'PushRegistrationFailure(${code.name})';
}
