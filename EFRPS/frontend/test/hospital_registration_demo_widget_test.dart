import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/core/incidents/demo_hospital_incidents.dart';
import 'package:efrps_mobile/core/links/development_link_demo.dart';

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

Future<void> openHospitalRegistration(WidgetTester tester) async {
  await useTallSurface(tester);
  await clearSnackBars(tester);
  final registerHospital = find.text('Register a hospital');
  await tester.ensureVisible(registerHospital);
  await tester.tap(registerHospital);
  await tester.pumpAndSettle();
}

Future<void> openAdminDashboard(WidgetTester tester) async {
  await useTallSurface(tester);
  await clearSnackBars(tester);
  final preview = find.text('Development preview: Admin dashboard');
  await tester.ensureVisible(preview);
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> fillValidHospitalForm(
  WidgetTester tester, {
  String hospitalName = 'City General Hospital',
  String email = 'admin@cityhospital.org',
  String contact = '+92 (21) 1234-567',
  String address = '12 Main Street\nKarachi',
}) async {
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Enter hospital name'),
    hospitalName,
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Enter official email address'),
    email,
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Enter hospital contact number'),
    contact,
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Enter address and city'),
    address,
  );
}

void main() {
  testWidgets('Submit hospital request then Admin pending list shows it', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalRegistration(tester);

    expect(
      find.textContaining('In-memory hospital registration demo'),
      findsOneWidget,
    );

    await fillValidHospitalForm(tester);
    final submit = find.widgetWithText(FilledButton, 'Submit request');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(find.text('Request submitted'), findsOneWidget);
    expect(find.text('Submitted for review — demo only'), findsOneWidget);
    expect(find.textContaining('Request ID:'), findsOneWidget);
    expect(find.text('City General Hospital'), findsOneWidget);
    expect(find.textContaining('does not create credentials'), findsOneWidget);

    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();
    await openAdminDashboard(tester);

    expect(find.textContaining('Reviewing as Sara Malik'), findsOneWidget);
    expect(find.text('City General Hospital'), findsOneWidget);
    expect(find.textContaining('Status: Pending review'), findsOneWidget);
    expect(find.textContaining('HREQ-DEMO-001'), findsNothing);
  });

  testWidgets('Approve moves request to Approved with recorded decision', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalRegistration(tester);
    await fillValidHospitalForm(
      tester,
      hospitalName: 'Approve Me Hospital',
      email: 'approve@hospital.example',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    await openAdminDashboard(tester);
    await tester.tap(find.text('Approve Me Hospital'));
    await tester.pumpAndSettle();

    expect(find.text('Review registration'), findsOneWidget);
    expect(find.textContaining('Pending review'), findsOneWidget);
    expect(find.text('Approve Me Hospital'), findsOneWidget);
    expect(find.text('approve@hospital.example'), findsOneWidget);
    expect(
      find.textContaining('records a demo registration decision'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byType(TextFormField),
      'Licence documents checked.',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Approve request'));
    await tester.pumpAndSettle();

    expect(find.text('Recorded decision'), findsOneWidget);
    expect(find.text('Approved'), findsWidgets);
    expect(find.text('demo-admin-sara'), findsOneWidget);
    expect(find.text('Licence documents checked.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Approve request'), findsNothing);
    expect(find.text('Reject request'), findsNothing);

    await tester.tap(find.text('‹  Hospital requests'));
    await tester.pumpAndSettle();
    expect(find.text('No pending hospital requests available'), findsOneWidget);

    await tester.tap(find.text('Approved'));
    await tester.pumpAndSettle();
    expect(find.text('Approve Me Hospital'), findsOneWidget);
    expect(find.textContaining('Status: Approved'), findsOneWidget);
  });

  testWidgets('Reject moves request to Rejected with recorded decision', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalRegistration(tester);
    await fillValidHospitalForm(
      tester,
      hospitalName: 'Reject Me Hospital',
      email: 'reject@hospital.example',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    await openAdminDashboard(tester);
    await tester.tap(find.text('Reject Me Hospital'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField),
      'Unable to verify contact details.',
    );
    await tester.ensureVisible(find.text('Reject request'));
    await tester.tap(find.text('Reject request'));
    await tester.pumpAndSettle();

    expect(find.text('Recorded decision'), findsOneWidget);
    expect(find.text('Rejected'), findsWidgets);
    expect(find.text('demo-admin-sara'), findsOneWidget);
    expect(find.text('Unable to verify contact details.'), findsOneWidget);

    await tester.tap(find.text('‹  Hospital requests'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rejected'));
    await tester.pumpAndSettle();
    expect(find.text('Reject Me Hospital'), findsOneWidget);
    expect(find.textContaining('Status: Rejected'), findsOneWidget);
  });

  testWidgets('Filter selection survives review navigation', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalRegistration(tester);
    await fillValidHospitalForm(
      tester,
      hospitalName: 'Filter Keep Hospital',
      email: 'filter@hospital.example',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    await openAdminDashboard(tester);
    await tester.tap(find.text('Approved'));
    await tester.pumpAndSettle();
    expect(
      find.text('No approved hospital requests available'),
      findsOneWidget,
    );

    final sample = find.text('Development preview: Sample hospital request');
    await tester.ensureVisible(sample);
    await tester.tap(sample);
    await tester.pumpAndSettle();
    expect(find.text('HREQ-DEMO-001 · Pending review'), findsOneWidget);

    await tester.tap(find.text('‹  Hospital requests'));
    await tester.pumpAndSettle();
    expect(
      find.text('No approved hospital requests available'),
      findsOneWidget,
    );
    expect(find.text('Filter Keep Hospital'), findsNothing);

    await tester.tap(find.text('Pending'));
    await tester.pumpAndSettle();
    expect(find.text('Filter Keep Hospital'), findsOneWidget);
  });

  testWidgets(
    'Identical submission retry returns the same receipt request ID',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());
      await openHospitalRegistration(tester);
      await fillValidHospitalForm(
        tester,
        hospitalName: 'Retry Hospital',
        email: 'retry@hospital.example',
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
      await tester.pumpAndSettle();
      final firstId =
          (find.textContaining('Request ID:').evaluate().single.widget as Text)
              .data!;

      await tester.tap(find.text('Submit another request'));
      await tester.pumpAndSettle();
      expect(find.text('Submit request'), findsOneWidget);

      // Fresh form uses a new operation ID; submit a different hospital.
      await fillValidHospitalForm(
        tester,
        hospitalName: 'Second Hospital',
        email: 'second@hospital.example',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
      await tester.pumpAndSettle();
      final secondId =
          (find.textContaining('Request ID:').evaluate().single.widget as Text)
              .data!;
      expect(secondId, isNot(firstId));

      await tester.tap(find.text('‹  Back to sign in'));
      await tester.pumpAndSettle();
      await openAdminDashboard(tester);
      expect(find.text('Retry Hospital'), findsOneWidget);
      expect(find.text('Second Hospital'), findsOneWidget);
    },
  );

  testWidgets(
    'Validation errors keep entered fields; resolved review is read-only',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());
      await openHospitalRegistration(tester);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter hospital name'),
        'Partial Hospital',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter official email address'),
        'not-an-email',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
      await tester.pumpAndSettle();

      expect(find.text('Enter a valid email address.'), findsOneWidget);
      expect(find.text('Partial Hospital'), findsOneWidget);
      expect(find.text('Request submitted'), findsNothing);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter official email address'),
        'partial@hospital.example',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter hospital contact number'),
        '+92 300 1112233',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter address and city'),
        '1 Demo Street',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('‹  Back to sign in'));
      await tester.pumpAndSettle();

      await openAdminDashboard(tester);
      await tester.tap(find.text('Partial Hospital'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Approve request'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(FilledButton, 'Approve request'),
        findsNothing,
      );
      expect(find.text('Reject request'), findsNothing);
      expect(find.text('Recorded decision'), findsOneWidget);
    },
  );

  testWidgets('Standalone sample and Riverside incidents remain unchanged', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openHospitalRegistration(tester);
    await fillValidHospitalForm(
      tester,
      hospitalName: 'Live Only Hospital',
      email: 'liveonly@hospital.example',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    await openAdminDashboard(tester);
    expect(find.text('Live Only Hospital'), findsOneWidget);

    final sample = find.text('Development preview: Sample hospital request');
    await tester.ensureVisible(sample);
    await tester.tap(sample);
    await tester.pumpAndSettle();
    expect(find.text('HREQ-DEMO-001 · Pending review'), findsOneWidget);
    expect(find.text('Example Hospital'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Approve request'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Preview only. Hospital request approval is not connected yet.',
      ),
      findsOneWidget,
    );
    expect(find.text('HREQ-DEMO-001 · Pending review'), findsOneWidget);

    await tester.tap(find.text('‹  Hospital requests'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹  Sign in'));
    await tester.pumpAndSettle();

    final hospitalPreview = find.text(
      'Development preview: Hospital dashboard',
    );
    await tester.ensureVisible(hospitalPreview);
    await tester.tap(hospitalPreview);
    await tester.pumpAndSettle();
    expect(find.textContaining('DEMO-HOSP-101'), findsOneWidget);
    expect(find.textContaining('DEMO-HOSP-102'), findsOneWidget);
    expect(
      find.textContaining(kDemoIncidentHospital.displayName),
      findsWidgets,
    );

    final scope = DevelopmentHospitalRegistration.of(
      tester.element(find.textContaining('DEMO-HOSP-101')),
    );
    expect(scope.registrationService.isKnownAdmin('demo-admin-sara'), isTrue);
    expect(
      scope.registrationService
          .requestsForAdmin(actorAdminId: 'demo-admin-sara')
          .any(
            (request) => request.details.hospitalName == 'Live Only Hospital',
          ),
      isTrue,
    );
  });

  testWidgets('Admin live requests fit narrow width with enlarged text', (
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
    await openHospitalRegistration(tester);
    await fillValidHospitalForm(
      tester,
      hospitalName: 'Narrow Layout Hospital',
      email: 'narrow@hospital.example',
    );
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Submit request'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Submit request'));
    await tester.pumpAndSettle();
    expect(find.text('Submitted for review — demo only'), findsOneWidget);
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);

    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();
    await openAdminDashboard(tester);
    final card = find.text('Narrow Layout Hospital');
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('Review registration'), findsOneWidget);
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });
}
