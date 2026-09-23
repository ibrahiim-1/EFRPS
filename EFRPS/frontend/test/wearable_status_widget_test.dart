import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/features/patient/data/wearable_status_demo_fixtures.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_dashboard_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/wearable_readiness_preview_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/wearable_status_screen.dart';

Future<void> useTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 2200));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

Future<void> openPatientDashboardPreview(WidgetTester tester) async {
  await useTallSurface(tester);
  final preview = find.text('Development preview: Patient dashboard');
  await tester.ensureVisible(preview);
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> openOrdinaryStatus(WidgetTester tester) async {
  final action = find.widgetWithText(FilledButton, 'Wearable status');
  await tester.ensureVisible(action);
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> openReadinessPreview(WidgetTester tester) async {
  final preview = find.text('Development preview: Wearable readiness');
  await tester.ensureVisible(preview);
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> selectScenario(
  WidgetTester tester,
  WearableReadinessPreviewScenario scenario,
) async {
  await tester.tap(
    find.byType(DropdownButtonFormField<WearableReadinessPreviewScenario>),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(scenario.label).last);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Open simulated status'));
  await tester.pumpAndSettle();
}

void expectCommonStatusRows() {
  expect(find.text('Wearable connection'), findsOneWidget);
  expect(find.text('Bluetooth and device permissions'), findsOneWidget);
  expect(find.text('Sensor data'), findsOneWidget);
  expect(find.text('Wearable placement'), findsOneWidget);
  expect(find.text('UCI physical calibration'), findsOneWidget);
  expect(find.text('On-device model status'), findsOneWidget);
}

void expectNoInventedMeasurements() {
  expect(find.textContaining('battery'), findsNothing);
  expect(find.textContaining('Hz'), findsNothing);
  expect(find.textContaining('last sample'), findsNothing);
  expect(find.textContaining('device ID'), findsNothing);
  expect(find.textContaining('MAC'), findsNothing);
}

void main() {
  testWidgets('Ordinary wearable status is disconnected with no observations', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);
    await openOrdinaryStatus(tester);

    expect(find.text('Wearable status'), findsOneWidget);
    expect(
      find.text('No wearable observations are available on this route.'),
      findsOneWidget,
    );
    expectCommonStatusRows();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Not checked'), findsNWidgets(3));
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('Not integrated'), findsOneWidget);
    expect(
      find.textContaining('Connection by itself would not mean monitoring'),
      findsOneWidget,
    );
    expect(find.textContaining('SisFall'), findsNothing);
    expect(find.text('Preview scenario'), findsNothing);
    expectNoInventedMeasurements();

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Your dashboard'), findsOneWidget);
    expect(find.text('Wearable disconnected'), findsOneWidget);
    expect(find.text('No assessment available'), findsOneWidget);
  });

  testWidgets('Preview disconnected scenario stays simulated', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);
    await openReadinessPreview(tester);
    await selectScenario(tester, WearableReadinessPreviewScenario.disconnected);

    expect(find.textContaining('No physical device was checked'), findsWidgets);
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Not integrated'), findsOneWidget);
    expect(find.text('Pending'), findsNothing);
  });

  testWidgets('Preview awaiting-data scenario does not claim monitoring', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);
    await openReadinessPreview(tester);
    await selectScenario(
      tester,
      WearableReadinessPreviewScenario.awaitingSensorData,
    );

    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Unknown'), findsOneWidget);
    expect(find.text('Awaiting sensor data'), findsOneWidget);
    expect(
      find.textContaining('Connection alone does not mean monitoring'),
      findsOneWidget,
    );
    expect(find.text('Not integrated'), findsOneWidget);
    expect(find.text('Pending'), findsNothing);
  });

  testWidgets('Preview interruption keeps history and emergencies intact', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);
    await openReadinessPreview(tester);
    await selectScenario(
      tester,
      WearableReadinessPreviewScenario.streamInterrupted,
    );

    expect(find.text('Stream interrupted'), findsOneWidget);
    expect(
      find.textContaining('Fresh activity is unavailable'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Recorded history is not deleted'),
      findsOneWidget,
    );
    expect(
      find.textContaining('an active emergency is not dismissed'),
      findsOneWidget,
    );
    expect(find.text('Not integrated'), findsOneWidget);
  });

  testWidgets('Valid stream keeps UCI gated and inference unavailable', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);
    await openReadinessPreview(tester);
    await selectScenario(
      tester,
      WearableReadinessPreviewScenario.validStreamCalibrationPending,
    );

    expect(find.text('Valid sensor stream'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.textContaining('UCI remains gated'), findsOneWidget);
    expect(
      find.textContaining('does not disable SisFall fall detection'),
      findsOneWidget,
    );
    expect(
      find.textContaining('no UCI activity context is invented'),
      findsOneWidget,
    );
    expect(find.text('Not integrated'), findsOneWidget);
    expect(find.textContaining('No model is running'), findsOneWidget);
    expect(find.text('Mark calibrated'), findsNothing);
    expect(find.textContaining('Disable monitoring'), findsNothing);
    expectNoInventedMeasurements();
  });

  testWidgets('Wearable readiness preview stays isolated from other demos', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);
    await openReadinessPreview(tester);
    await selectScenario(
      tester,
      WearableReadinessPreviewScenario.validStreamCalibrationPending,
    );

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Wearable readiness'), findsOneWidget);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();

    expect(find.text('Your dashboard'), findsOneWidget);
    expect(find.text('Wearable disconnected'), findsOneWidget);
    expect(find.text('No assessment available'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('Valid sensor stream'), findsNothing);
    expect(find.text('Pending'), findsNothing);

    await tester.ensureVisible(find.text('Activity history'));
    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    expect(find.text('No activity records yet'), findsOneWidget);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Risk assessment'));
    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expect(find.text('No assessment available'), findsAtLeastNWidgets(1));
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Emergency Incident Log'));
    await tester.tap(find.text('Emergency Incident Log'));
    await tester.pumpAndSettle();
    expect(find.text('No incident records available'), findsOneWidget);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();

    expect(find.text('Development preview: Possible fall'), findsOneWidget);
  });

  testWidgets('Scenario controls are development-preview only', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: PatientDashboardScreen()));
    expect(find.text('Wearable status'), findsOneWidget);
    expect(find.text('Development preview: Wearable readiness'), findsNothing);
    expect(find.text('Preview scenario'), findsNothing);

    final ordinaryStatus = find.widgetWithText(FilledButton, 'Wearable status');
    await tester.ensureVisible(ordinaryStatus);
    await tester.tap(ordinaryStatus);
    await tester.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Not integrated'), findsOneWidget);
    expect(
      find.byType(DropdownButtonFormField<WearableReadinessPreviewScenario>),
      findsNothing,
    );
  });

  testWidgets('Ordinary status and preview fit a narrow enlarged layout', (
    WidgetTester tester,
  ) async {
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
      previous?.call(details);
    };
    addTearDown(() {
      FlutterError.onError = previous;
    });

    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(const EfrpsApp());
    final preview = find.text('Development preview: Patient dashboard');
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();

    final status = find.widgetWithText(FilledButton, 'Wearable status');
    await tester.ensureVisible(status);
    await tester.tap(status);
    await tester.pumpAndSettle();

    final disclaimer = find
        .textContaining('Location and notification readiness are separate')
        .first;
    await tester.ensureVisible(disclaimer);
    expect(tester.getRect(disclaimer).bottom, lessThanOrEqualTo(480));
    final back = find.text('‹  Dashboard');
    await tester.ensureVisible(back);
    await tester.tap(back);
    await tester.pumpAndSettle();

    final readiness = find.text('Development preview: Wearable readiness');
    await tester.ensureVisible(readiness);
    await tester.tap(readiness);
    await tester.pumpAndSettle();
    final open = find.widgetWithText(FilledButton, 'Open simulated status');
    await tester.ensureVisible(open);
    expect(tester.getRect(open).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });

  testWidgets('Direct ordinary status screen has no scenario controls', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: WearableStatusScreen()));
    expect(find.text('Wearable status'), findsOneWidget);
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Not integrated'), findsOneWidget);
    expect(find.text('Preview scenario'), findsNothing);
  });

  testWidgets('Direct readiness preview lists every isolated scenario', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: WearableReadinessPreviewScreen()),
    );
    expect(find.text('Preview scenario'), findsOneWidget);
    await tester.tap(
      find.byType(DropdownButtonFormField<WearableReadinessPreviewScenario>),
    );
    await tester.pumpAndSettle();
    for (final scenario in WearableReadinessPreviewScenario.values) {
      expect(find.text(scenario.label).hitTestable(), findsWidgets);
    }
  });
}
