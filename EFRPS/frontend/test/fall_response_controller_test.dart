import 'dart:async';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_controller.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_errors.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_models.dart';
import 'package:efrps_mobile/core/fall_response/fall_response_observation.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_fall_response_service.dart';

const _identity = AuthenticatedIdentity(
  uid: 'patient_1',
  email: 'p@example.com',
  emailVerified: true,
);

const _other = AuthenticatedIdentity(
  uid: 'patient_2',
  email: 'o@example.com',
  emailVerified: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FallResponseController', () {
    late FakeFallResponseService service;
    late FallResponseController controller;
    late List<Timer> timers;

    FallResponseController buildController({DateTime Function()? clock}) {
      timers = [];
      return FallResponseController(
        service: service,
        clock: clock ?? () => DateTime.utc(2026, 10, 12, 0, 0, 10),
        tickerFactory: (period, onTick) {
          final timer = Timer.periodic(period, onTick);
          timers.add(timer);
          return timer;
        },
      );
    }

    void bindPatient({int generation = 1}) {
      controller.bind(
        accessGeneration: generation,
        identity: _identity,
        patientId: 'patient_1',
        fallDocumentId: 'fall_1',
        patientSelf: true,
        fallStatus: FallConfirmationStatus.possibleFall,
        fallServerConfirmed: true,
      );
    }

    setUp(() {
      service = FakeFallResponseService();
      controller = buildController();
    });

    tearDown(() async {
      controller.dispose();
      await service.dispose();
      for (final timer in timers) {
        timer.cancel();
      }
    });

    test('owner-only bind rejects caretaker context as unavailable', () {
      bindPatient();
      controller.bind(
        accessGeneration: 2,
        identity: _identity,
        patientId: 'patient_1',
        fallDocumentId: 'fall_1',
        patientSelf: false,
        fallStatus: FallConfirmationStatus.possibleFall,
        fallServerConfirmed: true,
      );
      expect(controller.interactionState, FallResponseInteractionState.unavailable);
    });

    test('cache/pending workflow does not enable respond actions', () {
      bindPatient();
      service.emitWorkflow(
        patientId: 'patient_1',
        fallDocumentId: 'fall_1',
        observation: FallResponseDocumentObservation(
          value: service.armedWorkflow(
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
          ),
          isFromCache: true,
          hasPendingWrites: false,
        ),
      );
      expect(controller.canRespond, isFalse);
      expect(
        controller.interactionState,
        FallResponseInteractionState.unavailable,
      );
    });

    Future<void> emitArmedWorkflow() async {
      service.emitWorkflow(
        patientId: 'patient_1',
        fallDocumentId: 'fall_1',
        observation: FallResponseDocumentObservation(
          value: service.armedWorkflow(
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }

    test('submission stays sending until command is server-confirmed', () async {
      bindPatient();
      await emitArmedWorkflow();
      final submitFuture = controller.submitImOk();
      await Future<void>.delayed(Duration.zero);
      expect(controller.interactionState, FallResponseInteractionState.sending);
      service.emitCommand(
        patientId: 'patient_1',
        commandId: 'cmd_1',
        observation: FallResponseDocumentObservation(
          value: FallResponseCommand(
            commandId: 'cmd_1',
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
            action: FallConfirmationAction.imOk,
          ),
          isFromCache: false,
          hasPendingWrites: true,
        ),
      );
      expect(controller.interactionState, FallResponseInteractionState.sending);
      await submitFuture;
      service.emitCommand(
        patientId: 'patient_1',
        commandId: 'cmd_1',
        observation: FallResponseDocumentObservation(
          value: FallResponseCommand(
            commandId: 'cmd_1',
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
            action: FallConfirmationAction.imOk,
            submittedAt: DateTime.utc(2026, 10, 12, 0, 0, 11),
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        controller.interactionState,
        FallResponseInteractionState.acceptedAwaiting,
      );
    });

    test('receipt applied resolves interaction', () async {
      service.seededCommands.add(
        FallResponseCommand(
          commandId: 'cmd_1',
          patientId: 'patient_1',
          fallDocumentId: 'fall_1',
          action: FallConfirmationAction.imOk,
          submittedAt: DateTime.utc(2026, 10, 12, 0, 0, 11),
        ),
      );
      bindPatient();
      service.emitWorkflow(
        patientId: 'patient_1',
        fallDocumentId: 'fall_1',
        observation: FallResponseDocumentObservation(
          value: service.armedWorkflow(
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      service.emitReceipt(
        patientId: 'patient_1',
        receiptId: 'cmd_1',
        observation: FallResponseDocumentObservation(
          value: FallResponseReceipt(
            receiptId: 'cmd_1',
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
            commandId: 'cmd_1',
            action: FallConfirmationAction.imOk,
            outcome: FallResponseOutcomes.applied,
            updatedAt: DateTime.utc(2026, 10, 12, 0, 0, 15),
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.interactionState, FallResponseInteractionState.applied);
    });

    test('reload reconcile restores command id without resubmitting', () async {
      service.seededCommands.add(
        FallResponseCommand(
          commandId: 'cmd_existing',
          patientId: 'patient_1',
          fallDocumentId: 'fall_1',
          action: FallConfirmationAction.callForHelp,
          submittedAt: DateTime.utc(2026, 10, 12, 0, 0, 5),
        ),
      );
      bindPatient();
      await Future<void>.delayed(Duration.zero);
      expect(controller.commandId, 'cmd_existing');
      expect(service.submitCount, 0);
    });

    test('duplicate prevention keeps stable command id across submits', () async {
      bindPatient();
      await emitArmedWorkflow();
      await controller.submitImOk();
      final firstId = controller.commandId;
      expect(firstId, isNotNull);
      service.emitCommand(
        patientId: 'patient_1',
        commandId: firstId!,
        observation: FallResponseDocumentObservation(
          value: FallResponseCommand(
            commandId: firstId,
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
            action: FallConfirmationAction.imOk,
            submittedAt: DateTime.utc(2026, 10, 12, 0, 0, 11),
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      await controller.submitCallForHelp();
      expect(controller.commandId, firstId);
      expect(service.allocateCount, 1);
      expect(service.submitCount, 1);
    });

    test('late callbacks after account switch are ignored', () {
      bindPatient();
      service.emitWorkflow(
        patientId: 'patient_1',
        fallDocumentId: 'fall_1',
        observation: FallResponseDocumentObservation(
          value: service.armedWorkflow(
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      controller.bind(
        accessGeneration: 2,
        identity: _other,
        patientId: 'patient_2',
        fallDocumentId: 'fall_1',
        patientSelf: true,
        fallStatus: FallConfirmationStatus.possibleFall,
        fallServerConfirmed: true,
      );
      service.emitReceipt(
        patientId: 'patient_1',
        receiptId: 'cmd_1',
        observation: FallResponseDocumentObservation(
          value: FallResponseReceipt(
            receiptId: 'cmd_1',
            patientId: 'patient_1',
            fallDocumentId: 'fall_1',
            commandId: 'cmd_1',
            action: FallConfirmationAction.imOk,
            outcome: FallResponseOutcomes.applied,
            updatedAt: DateTime.utc(2026, 10, 12, 0, 0, 15),
          ),
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
      expect(controller.interactionState, isNot(FallResponseInteractionState.applied));
    });

    test('deadline at zero stays awaiting processor without local timeout', () async {
      controller = buildController(
        clock: () => DateTime.utc(2026, 10, 12, 0, 1, 0),
      );
      bindPatient();
      await emitArmedWorkflow();
      expect(controller.remainingSeconds, 0);
      expect(controller.interactionState, isNot(FallResponseInteractionState.applied));
      expect(controller.canRespond, isFalse);
    });

    test('non-owner submit attempt fails at service boundary', () async {
      service.allowNonOwner = false;
      await expectLater(
        service.submitCommand(
          identity: _other,
          patientId: 'patient_1',
          fallDocumentId: 'fall_1',
          commandId: 'cmd_x',
          action: FallConfirmationAction.imOk,
        ),
        throwsA(isA<FallResponseException>()),
      );
    });
  });
}
