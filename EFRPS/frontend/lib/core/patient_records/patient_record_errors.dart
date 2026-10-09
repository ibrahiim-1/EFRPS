import 'package:flutter/foundation.dart';

/// Typed failures for authenticated patient-record reads.
enum PatientRecordFailureCode {
  /// Missing authentication or security-rules denial.
  permissionDenied,

  /// Transport / Firestore unavailable.
  unavailable,

  /// Document or query result cannot be parsed / assembled safely.
  malformedRecord,

  /// Completeness checks failed (missing/extra/invalid segments).
  incompleteWindow,

  /// Pagination cursor reused across patients or query scopes.
  invalidCursor,

  /// Unexpected SDK or mapping failure.
  unexpected,
}

@immutable
class PatientRecordException implements Exception {
  const PatientRecordException(this.code, this.message, {this.cause});

  final PatientRecordFailureCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'PatientRecordException($code): $message';
}
