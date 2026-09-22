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

Future<void> openProfile(WidgetTester tester) async {
  await clearSnackBars(tester);
  final profile = find.text('Profile');
  await tester.ensureVisible(profile);
  await tester.tap(profile);
  await tester.pumpAndSettle();
  expect(find.text('Profile'), findsWidgets);
  expect(find.textContaining('in-memory profile'), findsOneWidget);
}

Finder nameField() =>
    find.widgetWithText(TextFormField, 'Enter your full name');

Finder contactNameField() =>
    find.widgetWithText(TextFormField, 'Enter contact full name');

Finder contactNumberField() =>
    find.widgetWithText(TextFormField, 'Enter contact number');

void main() {
  testWidgets(
    'Profile opens, validates, save survives reopen, cancel discards',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());
      await openPatientDashboardPreview(tester);
      await openProfile(tester);

      expect(find.text(kDemoLinkPatient.email), findsOneWidget);
      expect(
        find.text('Account email cannot be changed here.'),
        findsOneWidget,
      );

      await tester.enterText(nameField(), '   ');
      await tester.pump();
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save profile'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
      await tester.pumpAndSettle();
      expect(find.text('Full name is required.'), findsOneWidget);

      await tester.enterText(nameField(), 'Bilal A.');
      await tester.pump();
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save profile'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
      await tester.pumpAndSettle();
      expect(find.text('Saved for this demo session.'), findsOneWidget);
      await clearSnackBars(tester);

      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bilal A. demo patient'), findsOneWidget);

      await openProfile(tester);
      expect(nameField(), findsOneWidget);
      expect(
        (tester.widget<TextFormField>(nameField()).controller?.text),
        'Bilal A.',
      );

      await tester.enterText(nameField(), 'Should Discard');
      await tester.pump();
      await tester.ensureVisible(
        find.widgetWithText(OutlinedButton, 'Cancel profile edits'),
      );
      await tester.tap(
        find.widgetWithText(OutlinedButton, 'Cancel profile edits'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Profile edits discarded.'), findsOneWidget);
      expect(
        (tester.widget<TextFormField>(nameField()).controller?.text),
        'Bilal A.',
      );
      await clearSnackBars(tester);

      await tester.enterText(nameField(), 'Should Not Persist');
      await tester.tap(find.text('‹  Dashboard'));
      await tester.pumpAndSettle();
      await openProfile(tester);
      expect(
        (tester.widget<TextFormField>(nameField()).controller?.text),
        'Bilal A.',
      );
    },
  );

  testWidgets('Emergency contact add edit remove and cancelled removal', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);
    await openProfile(tester);

    expect(find.text('No emergency contacts yet.'), findsOneWidget);

    await tester.ensureVisible(find.text('Add emergency contact'));
    await tester.tap(
      find.widgetWithText(FilledButton, 'Add emergency contact'),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    expect(find.text('Contact full name is required.'), findsOneWidget);

    await tester.enterText(contactNameField(), 'Sara Ahmed');
    await tester.enterText(contactNumberField(), '123');
    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a contact number with 7 to 15 digits.'),
      findsOneWidget,
    );

    await tester.enterText(contactNumberField(), '03001234567');
    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    expect(find.text('Saved for this demo session.'), findsOneWidget);
    await clearSnackBars(tester);
    expect(find.text('Sara Ahmed'), findsOneWidget);
    expect(find.text('03001234567'), findsOneWidget);

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(contactNameField(), 'Sara A.');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Sara Ahmed'), findsOneWidget);
    expect(find.text('Sara A.'), findsNothing);

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(contactNameField(), 'Sara A.');
    await tester.enterText(contactNumberField(), '03007654321');
    await tester.tap(find.widgetWithText(FilledButton, 'Save contact'));
    await tester.pumpAndSettle();
    await clearSnackBars(tester);
    expect(find.text('Sara A.'), findsOneWidget);
    expect(find.text('03007654321'), findsOneWidget);

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Remove emergency contact?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Contact left unchanged.'), findsOneWidget);
    expect(find.text('Sara A.'), findsOneWidget);
    await clearSnackBars(tester);

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Remove').last);
    await tester.pumpAndSettle();
    expect(find.text('Saved for this demo session.'), findsOneWidget);
    expect(find.text('No emergency contacts yet.'), findsOneWidget);
  });

  testWidgets('Profile name change stays visible after role-preview switch', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);
    await openProfile(tester);
    await tester.enterText(nameField(), 'Bilal Updated');
    await tester.pump();
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Save profile'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save profile'));
    await tester.pumpAndSettle();
    expect(find.text('Saved for this demo session.'), findsOneWidget);
    await clearSnackBars(tester);
    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    final caretaker = find.text('Development preview: Caretaker dashboard');
    await tester.ensureVisible(caretaker);
    await tester.tap(caretaker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    await openPatientDashboardPreview(tester);
    expect(find.textContaining('Bilal Updated demo patient'), findsOneWidget);
    await openProfile(tester);
    expect(
      (tester.widget<TextFormField>(nameField()).controller?.text),
      'Bilal Updated',
    );
  });

  testWidgets('Profile screens fit narrow width with enlarged text', (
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
    final preview = find.text('Development preview: Patient dashboard');
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    await clearSnackBars(tester);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Add emergency contact'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.widgetWithText(FilledButton, 'Add emergency contact'),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save contact'));
    expect(tester.takeException(), isNull);
  });
}
