import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/core/links/demo_link_accounts.dart';

Future<void> useTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 1800));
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
  await tester.pumpAndSettle();
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> openCaretakerDashboardPreview(WidgetTester tester) async {
  await useTallSurface(tester);
  await clearSnackBars(tester);
  final preview = find.text('Development preview: Caretaker dashboard');
  await tester.ensureVisible(preview);
  await tester.pumpAndSettle();
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> returnToSignIn(WidgetTester tester) async {
  await clearSnackBars(tester);
  final back = find.text('‹  Back to sign in');
  await tester.ensureVisible(back);
  await tester.tap(back);
  await tester.pumpAndSettle();
  expect(find.text('Welcome back'), findsOneWidget);
}

Future<void> openManageCaretakerLinks(WidgetTester tester) async {
  await clearSnackBars(tester);
  final manageLinks = find.text('Manage caretaker links');
  await tester.scrollUntilVisible(
    manageLinks,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(manageLinks);
  await tester.pumpAndSettle();
}

Future<void> sendLinkToNadia(WidgetTester tester) async {
  await openManageCaretakerLinks(tester);
  await clearSnackBars(tester);
  await tester.ensureVisible(find.text(kDemoPreviewCaretaker.displayName));
  await tester.tap(find.text(kDemoPreviewCaretaker.displayName));
  await tester.pumpAndSettle();
  await tester.ensureVisible(
    find.widgetWithText(FilledButton, 'Send link request'),
  );
  await tester.tap(find.widgetWithText(FilledButton, 'Send link request'));
  await tester.pumpAndSettle();
  expect(find.text('Link request sent.'), findsOneWidget);
  expect(find.text('Link request pending'), findsOneWidget);
  expect(find.text('Status: Pending'), findsOneWidget);
  await clearSnackBars(tester);
}

void main() {
  testWidgets(
    'Patient sends link, caretaker accepts, both sides show the link',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());

      await openPatientDashboardPreview(tester);
      await sendLinkToNadia(tester);

      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      await returnToSignIn(tester);

      await openCaretakerDashboardPreview(tester);
      expect(
        find.textContaining(kDemoPreviewCaretaker.displayName),
        findsWidgets,
      );
      expect(find.text('No linked patients yet'), findsOneWidget);

      await tester.ensureVisible(find.text('Link requests'));
      await tester.tap(find.text('Link requests'));
      await tester.pumpAndSettle();

      expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
      expect(find.text('Status: Pending'), findsOneWidget);
      expect(find.text('Fatima Noor'), findsNothing);

      await tester.tap(find.text(kDemoLinkPatient.displayName));
      await tester.pumpAndSettle();
      expect(find.text('Request status: Pending'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Accept request'));
      await tester.pumpAndSettle();
      expect(find.text('Link request accepted.'), findsOneWidget);
      expect(find.text('Request status: Accepted'), findsOneWidget);

      await tester.tap(find.text('‹  Link requests'));
      await tester.pumpAndSettle();
      expect(find.text('No link requests available'), findsOneWidget);
      expect(find.text(kDemoLinkPatient.displayName), findsNothing);

      await tester.tap(find.text('‹  Caretaker dashboard'));
      await tester.pumpAndSettle();
      expect(find.text('No linked patients yet'), findsNothing);
      expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
      expect(find.text('Link status: Active'), findsOneWidget);
      expect(find.textContaining('34'), findsNothing);
      expect(find.textContaining('Walking'), findsNothing);

      await returnToSignIn(tester);
      await openPatientDashboardPreview(tester);
      await openManageCaretakerLinks(tester);

      expect(find.text('Active caretaker link'), findsOneWidget);
      expect(find.text(kDemoPreviewCaretaker.displayName), findsOneWidget);
      expect(find.text('Status: Accepted'), findsOneWidget);
      expect(find.text('Send link request'), findsNothing);
    },
  );

  testWidgets(
    'Rejection lets the patient request again and keeps dashboard unlinked',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());

      await openPatientDashboardPreview(tester);
      await sendLinkToNadia(tester);
      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      await returnToSignIn(tester);

      await openCaretakerDashboardPreview(tester);
      await tester.tap(find.text('Link requests'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(kDemoLinkPatient.displayName));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'Reject request'));
      await tester.pumpAndSettle();
      expect(find.text('Link request rejected.'), findsOneWidget);
      expect(find.text('Request status: Rejected'), findsOneWidget);

      await tester.tap(find.text('‹  Link requests'));
      await tester.pumpAndSettle();
      expect(find.text('No link requests available'), findsOneWidget);

      await tester.tap(find.text('‹  Caretaker dashboard'));
      await tester.pumpAndSettle();
      expect(find.text('No linked patients yet'), findsOneWidget);
      expect(find.text(kDemoLinkPatient.displayName), findsNothing);

      await returnToSignIn(tester);
      await openPatientDashboardPreview(tester);
      await openManageCaretakerLinks(tester);

      expect(
        find.textContaining('was rejected. You may select a caretaker'),
        findsOneWidget,
      );
      expect(find.text('Send link request'), findsOneWidget);
      expect(find.text('Link request pending'), findsNothing);
      expect(find.text('Active caretaker link'), findsNothing);

      await tester.tap(find.text(kDemoPreviewCaretaker.displayName));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Send link request'));
      await tester.pumpAndSettle();
      expect(find.text('Link request sent.'), findsOneWidget);
      expect(find.text('Link request pending'), findsOneWidget);
    },
  );

  testWidgets(
    'Pending link state survives navigation and role-preview switching',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());

      await openPatientDashboardPreview(tester);
      await sendLinkToNadia(tester);
      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      await returnToSignIn(tester);

      await openCaretakerDashboardPreview(tester);
      await tester.tap(find.text('Link requests'));
      await tester.pumpAndSettle();
      expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
      await tester.tap(find.text('‹  Caretaker dashboard'));
      await tester.pumpAndSettle();
      await returnToSignIn(tester);

      await openPatientDashboardPreview(tester);
      await openManageCaretakerLinks(tester);
      expect(find.text('Link request pending'), findsOneWidget);
      expect(find.text(kDemoPreviewCaretaker.displayName), findsOneWidget);
      expect(find.text('Send link request'), findsNothing);
    },
  );

  testWidgets('Link requests are scoped to the addressed caretaker', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openPatientDashboardPreview(tester);
    await openManageCaretakerLinks(tester);

    await tester.tap(find.text('Farooq Iqbal'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Send link request'));
    await tester.pumpAndSettle();
    expect(find.text('Link request pending'), findsOneWidget);
    expect(find.text('Farooq Iqbal'), findsOneWidget);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openCaretakerDashboardPreview(tester);
    expect(
      find.textContaining('viewing as ${kDemoPreviewCaretaker.displayName}'),
      findsOneWidget,
    );
    await tester.tap(find.text('Link requests'));
    await tester.pumpAndSettle();

    expect(find.text('No link requests available'), findsOneWidget);
    expect(find.text(kDemoLinkPatient.displayName), findsNothing);
    expect(find.text('Farooq Iqbal'), findsNothing);
    expect(
      find.text('Development preview: Sample link request'),
      findsOneWidget,
    );
  });

  testWidgets('Pending and active states prevent replacement requests', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openPatientDashboardPreview(tester);
    await sendLinkToNadia(tester);
    expect(find.text('Send link request'), findsNothing);
    expect(find.textContaining('cannot send another request'), findsOneWidget);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openCaretakerDashboardPreview(tester);
    await tester.tap(find.text('Link requests'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(kDemoLinkPatient.displayName));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Accept request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Link requests'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openPatientDashboardPreview(tester);
    await openManageCaretakerLinks(tester);
    expect(find.text('Active caretaker link'), findsOneWidget);
    expect(find.text('Send link request'), findsNothing);
    expect(
      find.textContaining('replacement request is not available'),
      findsOneWidget,
    );
  });

  testWidgets('Connected link screens fit narrow width with enlarged text', (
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

    final patientPreview = find.text('Development preview: Patient dashboard');
    await tester.ensureVisible(patientPreview);
    await tester.pumpAndSettle();
    await tester.tap(patientPreview);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Manage caretaker links'));
    await tester.tap(find.text('Manage caretaker links'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text(kDemoPreviewCaretaker.displayName));
    await tester.tap(find.text(kDemoPreviewCaretaker.displayName));
    await tester.pumpAndSettle();
    final sendButton = find.widgetWithText(FilledButton, 'Send link request');
    await tester.ensureVisible(sendButton);
    await tester.tap(sendButton);
    await tester.pumpAndSettle();

    expect(find.text('Link request pending'), findsOneWidget);
    expect(
      tester.getRect(find.text('Status: Pending')).bottom,
      lessThanOrEqualTo(480),
    );
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);

    await clearSnackBars(tester);
    final backDashboard = find.text('‹  Dashboard');
    await tester.scrollUntilVisible(
      backDashboard,
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(backDashboard);
    await tester.pumpAndSettle();

    final backSignIn = find.text('‹  Back to sign in');
    await tester.scrollUntilVisible(
      backSignIn,
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(backSignIn);
    await tester.pumpAndSettle();

    final caretakerPreview = find.text(
      'Development preview: Caretaker dashboard',
    );
    await tester.ensureVisible(caretakerPreview);
    await tester.tap(caretakerPreview);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Link requests'));
    await tester.tap(find.text('Link requests'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(kDemoLinkPatient.displayName));
    await tester.tap(find.text(kDemoLinkPatient.displayName));
    await tester.pumpAndSettle();

    final accept = find.widgetWithText(FilledButton, 'Accept request');
    await tester.ensureVisible(accept);
    expect(tester.getRect(accept).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });
}
