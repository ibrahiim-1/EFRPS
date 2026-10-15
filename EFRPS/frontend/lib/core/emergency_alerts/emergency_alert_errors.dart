import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

enum EmergencyAlertFailureCode {
  malformedAlert,
  permissionDenied,
  unavailable,
  unexpected,
}

@immutable
class EmergencyAlertException implements Exception {
  const EmergencyAlertException(this.code, this.message, {this.cause});

  final EmergencyAlertFailureCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'EmergencyAlertException($code): $message';
}

EmergencyAlertException mapFirestoreEmergencyAlertError(Object error) {
  if (error is EmergencyAlertException) {
    return error;
  }
  if (error is FirebaseException) {
    switch (error.code) {
      case 'permission-denied':
        return EmergencyAlertException(
          EmergencyAlertFailureCode.permissionDenied,
          'Emergency alert access was denied.',
          cause: error,
        );
      case 'unavailable':
      case 'deadline-exceeded':
        return EmergencyAlertException(
          EmergencyAlertFailureCode.unavailable,
          'Emergency alerts are temporarily unavailable.',
          cause: error,
        );
      default:
        return EmergencyAlertException(
          EmergencyAlertFailureCode.unexpected,
          'Emergency alert request failed unexpectedly.',
          cause: error,
        );
    }
  }
  return EmergencyAlertException(
    EmergencyAlertFailureCode.unexpected,
    'Emergency alert request failed unexpectedly.',
    cause: error,
  );
}
