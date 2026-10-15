import 'package:flutter/foundation.dart';

import '../../features/patient/emergency/fall_confirmation_statuses.dart';

/// Processor-written workflow projection status.
enum FallResponseWorkflowStatus {
  armed('armed'),
  processing('processing'),
  completed('completed');

  const FallResponseWorkflowStatus(this.code);

  final String code;

  static FallResponseWorkflowStatus? forCode(String raw) {
    final normalized = raw.trim();
    for (final value in FallResponseWorkflowStatus.values) {
      if (value.code == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Client interaction state for one fall response attempt.
enum FallResponseInteractionState {
  idle,
  sending,
  acceptedAwaiting,
  applied,
  rejectedConflict,
  rejectedLate,
  unavailable,
  failed,
}

/// Receipt / processor outcome codes (subset used by the client).
abstract final class FallResponseOutcomes {
  static const applied = 'applied';
  static const rejectedConflict = 'rejected_conflict';
  static const rejectedLate = 'rejected_late';
  static const rejectedAlreadyResolved = 'rejected_already_resolved';
  static const noopDuplicate = 'noop_duplicate';
  static const timeoutApplied = 'timeout_applied';
}

@immutable
class FallResponseWorkflow {
  const FallResponseWorkflow({
    required this.patientId,
    required this.fallDocumentId,
    required this.status,
    required this.responseAvailable,
    required this.deadlineAt,
    required this.armedAt,
    this.outcome,
    this.action,
    this.winningCommandId,
    this.riskDocumentId,
    this.clinicalResolvedAt,
    required this.updatedAt,
  });

  final String patientId;
  final String fallDocumentId;
  final FallResponseWorkflowStatus status;
  final bool responseAvailable;
  final DateTime deadlineAt;
  final DateTime armedAt;
  final String? outcome;
  final String? action;
  final String? winningCommandId;
  final String? riskDocumentId;
  final String? clinicalResolvedAt;
  final DateTime updatedAt;

  bool get isResponseWindowOpen =>
      status == FallResponseWorkflowStatus.armed && responseAvailable;
}

@immutable
class FallResponseCommand {
  const FallResponseCommand({
    required this.commandId,
    required this.patientId,
    required this.fallDocumentId,
    required this.action,
    this.submittedAt,
  });

  final String commandId;
  final String patientId;
  final String fallDocumentId;
  final FallConfirmationAction action;
  final DateTime? submittedAt;
}

@immutable
class FallResponseReceipt {
  const FallResponseReceipt({
    required this.receiptId,
    required this.patientId,
    required this.fallDocumentId,
    required this.commandId,
    required this.action,
    required this.outcome,
    this.clinicalResolvedAt,
    this.riskDocumentId,
    this.winningCommandId,
    this.detail,
    required this.updatedAt,
  });

  final String receiptId;
  final String patientId;
  final String fallDocumentId;
  final String? commandId;
  final FallConfirmationAction action;
  final String outcome;
  final String? clinicalResolvedAt;
  final String? riskDocumentId;
  final String? winningCommandId;
  final String? detail;
  final DateTime updatedAt;

  bool get isTerminalSuccess =>
      outcome == FallResponseOutcomes.applied ||
      outcome == FallResponseOutcomes.noopDuplicate;
}
