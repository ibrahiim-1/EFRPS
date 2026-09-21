import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_demo_config.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_preview_controller.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';

void main() {
  group('FallConfirmationPreviewController', () {
    late DateTime now;
    late List<void Function(Timer)> tickCallbacks;
    late List<Timer> createdTimers;

    FallConfirmationPreviewController buildController({
      Duration timeout = const Duration(seconds: 10),
    }) {
      tickCallbacks = <void Function(Timer)>[];
      createdTimers = <Timer>[];
      return FallConfirmationPreviewController(
        demoTimeout: timeout,
        tickInterval: const Duration(milliseconds: 200),
        clock: () => now,
        tickerFactory: (period, onTick) {
          tickCallbacks.add(onTick);
          final timer = Timer(period, () {});
          createdTimers.add(timer);
          timer.cancel(); // do not run real async ticks
          return timer;
        },
      );
    }

    void fireTick() {
      for (final callback in List<void Function(Timer)>.from(tickCallbacks)) {
        callback(Timer(Duration.zero, () {}));
      }
    }

    setUp(() {
      now = DateTime.utc(2026, 9, 21, 12, 0, 0);
    });

    test('IM_OK resolves to DISMISSED immediately', () {
      final controller = buildController();
      addTearDown(controller.dispose);
      controller.start(startedAt: now);

      expect(controller.status, FallConfirmationStatus.possibleFall);
      expect(controller.selectImOk(), isTrue);
      expect(controller.status, FallConfirmationStatus.dismissed);
      expect(controller.resolvedAction, FallConfirmationAction.imOk);
    });

    test('CALL_FOR_HELP resolves immediately before expiry', () {
      final controller = buildController();
      addTearDown(controller.dispose);
      controller.start(startedAt: now);

      now = now.add(const Duration(seconds: 3));
      expect(controller.remainingSeconds, 7);
      expect(controller.selectCallForHelp(), isTrue);
      expect(controller.status, FallConfirmationStatus.emergencyUserRequested);
      expect(controller.resolvedAction, FallConfirmationAction.callForHelp);
    });

    test('deadline expiry resolves as NO_RESPONSE', () {
      final controller = buildController();
      addTearDown(controller.dispose);
      controller.start(startedAt: now);

      now = now.add(const Duration(seconds: 10));
      fireTick();

      expect(controller.status, FallConfirmationStatus.emergencyNoResponse);
      expect(controller.resolvedAction, FallConfirmationAction.noResponse);
    });

    test('repeated taps produce only one outcome', () {
      final controller = buildController();
      addTearDown(controller.dispose);
      controller.start(startedAt: now);

      expect(controller.selectImOk(), isTrue);
      expect(controller.selectImOk(), isFalse);
      expect(controller.selectCallForHelp(), isFalse);
      fireTick();
      expect(controller.status, FallConfirmationStatus.dismissed);
      expect(controller.resolvedAction, FallConfirmationAction.imOk);
    });

    test('late timer callbacks after resolution are ignored', () {
      final controller = buildController();
      addTearDown(controller.dispose);
      controller.start(startedAt: now);

      controller.selectCallForHelp();
      now = now.add(const Duration(seconds: 30));
      fireTick();
      fireTick();

      expect(controller.status, FallConfirmationStatus.emergencyUserRequested);
      expect(controller.resolvedAction, FallConfirmationAction.callForHelp);
    });

    test('action after deadline becomes NO_RESPONSE', () {
      final controller = buildController();
      addTearDown(controller.dispose);
      controller.start(startedAt: now);

      now = now.add(const Duration(seconds: 10));
      expect(controller.selectImOk(), isFalse);
      expect(controller.status, FallConfirmationStatus.emergencyNoResponse);
      expect(controller.resolvedAction, FallConfirmationAction.noResponse);
    });

    test('resume recheck resolves when deadline already passed', () {
      final controller = buildController();
      addTearDown(controller.dispose);
      controller.start(startedAt: now);

      now = now.add(const Duration(seconds: 11));
      controller.recheckExpiry();

      expect(controller.status, FallConfirmationStatus.emergencyNoResponse);
    });

    test('start does not restart countdown on repeated calls', () {
      final controller = buildController();
      addTearDown(controller.dispose);
      controller.start(startedAt: now);
      final deadline = controller.deadline;

      now = now.add(const Duration(seconds: 2));
      controller.start(startedAt: now);

      expect(controller.deadline, deadline);
      expect(controller.remainingSeconds, 8);
    });

    test('dispose cancels ticker and ignores later ticks', () {
      final controller = buildController();
      controller.start(startedAt: now);
      expect(tickCallbacks, isNotEmpty);

      controller.dispose();
      now = now.add(const Duration(seconds: 30));
      fireTick();

      expect(controller.status, FallConfirmationStatus.possibleFall);
    });

    test(
      'demo timeout remains separate from production and defaults to 10s',
      () {
        expect(FallConfirmationDemoConfig.timeout, const Duration(seconds: 10));
        final controller = buildController();
        addTearDown(controller.dispose);
        expect(controller.demoTimeout, const Duration(seconds: 10));
      },
    );
  });
}
