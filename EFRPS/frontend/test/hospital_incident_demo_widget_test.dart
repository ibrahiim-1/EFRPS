import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/core/incidents/demo_hospital_incidents.dart';
import 'package:efrps_mobile/features/hospital/data/hospital_response_status.dart';

Future<void> useTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 2000));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

Future<void> clearSnackBars(WidgetTester tester) async {
  final messenger = ScaffoldMessenger.maybeOf(
    tester.element(find.byType(MaterialApp)),
  );
  messenger?.clearSnackBars();
  await tester.pumpAndSettle();
}

Future<void> openHospitalDashboard(WidgetTester tester) async {
  await useTallSurface(tester);
  await clearSnackBars(tester);
  final preview = find.text('Development preview: Hospital dashboard');
  await tester.ensureVisible(preview);
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> openLiveIncident(
  WidgetTester tester, {
  required String incidentId,
}) async {
  await clearSnackBars(tester);
  final card = find.textContaining(incidentId);
  await tester.ensureVisible(card);
  await tester.tap(card);
  await tester.pumpAndSettle();
  expect(find.text('Emergency details'), findsOneWidget);
}

void main() {
  testWidgets('Assigned list opens the correct live incident details', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalDashboard(tester);

    expect(find.textContaining('DEMO-HOSP-101'), findsOneWidget);
    expect(find.textContaining('DEMO-HOSP-102'), findsOneWidget);

    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-101');
    expect(find.textContaining('Amina Shah'), findsOneWidget);
    expect(find.text('Emergency: help requested'), findsOneWidget);
    expect(find.textContaining('CALL FOR HELP'), findsOneWidget);
    expect(find.text('Delivery not recorded'), findsOneWidget);
    expect(find.text('Hospital acknowledgement'), findsOneWidget);
    expect(find.text('Not acknowledged'), findsOneWidget);
    expect(find.text('No response updates recorded'), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Acknowledge incident'),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Acknowledged'), findsNothing);

    await tester.tap(find.text('‹  Hospital dashboard'));
    await tester.pumpAndSettle();
    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-102');
    expect(find.textContaining('Omar Farid'), findsOneWidget);
    expect(find.text('Emergency: no response'), findsOneWidget);
    expect(find.textContaining('confirmation period expired'), findsOneWidget);
  });

  testWidgets('Acknowledge retains actor and time after navigation', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalDashboard(tester);
    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-101');

    expect(find.text('Hospital acknowledgement'), findsOneWidget);
    expect(find.text('Not acknowledged'), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Acknowledge incident'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Acknowledge incident'));
    await tester.pumpAndSettle();
    expect(
      find.text('Acknowledgement saved for this demo session.'),
      findsOneWidget,
    );
    await clearSnackBars(tester);

    expect(find.text('Not acknowledged'), findsNothing);
    expect(find.text('Acknowledged'), findsWidgets);
    expect(find.text(kDemoIncidentStaffAccountId), findsOneWidget);
    final acknowledgementTimes = find
        .textContaining('UTC')
        .evaluate()
        .map((element) => (element.widget as Text).data!)
        .where((text) => text != '2026-09-22 09:15 UTC')
        .toList();
    expect(acknowledgementTimes, hasLength(1));
    final recordedTime = acknowledgementTimes.single;

    final acknowledgedButton = find.widgetWithText(
      FilledButton,
      'Acknowledged',
    );
    expect(acknowledgedButton, findsOneWidget);
    expect(tester.widget<FilledButton>(acknowledgedButton).onPressed, isNull);
    expect(
      find.widgetWithText(FilledButton, 'Acknowledge incident'),
      findsNothing,
    );

    await tester.tap(find.text('‹  Hospital dashboard'));
    await tester.pumpAndSettle();
    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-101');

    expect(find.text('Hospital acknowledgement'), findsOneWidget);
    expect(find.text('Not acknowledged'), findsNothing);
    expect(find.text('Acknowledged'), findsWidgets);
    expect(find.text(kDemoIncidentStaffAccountId), findsOneWidget);
    expect(find.text(recordedTime), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Acknowledged'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('Save update appears in history and survives reopen', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalDashboard(tester);
    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-102');

    await tester.ensureVisible(find.text('Record response update'));
    await tester.tap(
      find.widgetWithText(FilledButton, 'Record response update'),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byType(DropdownButtonFormField<HospitalResponseStatus>),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preparing Response').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(
        TextFormField,
        'Enter the action taken or the current response information.',
      ),
      'Team assembling',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save response update'));
    await tester.pumpAndSettle();
    expect(
      find.text('Response update saved for this demo session.'),
      findsOneWidget,
    );
    await clearSnackBars(tester);

    expect(find.text('Preparing Response'), findsOneWidget);
    expect(find.text('Team assembling'), findsOneWidget);
    expect(find.textContaining(kDemoIncidentStaffAccountId), findsOneWidget);
    expect(find.text('Not acknowledged'), findsOneWidget);

    await tester.tap(find.text('‹  Hospital dashboard'));
    await tester.pumpAndSettle();
    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-102');
    expect(find.text('Preparing Response'), findsOneWidget);
    expect(find.text('Team assembling'), findsOneWidget);
    expect(find.text('Not acknowledged'), findsOneWidget);
  });

  testWidgets('Acknowledged status stays consistent with acknowledgement', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalDashboard(tester);
    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-101');

    await tester.tap(
      find.widgetWithText(FilledButton, 'Record response update'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byType(DropdownButtonFormField<HospitalResponseStatus>),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Acknowledged').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save response update'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);

    expect(find.textContaining(kDemoIncidentStaffAccountId), findsWidgets);
    expect(find.text('Acknowledged'), findsWidgets);
    expect(find.text('Not acknowledged'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Acknowledged'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'Double save of unchanged submission does not duplicate history',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());
      await openHospitalDashboard(tester);
      await openLiveIncident(tester, incidentId: 'DEMO-HOSP-101');

      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Record response update'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Record response update'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byType(DropdownButtonFormField<HospitalResponseStatus>),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unable to Respond').last);
      await tester.pumpAndSettle();

      final save = find.widgetWithText(FilledButton, 'Save response update');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump();
      await tester.tap(save, warnIfMissed: false);
      await tester.pumpAndSettle();
      await clearSnackBars(tester);

      expect(find.text('Unable to Respond'), findsOneWidget);
    },
  );

  testWidgets('Cancel does not append a response update', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalDashboard(tester);
    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-102');

    await tester.tap(
      find.widgetWithText(FilledButton, 'Record response update'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byType(DropdownButtonFormField<HospitalResponseStatus>),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ambulance Dispatched').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Emergency details'), findsOneWidget);
    expect(find.text('Ambulance Dispatched'), findsNothing);
    expect(find.text('No response updates recorded'), findsOneWidget);
  });

  testWidgets('Reason and delivery remain unchanged after hospital actions', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalDashboard(tester);
    await openLiveIncident(tester, incidentId: 'DEMO-HOSP-101');

    await tester.tap(find.widgetWithText(FilledButton, 'Acknowledge incident'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Record response update'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byType(DropdownButtonFormField<HospitalResponseStatus>),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preparing Response').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save response update'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);

    expect(find.text('Emergency: help requested'), findsOneWidget);
    expect(find.textContaining('EMERGENCY_USER_REQUESTED'), findsOneWidget);
    expect(find.text('Delivery not recorded'), findsOneWidget);
  });

  testWidgets('Hospital incident screens fit narrow width with enlarged text', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await tester.pumpWidget(const EfrpsApp());
    await clearSnackBars(tester);
    final preview = find.text('Development preview: Hospital dashboard');
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.textContaining('DEMO-HOSP-101'));
    await tester.tap(find.textContaining('DEMO-HOSP-101'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Record response update'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.widgetWithText(FilledButton, 'Record response update'),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save response update'));
    expect(tester.takeException(), isNull);
  });
}
