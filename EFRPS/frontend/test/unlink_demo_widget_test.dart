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
  messenger?.hideCurrentSnackBar();
  await tester.pump();
  // Allow any already-showing snackbar animation to finish.
  await tester.pump(const Duration(seconds: 4));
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

Future<void> establishActiveLinkWithNadia(WidgetTester tester) async {
  await openPatientDashboardPreview(tester);
  await openManageCaretakerLinks(tester);
  await clearSnackBars(tester);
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
  await tester.tap(find.text('Link requests'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(kDemoLinkPatient.displayName));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Accept request'));
  await tester.pumpAndSettle();
  await clearSnackBars(tester);
  await tester.tap(find.text('‹  Link requests'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('‹  Caretaker dashboard'));
  await tester.pumpAndSettle();
  expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
  await returnToSignIn(tester);
}

Future<void> requestUnlinkAsPatient(WidgetTester tester) async {
  await openPatientDashboardPreview(tester);
  await openManageCaretakerLinks(tester);
  expect(find.text('Active caretaker link'), findsOneWidget);
  expect(find.text('Request unlink'), findsOneWidget);
  await tester.ensureVisible(find.text('Request unlink'));
  await tester.tap(find.text('Request unlink'));
  await tester.pumpAndSettle();
  expect(find.text('Unlink request sent.'), findsOneWidget);
  expect(
    find.text('Unlink request pending caretaker approval'),
    findsOneWidget,
  );
  expect(find.text('Active caretaker link'), findsOneWidget);
  expect(find.text('Request unlink'), findsNothing);
  await clearSnackBars(tester);
}

void main() {
  testWidgets(
    'Active link stays visible on both sides while unlink is pending',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());
      await establishActiveLinkWithNadia(tester);
      await requestUnlinkAsPatient(tester);

      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      await returnToSignIn(tester);

      await openCaretakerDashboardPreview(tester);
      expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
      expect(find.text('Link status: Active'), findsOneWidget);

      await tester.tap(find.text('Unlink requests'));
      await tester.pumpAndSettle();
      expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
      expect(find.text('Status: Pending'), findsOneWidget);
      expect(find.text('Hassan Ali'), findsNothing);
    },
  );

  testWidgets('Replacement caretaker request is blocked while unlink pending', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await requestUnlinkAsPatient(tester);

    expect(find.text('Send link request'), findsNothing);
    expect(find.text('Find a caretaker'), findsNothing);
    expect(
      find.textContaining('cannot send a replacement request'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Caretaker rejects unlink, link stays, patient can request again',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());
      await establishActiveLinkWithNadia(tester);
      await requestUnlinkAsPatient(tester);
      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      await returnToSignIn(tester);

      await openCaretakerDashboardPreview(tester);
      await tester.tap(find.text('Unlink requests'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(kDemoLinkPatient.displayName));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'Reject request'));
      await tester.pumpAndSettle();
      expect(find.text('Unlink request rejected.'), findsOneWidget);
      expect(find.text('Request status: Rejected'), findsOneWidget);
      expect(find.text('Relationship: Linked'), findsOneWidget);

      await tester.tap(find.text('‹  Unlink requests'));
      await tester.pumpAndSettle();
      expect(find.text('No unlink requests available'), findsOneWidget);

      await tester.tap(find.text('‹  Caretaker dashboard'));
      await tester.pumpAndSettle();
      expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
      expect(find.text('Link status: Active'), findsOneWidget);

      await returnToSignIn(tester);
      await openPatientDashboardPreview(tester);
      await openManageCaretakerLinks(tester);
      expect(find.text('Active caretaker link'), findsOneWidget);
      expect(
        find.textContaining('unlink request was rejected'),
        findsOneWidget,
      );
      expect(find.text('Request unlink'), findsOneWidget);

      await tester.tap(find.text('Request unlink'));
      await tester.pumpAndSettle();
      expect(
        find.text('Unlink request pending caretaker approval'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Caretaker approves unlink, patient leaves list and can link again',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());
      await establishActiveLinkWithNadia(tester);
      await requestUnlinkAsPatient(tester);
      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      await returnToSignIn(tester);

      await openCaretakerDashboardPreview(tester);
      await tester.tap(find.text('Unlink requests'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(kDemoLinkPatient.displayName));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Approve unlink'));
      await tester.pumpAndSettle();
      expect(find.text('Unlink request approved.'), findsOneWidget);
      expect(find.text('Request status: Approved'), findsOneWidget);
      expect(find.text('Relationship: Ended'), findsOneWidget);

      await tester.tap(find.text('‹  Unlink requests'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('‹  Caretaker dashboard'));
      await tester.pumpAndSettle();
      expect(find.text('No linked patients yet'), findsOneWidget);
      expect(find.text(kDemoLinkPatient.displayName), findsNothing);

      await returnToSignIn(tester);
      await openPatientDashboardPreview(tester);
      await openManageCaretakerLinks(tester);
      expect(find.textContaining('has ended'), findsOneWidget);
      expect(find.text('Send link request'), findsOneWidget);
      expect(find.text('Active caretaker link'), findsNothing);

      await tester.tap(find.text(kDemoPreviewCaretaker.displayName));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Send link request'));
      await tester.pumpAndSettle();
      expect(find.text('Link request pending'), findsOneWidget);
    },
  );

  testWidgets('Live unlink list stays separate from sample Hassan fixture', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await requestUnlinkAsPatient(tester);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openCaretakerDashboardPreview(tester);
    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();

    expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
    expect(find.text('Hassan Ali'), findsNothing);
    expect(
      find.text('Development preview: Sample unlink request'),
      findsOneWidget,
    );

    await tester.tap(find.text('Development preview: Sample unlink request'));
    await tester.pumpAndSettle();
    expect(find.text('Hassan Ali'), findsOneWidget);
    expect(find.text('Preview — fictional unlink request'), findsOneWidget);
    expect(find.text('Request status: Pending'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Approve unlink'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Preview only. Approving unlink requests is not connected yet.',
      ),
      findsOneWidget,
    );
    expect(find.text('Request status: Pending'), findsOneWidget);

    await tester.tap(find.text('‹  Unlink requests'));
    await tester.pumpAndSettle();
    // Live Bilal pending request is unchanged by the sample review.
    expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
    expect(find.text('Hassan Ali'), findsNothing);
  });

  testWidgets('Unlink pending state survives role-preview switching', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await requestUnlinkAsPatient(tester);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openCaretakerDashboardPreview(tester);
    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();
    expect(find.text(kDemoLinkPatient.displayName), findsOneWidget);
    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    await returnToSignIn(tester);

    await openPatientDashboardPreview(tester);
    await openManageCaretakerLinks(tester);
    expect(
      find.text('Unlink request pending caretaker approval'),
      findsOneWidget,
    );
    expect(find.text('Active caretaker link'), findsOneWidget);
  });

  testWidgets('Unlink screens fit narrow width with enlarged text', (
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

    await tester.pumpWidget(const EfrpsApp());
    await establishActiveLinkWithNadia(tester);
    await clearSnackBars(tester);

    await tester.binding.setSurfaceSize(const Size(320, 560));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await clearSnackBars(tester);
    final patientPreview = find.text('Development preview: Patient dashboard');
    await tester.ensureVisible(patientPreview);
    await tester.tap(patientPreview);
    await tester.pumpAndSettle();
    await clearSnackBars(tester);

    final manageLinks = find.text('Manage caretaker links');
    await tester.scrollUntilVisible(
      manageLinks,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(manageLinks);
    await tester.pumpAndSettle();

    final requestUnlink = find.text('Request unlink');
    await tester.ensureVisible(requestUnlink);
    await tester.tap(requestUnlink);
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    expect(
      find.text('Unlink request pending caretaker approval'),
      findsOneWidget,
    );
    expect(
      tester
          .getRect(find.text('Unlink request pending caretaker approval'))
          .bottom,
      lessThanOrEqualTo(560),
    );
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);

    final backDashboard = find.text('‹  Dashboard');
    await tester.scrollUntilVisible(
      backDashboard,
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(backDashboard);
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    final backSignIn = find.text('‹  Back to sign in');
    await tester.scrollUntilVisible(
      backSignIn,
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(backSignIn);
    await tester.pumpAndSettle();

    final caretakerPreview = find.text(
      'Development preview: Caretaker dashboard',
    );
    await tester.ensureVisible(caretakerPreview);
    await tester.tap(caretakerPreview);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Unlink requests'));
    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(kDemoLinkPatient.displayName));
    await tester.tap(find.text(kDemoLinkPatient.displayName));
    await tester.pumpAndSettle();

    final approve = find.widgetWithText(FilledButton, 'Approve unlink');
    await tester.ensureVisible(approve);
    expect(tester.getRect(approve).bottom, lessThanOrEqualTo(560));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });
}
