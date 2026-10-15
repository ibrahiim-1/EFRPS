import 'package:flutter/foundation.dart';

import '../../features/patient/emergency/fall_confirmation_statuses.dart';

/// One server-published caretaker emergency alert (Stage 1 schema).
@immutable
class EmergencyAlert {
  const EmergencyAlert({
    required this.alertId,
    required this.fallDocumentId,
    required this.patientId,
    required this.caretakerId,
    required this.linkId,
    required this.resolutionStatus,
    required this.resolutionAction,
    required this.clinicalResolvedAt,
    required this.clinicalResolvedAtText,
    required this.createdAt,
    required this.createdAtText,
  });

  final String alertId;
  final String fallDocumentId;
  final String patientId;
  final String caretakerId;
  final String linkId;
  final FallConfirmationStatus resolutionStatus;
  final FallConfirmationAction resolutionAction;

  /// Parsed naive clinical resolved time (no timezone invented).
  final DateTime clinicalResolvedAt;

  /// Original validated naive clinical timestamp string (precision preserved).
  final String clinicalResolvedAtText;

  /// Operational UTC created time.
  final DateTime createdAt;

  /// Original validated fixed-precision UTC string (`…SS.ffffffZ`).
  final String createdAtText;

  String get outcomeLabel {
    switch (resolutionStatus) {
      case FallConfirmationStatus.emergencyUserRequested:
        return 'Help requested';
      case FallConfirmationStatus.emergencyNoResponse:
        return 'No response';
      case FallConfirmationStatus.possibleFall:
      case FallConfirmationStatus.dismissed:
        return resolutionStatus.code;
    }
  }
}

/// UI / controller presentation of the latest-20 alert query.
enum EmergencyAlertViewPhase {
  /// Confirming access or waiting for a server-confirmed snapshot.
  loading,

  /// Server-confirmed empty latest-20 page (not “no history forever”).
  confirmedEmpty,

  /// Server-confirmed populated latest-20 page.
  populated,

  /// At least one document failed path/payload validation.
  malformed,

  /// Access denied or permission error.
  denied,

  /// Network / unavailable.
  unavailable,

  /// Unexpected failure.
  failed,
}
