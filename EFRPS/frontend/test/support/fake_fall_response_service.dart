import 'dart:async';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_errors.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_models.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_observation.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_service.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';

class FakeFallResponseService implements FallResponseService {
  FakeFallResponseService({this.allowNonOwner = false});

  bool allowNonOwner;
  int allocateCount = 0;
  int submitCount = 0;
  String nextCommandId = 'cmd_1';
  final Map<String, StreamController<FallResponseDocumentObservation<FallResponseWorkflow>>>
  workflowControllers = {};
  final Map<String, StreamController<FallResponseDocumentObservation<FallResponseCommand>>>
  commandControllers = {};
  final Map<String, StreamController<FallResponseDocumentObservation<FallResponseReceipt>>>
  receiptControllers = {};
  final List<FallResponseCommand> seededCommands = [];

  @override
  String allocateCommandId({required AuthenticatedIdentity identity}) {
    allocateCount += 1;
    return nextCommandId;
  }

  @override
  Stream<FallResponseDocumentObservation<FallResponseWorkflow>> watchWorkflow({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String fallDocumentId,
  }) {
    _requireOwner(identity, patientId);
    final key = _workflowKey(patientId, fallDocumentId);
    workflowControllers.putIfAbsent(key, StreamController.broadcast);
    return workflowControllers[key]!.stream;
  }

  @override
  Stream<FallResponseDocumentObservation<FallResponseCommand>> watchCommand({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String commandId,
  }) {
    _requireOwner(identity, patientId);
    final key = _commandKey(patientId, commandId);
    commandControllers.putIfAbsent(key, StreamController.broadcast);
    return commandControllers[key]!.stream;
  }

  @override
  Stream<FallResponseDocumentObservation<FallResponseReceipt>> watchReceipt({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String receiptId,
  }) {
    _requireOwner(identity, patientId);
    final key = _receiptKey(patientId, receiptId);
    receiptControllers.putIfAbsent(key, StreamController.broadcast);
    return receiptControllers[key]!.stream;
  }

  @override
  Future<List<FallResponseCommand>> listRecentCommands({
    required AuthenticatedIdentity identity,
    required String patientId,
  }) async {
    _requireOwner(identity, patientId);
    return List.unmodifiable(seededCommands);
  }

  @override
  Future<void> submitCommand({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String fallDocumentId,
    required String commandId,
    required FallConfirmationAction action,
  }) async {
    _requireOwner(identity, patientId);
    submitCount += 1;
  }

  void emitWorkflow({
    required String patientId,
    required String fallDocumentId,
    required FallResponseDocumentObservation<FallResponseWorkflow> observation,
  }) {
    workflowControllers[_workflowKey(patientId, fallDocumentId)]?.add(
      observation,
    );
  }

  void emitCommand({
    required String patientId,
    required String commandId,
    required FallResponseDocumentObservation<FallResponseCommand> observation,
  }) {
    commandControllers[_commandKey(patientId, commandId)]?.add(observation);
  }

  void emitReceipt({
    required String patientId,
    required String receiptId,
    required FallResponseDocumentObservation<FallResponseReceipt> observation,
  }) {
    receiptControllers[_receiptKey(patientId, receiptId)]?.add(observation);
  }

  FallResponseWorkflow armedWorkflow({
    required String patientId,
    required String fallDocumentId,
    DateTime? deadlineAt,
  }) {
    return FallResponseWorkflow(
      patientId: patientId,
      fallDocumentId: fallDocumentId,
      status: FallResponseWorkflowStatus.armed,
      responseAvailable: true,
      deadlineAt: deadlineAt ?? DateTime.utc(2026, 10, 12, 0, 0, 30),
      armedAt: DateTime.utc(2026, 10, 12),
      updatedAt: DateTime.utc(2026, 10, 12),
    );
  }

  void _requireOwner(AuthenticatedIdentity identity, String patientId) {
    if (!allowNonOwner && identity.uid != patientId) {
      throw const FallResponseException(
        FallResponseFailureCode.permissionDenied,
        'Only the owning patient may use fall response.',
      );
    }
  }

  String _workflowKey(String patientId, String fallDocumentId) =>
      '$patientId|$fallDocumentId';

  String _commandKey(String patientId, String commandId) =>
      '$patientId|$commandId';

  String _receiptKey(String patientId, String receiptId) =>
      '$patientId|$receiptId';

  Future<void> dispose() async {
    for (final controller in workflowControllers.values) {
      await controller.close();
    }
    for (final controller in commandControllers.values) {
      await controller.close();
    }
    for (final controller in receiptControllers.values) {
      await controller.close();
    }
  }
}
