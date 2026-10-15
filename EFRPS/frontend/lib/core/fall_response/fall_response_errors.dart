import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

enum FallResponseFailureCode {
  permissionDenied,
  unavailable,
  malformedProjection,
  admissionClosed,
  duplicateCommand,
  unexpected,
}

@immutable
class FallResponseException implements Exception {
  const FallResponseException(this.code, this.message, {this.cause});

  final FallResponseFailureCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'FallResponseException($code): $message';
}

FallResponseException mapFirestoreFallResponseError(Object error) {
  if (error is FallResponseException) {
    return error;
  }
  if (error is FirebaseException) {
    switch (error.code) {
      case 'permission-denied':
        return FallResponseException(
          FallResponseFailureCode.permissionDenied,
          'Fall-response access was denied.',
          cause: error,
        );
      case 'unavailable':
        return FallResponseException(
          FallResponseFailureCode.unavailable,
          'Fall-response service is temporarily unavailable.',
          cause: error,
        );
      case 'already-exists':
        return FallResponseException(
          FallResponseFailureCode.duplicateCommand,
          'This response was already submitted.',
          cause: error,
        );
      default:
        return FallResponseException(
          FallResponseFailureCode.unexpected,
          'Fall-response request failed.',
          cause: error,
        );
    }
  }
  if (error is FirebaseAuthException) {
    return FallResponseException(
      FallResponseFailureCode.permissionDenied,
      'Sign in is required to respond.',
      cause: error,
    );
  }
  return FallResponseException(
    FallResponseFailureCode.unexpected,
    'Fall-response request failed.',
    cause: error,
  );
}

String describeFallResponseError(Object error) {
  if (error is FallResponseException) {
    return error.message;
  }
  return 'Something went wrong while submitting your response.';
}
