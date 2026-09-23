import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/core/links/demo_link_accounts.dart';
import 'package:efrps_mobile/core/links/development_link_demo.dart';
import 'package:efrps_mobile/features/caretaker/presentation/linked_patient_live_summary_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_dashboard_screen.dart';

Future<void> useTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 2200));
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

Future<void> openPatientDashboardPreview(WidgetTester tester) async {
  await useTallSurface(tester);
  await clearSnackBars(tester);
  final preview = find.text('Development preview: Patient dashboard');
  await tester.ensureVisible(preview);
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> openCaretakerDashboardPreview(WidgetTester tester) async {
  await useTallSurface(tester);
  await clearSnackBars(tester);
  final preview = find.text('Development preview: Caretaker dashboard');
  await tester.ensureVisible(preview);
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> returnToSignIn(WidgetTester tester) async {
  await clearSnackBars(tester);
  final back = find.text('‹  Back to sign in');
  await tester.ensureVisible(back);
  await tester.tap(back);
  await tester.pumpAndSettle();
}

Future<void> establishActiveLinkWithNadia(WidgetTester tester) async {
  await openPatientDashboardPreview(tester);
  final manageLinks = find.text('Manage caretaker links');
  await tester.ensureVisible(manageLinks);
  await tester.tap(manageLinks);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(kDemoPreviewCaretaker.displayName));
  await tester.tap(find.text(kDemoPreviewCaretaker.displayName));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Send link request'));
  await tester.pumpAndSettle();
  await clearSnackBars(tester);
  await tester.tap(find.text('‹  Dashboard'));
  await tester.pumpAndSettle();
  await returnToSignIn(tester);

  await openCaretakerDashboardPreview(tester);
  await tester.ensureVisible(find.text('Link requests'));
  await tester.tap(find.text('Link requests'));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining(kDemoLinkPatient.displayName).first);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Accept request'));
  await tester.pumpAndSettle();
  await clearSnackBars(tester);
  await tester.tap(find.text('‹  Link requests'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('‹  Caretaker dashboard'));
  await tester.pumpAndSettle();
  await returnToSignIn(tester);
}

Future<void> returnFromUnlinkReview(WidgetTester tester) async {
  await tester.tap(find.text('‹  Unlink requests'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('‹  Caretaker dashboard'));
  await tester.pumpAndSettle();
}

Future<void> openBilalSummary(WidgetTester tester) async {
  await openCaretakerDashboardPreview(tester);
  final card = find.text(kDemoLinkPatient.displayName);
  await tester.ensureVisible(card);
  await tester.tap(card);
  await tester.pumpAndSettle();
}

void expectEmptyRecordScreen(WidgetTester tester, {required String title}) {
  expect(find.text(title), findsWidgets);
  expect(
    find.text('Viewing records for ${kDemoLinkPatient.displayName}'),
    findsOneWidget,
  );
  expect(find.textContaining('EFRPS_DEMO_PATIENT_001'), findsNothing);
  expect(find.textContaining('34'), findsNothing);
  expect(find.textContaining('SITTING'), findsNothing);
}

void main() {
  testWidgets('Nadia opens Bilal summary and three empty record views', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await openBilalSummary(tester);

    expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
    expect(find.textContaining('Viewing as Nadia Khan'), findsOneWidget);
    expect(find.text('Link status: Active'), findsOneWidget);
    expect(find.text('Unavailable'), findsAtLeastNWidgets(3));
    expect(find.text('No assessment available'), findsOneWidget);
    expect(find.textContaining('34'), findsNothing);
    expect(find.text('Zainab Khan'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Refresh summary'));
    await tester.pumpAndSettle();
    expect(find.text('Local demo records refreshed.'), findsOneWidget);
    await clearSnackBars(tester);

    await tester.ensureVisible(find.text('Activity history'));
    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    expectEmptyRecordScreen(tester, title: 'Activity history');
    expect(find.text('No activity records yet'), findsOneWidget);
    await tester.tap(find.text('‹  Linked patient'));
    await tester.pumpAndSettle();
    expect(find.text('Link status: Active'), findsOneWidget);

    await tester.ensureVisible(find.text('Risk assessment'));
    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expectEmptyRecordScreen(tester, title: 'Risk assessment');
    expect(find.text('No assessment available'), findsAtLeastNWidgets(1));
    await tester.tap(find.text('‹  Linked patient'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Emergency Incident Log'));
    await tester.tap(find.text('Emergency Incident Log'));
    await tester.pumpAndSettle();
    expectEmptyRecordScreen(tester, title: 'Emergency Incident Log');
    expect(find.text('No incident records available'), findsOneWidget);
    await tester.tap(find.text('‹  Linked patient'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Caretaker dashboard'), findsOneWidget);
    expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
  });

  testWidgets('Unknown patient and ended link are denied on live summary', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await tester.pumpWidget(
      const MaterialApp(
        home: LinkedPatientLiveSummaryScreen(
          patientId: 'unknown-patient',
          caretakerId: 'demo-caretaker-nadia',
        ),
      ),
    );
    expect(find.text('Patient records unavailable'), findsOneWidget);

    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await openPatientDashboardPreview(tester);
    final manage = find.text('Manage caretaker links');
    await tester.ensureVisible(manage);
    await tester.tap(manage);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Request unlink'));
    await tester.tap(find.text('Request unlink'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openBilalSummary(tester);
    expect(find.text('Link status: Active'), findsOneWidget);
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Unlink requests'));
    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(kDemoLinkPatient.displayName).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Approve unlink'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    await returnFromUnlinkReview(tester);

    expect(find.text('No linked patients yet'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(
        home: LinkedPatientLiveSummaryScreen(
          patientId: 'demo-patient-bilal',
          caretakerId: 'demo-caretaker-nadia',
        ),
      ),
    );
    expect(find.text('Patient records unavailable'), findsOneWidget);
    expect(find.text('No activity records yet'), findsNothing);
  });

  testWidgets('Pending unlink keeps record access; approval revokes it', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await openPatientDashboardPreview(tester);
    final manage = find.text('Manage caretaker links');
    await tester.ensureVisible(manage);
    await tester.tap(manage);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Request unlink'));
    await tester.tap(find.text('Request unlink'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openBilalSummary(tester);
    await tester.ensureVisible(find.text('Activity history'));
    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    expect(find.text('No activity records yet'), findsOneWidget);
    await tester.tap(find.text('‹  Linked patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Unlink requests'));
    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(kDemoLinkPatient.displayName).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Reject request'));
    await tester.tap(find.text('Reject request'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    await returnFromUnlinkReview(tester);

    final card = find.text(kDemoLinkPatient.displayName);
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('Link status: Active'), findsOneWidget);
    await tester.ensureVisible(find.text('Risk assessment'));
    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expect(find.text('No assessment available'), findsAtLeastNWidgets(1));
    await tester.tap(find.text('‹  Linked patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openPatientDashboardPreview(tester);
    await tester.ensureVisible(find.text('Manage caretaker links'));
    await tester.tap(find.text('Manage caretaker links'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Request unlink'));
    await tester.tap(find.text('Request unlink'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openBilalSummary(tester);
    await tester.ensureVisible(find.text('Emergency Incident Log'));
    await tester.tap(find.text('Emergency Incident Log'));
    await tester.pumpAndSettle();
    expect(find.text('No incident records available'), findsOneWidget);

    await tester.tap(find.text('‹  Linked patient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Unlink requests'));
    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(kDemoLinkPatient.displayName).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Approve unlink'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    await returnFromUnlinkReview(tester);
    expect(find.text('No linked patients yet'), findsOneWidget);
  });

  testWidgets('Approved unlink revokes an already open record view', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await openBilalSummary(tester);
    await tester.ensureVisible(find.text('Activity history'));
    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    expect(find.text('No activity records yet'), findsOneWidget);

    final demo = DevelopmentLinkDemo.of(
      tester.element(find.text('Activity history').first),
    );
    final pending = demo.linkService.pendingUnlinkForPatient(
      kDemoLinkPatient.id,
    );
    expect(pending, isNull);
    final unlink = demo.linkService.requestUnlink(
      actorPatientId: kDemoLinkPatient.id,
    );
    await tester.pumpAndSettle();
    expect(find.text('No activity records yet'), findsOneWidget);

    demo.linkService.approveUnlink(
      actorCaretakerId: kDemoPreviewCaretaker.id,
      requestId: unlink.requestId,
    );
    await tester.pumpAndSettle();
    expect(find.text('Patient records unavailable'), findsOneWidget);
    expect(find.text('No activity records yet'), findsNothing);
    expect(find.textContaining('SITTING'), findsNothing);
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Caretaker dashboard'), findsOneWidget);
  });

  testWidgets('Patient and sample routes stay intact beside live records', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await openBilalSummary(tester);
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();

    final sample = find.text('Development preview: Sample linked patient');
    await tester.ensureVisible(sample);
    await tester.tap(sample);
    await tester.pumpAndSettle();
    expect(find.text('Zainab Khan'), findsOneWidget);
    expect(find.text('Preview — fictional linked patient'), findsOneWidget);
    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Preview only. Activity history retrieval is not connected yet.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await tester.pumpWidget(const MaterialApp(home: PatientDashboardScreen()));
    expect(find.text('Wearable disconnected'), findsOneWidget);
    await tester.ensureVisible(find.text('Activity history'));
    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    expect(find.text('No activity records yet'), findsOneWidget);
    expect(find.text('Viewing records for Bilal Ahmed'), findsNothing);
  });

  testWidgets('Live summary and empty records fit a narrow enlarged layout', (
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
    await establishActiveLinkWithNadia(tester);
    await openBilalSummary(tester);
    final activity = find.text('Activity history');
    await tester.ensureVisible(activity);
    expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });
}
