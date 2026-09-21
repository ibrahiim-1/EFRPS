import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/features/hospital/data/hospital_response_status.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_preview_controller.dart';
import 'package:efrps_mobile/features/patient/emergency/fall_confirmation_statuses.dart';
import 'package:efrps_mobile/features/patient/emergency/presentation/fall_confirmation_demo_screen.dart';

Finder emailField() =>
    find.widgetWithText(TextFormField, 'Enter your email address');

Finder loginPasswordField() =>
    find.widgetWithText(TextFormField, 'Enter your password');

Future<void> useTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 1200));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

Future<void> openRegistration(WidgetTester tester) async {
  await useTallSurface(tester);
  final createAccount = find.text('New to EFRPS? Create an account');
  await tester.ensureVisible(createAccount);
  await tester.pumpAndSettle();
  await tester.tap(createAccount);
  await tester.pumpAndSettle();
}

Future<void> openHospitalRegistration(WidgetTester tester) async {
  await useTallSurface(tester);
  final registerHospital = find.text('Register a hospital');
  await tester.ensureVisible(registerHospital);
  await tester.pumpAndSettle();
  await tester.tap(registerHospital);
  await tester.pumpAndSettle();
}

Future<void> openForgotPassword(WidgetTester tester) async {
  await useTallSurface(tester);
  final forgotPassword = find.text('Forgot password?');
  await tester.ensureVisible(forgotPassword);
  await tester.pumpAndSettle();
  await tester.tap(forgotPassword);
  await tester.pumpAndSettle();
}

Future<void> openPatientDashboardPreview(WidgetTester tester) async {
  await useTallSurface(tester);
  final preview = find.text('Development preview: Patient dashboard');
  await tester.ensureVisible(preview);
  await tester.pumpAndSettle();
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> openCaretakerDashboardPreview(WidgetTester tester) async {
  await useTallSurface(tester);
  final preview = find.text('Development preview: Caretaker dashboard');
  await tester.ensureVisible(preview);
  await tester.pumpAndSettle();
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> openHospitalDashboardPreview(WidgetTester tester) async {
  await useTallSurface(tester);
  final preview = find.text('Development preview: Hospital dashboard');
  await tester.ensureVisible(preview);
  await tester.pumpAndSettle();
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

Future<void> openAdminDashboardPreview(WidgetTester tester) async {
  await useTallSurface(tester);
  final preview = find.text('Development preview: Admin dashboard');
  await tester.ensureVisible(preview);
  await tester.pumpAndSettle();
  await tester.tap(preview);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Login validates email and password', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    expect(find.text('EFRPS'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Email address is required.'), findsOneWidget);
    expect(find.text('Password is required.'), findsOneWidget);

    await tester.enterText(emailField(), 'not-an-email');
    await tester.enterText(loginPasswordField(), 'secret');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Password is required.'), findsNothing);

    await tester.enterText(emailField(), 'user@example.com');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Sign-in will be available once account services are connected.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Password visibility can be toggled', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    final passwordField = loginPasswordField();
    expect(passwordField, findsOneWidget);

    final initialField = tester.widget<TextField>(
      find.descendant(of: passwordField, matching: find.byType(TextField)),
    );
    expect(initialField.obscureText, isTrue);

    await tester.ensureVisible(find.byTooltip('Show password'));
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();

    final revealedField = tester.widget<TextField>(
      find.descendant(of: passwordField, matching: find.byType(TextField)),
    );
    expect(revealedField.obscureText, isFalse);

    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();

    final hiddenField = tester.widget<TextField>(
      find.descendant(of: passwordField, matching: find.byType(TextField)),
    );
    expect(hiddenField.obscureText, isTrue);
  });

  testWidgets('Create an account opens registration and back returns', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openRegistration(tester);

    expect(find.text('Create an account'), findsOneWidget);
    expect(find.text('I am registering as'), findsOneWidget);
    expect(find.text('‹  Back to sign in'), findsOneWidget);

    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Create an account'), findsNothing);
  });

  testWidgets('Registration role selection defaults to Patient', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openRegistration(tester);

    expect(find.text('Patient'), findsOneWidget);
    expect(find.text('Caretaker'), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_off), findsOneWidget);

    await tester.tap(find.text('Caretaker'));
    await tester.pump();

    // After selecting Caretaker, still exactly one selected radio.
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_off), findsOneWidget);

    await tester.tap(find.text('Patient'));
    await tester.pump();

    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
  });

  testWidgets('Registration rejects mismatched passwords', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openRegistration(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your full name'),
      'Alex Patient',
    );
    await tester.enterText(emailField(), 'alex@example.com');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Create a password'),
      'secret-one',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter the password again'),
      'secret-two',
    );

    final createButton = find.widgetWithText(FilledButton, 'Create account');
    await tester.ensureVisible(createButton);
    await tester.tap(createButton);
    await tester.pumpAndSettle();

    expect(find.text('Passwords do not match.'), findsOneWidget);
    expect(
      find.text('Details validated. Account creation is not connected yet.'),
      findsNothing,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter the password again'),
      'secret-one',
    );
    await tester.ensureVisible(createButton);
    await tester.tap(createButton);
    await tester.pumpAndSettle();

    expect(find.text('Passwords do not match.'), findsNothing);
    expect(
      find.text('Details validated. Account creation is not connected yet.'),
      findsOneWidget,
    );
  });

  testWidgets('Register a hospital opens request screen and back returns', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openHospitalRegistration(tester);

    expect(find.text('Register a hospital'), findsOneWidget);
    expect(
      find.text('Submit your details for administrator review.'),
      findsOneWidget,
    );
    expect(find.text('‹  Back to sign in'), findsOneWidget);
    expect(
      find.textContaining(
        'Hospital access becomes available only after approval',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(
      find.text('Submit your details for administrator review.'),
      findsNothing,
    );
  });

  testWidgets('Hospital registration rejects empty required fields', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openHospitalRegistration(tester);

    final submit = find.widgetWithText(FilledButton, 'Submit request');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(find.text('Hospital name is required.'), findsOneWidget);
    expect(find.text('Official email address is required.'), findsOneWidget);
    expect(find.text('Contact number is required.'), findsOneWidget);
    expect(find.text('Hospital address is required.'), findsOneWidget);
  });

  testWidgets('Hospital registration rejects malformed email and contact', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openHospitalRegistration(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter hospital name'),
      'City General Hospital',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter official email address'),
      'not-an-email',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter hospital contact number'),
      '123',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter address and city'),
      '12 Main Street\nKarachi',
    );

    final submit = find.widgetWithText(FilledButton, 'Submit request');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(
      find.text('Enter a contact number with 7 to 15 digits.'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter official email address'),
      'admin@cityhospital.org',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter hospital contact number'),
      'abc-office',
    );
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid contact number.'), findsOneWidget);
  });

  testWidgets('Hospital registration valid submit shows placeholder message', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openHospitalRegistration(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter hospital name'),
      'City General Hospital',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter official email address'),
      'admin@cityhospital.org',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter hospital contact number'),
      '+92 (21) 1234-567',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter address and city'),
      '12 Main Street\nKarachi',
    );

    final submit = find.widgetWithText(FilledButton, 'Submit request');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Details validated. Hospital request submission is not connected yet.',
      ),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(TextFormField, 'Enter hospital name'),
      findsOneWidget,
    );
    expect(find.text('City General Hospital'), findsOneWidget);
  });

  testWidgets(
    'Hospital registration narrow viewport scrolls to submit without overflow',
    (WidgetTester tester) async {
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

      await tester.pumpWidget(const EfrpsApp());

      final registerHospital = find.text('Register a hospital');
      await tester.ensureVisible(registerHospital);
      await tester.pumpAndSettle();
      await tester.tap(registerHospital);
      await tester.pumpAndSettle();

      final submit = find.widgetWithText(FilledButton, 'Submit request');
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();

      expect(submit, findsOneWidget);
      expect(tester.getRect(submit).bottom, lessThanOrEqualTo(480));
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    },
  );

  testWidgets('Forgot password opens reset screen and back returns', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openForgotPassword(tester);

    expect(find.text('Reset your password'), findsOneWidget);
    expect(
      find.text('Enter the email address associated with your account.'),
      findsOneWidget,
    );
    expect(find.text('‹  Back to sign in'), findsOneWidget);

    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Reset your password'), findsNothing);
  });

  testWidgets('Forgot password rejects invalid email', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openForgotPassword(tester);

    final sendButton = find.widgetWithText(FilledButton, 'Send reset link');
    await tester.tap(sendButton);
    await tester.pumpAndSettle();

    expect(find.text('Email address is required.'), findsOneWidget);

    await tester.enterText(emailField(), 'not-an-email');
    await tester.tap(sendButton);
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(
      find.text('Email validated. Password reset is not connected yet.'),
      findsNothing,
    );
  });

  testWidgets('Forgot password valid input shows placeholder message', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openForgotPassword(tester);

    await tester.enterText(emailField(), 'user@example.com');
    await tester.tap(find.widgetWithText(FilledButton, 'Send reset link'));
    await tester.pumpAndSettle();

    expect(
      find.text('Email validated. Password reset is not connected yet.'),
      findsOneWidget,
    );
    expect(find.text('user@example.com'), findsOneWidget);
  });

  testWidgets('Patient dashboard preview opens and returns to login', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openPatientDashboardPreview(tester);

    expect(find.text('Your dashboard'), findsOneWidget);
    expect(
      find.text('Development preview — not an authenticated session.'),
      findsOneWidget,
    );
    expect(find.text('Wearable disconnected'), findsOneWidget);
    expect(find.text('No assessment available'), findsOneWidget);
    expect(find.textContaining('34'), findsNothing);
    expect(find.textContaining('LOW'), findsNothing);
    expect(find.textContaining('MODERATE'), findsNothing);

    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Your dashboard'), findsNothing);
  });

  testWidgets('Patient dashboard shows no-data status without risk score', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openPatientDashboardPreview(tester);

    expect(find.text('Sensor monitoring unavailable'), findsOneWidget);
    expect(find.text('No sensor data received yet'), findsOneWidget);
    expect(find.text('Current activity'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('Latest risk assessment'), findsOneWidget);
    expect(find.text('No assessment available'), findsOneWidget);
    expect(
      find.text('The risk score is not a percentage chance of falling.'),
      findsOneWidget,
    );
    expect(find.textContaining('/ 100'), findsNothing);
  });

  testWidgets('Activity history opens from dashboard and returns', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openPatientDashboardPreview(tester);

    final activityHistory = find.text('Activity history');
    await tester.ensureVisible(activityHistory);
    await tester.tap(activityHistory);
    await tester.pumpAndSettle();

    expect(find.text('Activity history'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('No activity records yet'), findsOneWidget);
    expect(
      find.text(
        'Recorded activity will appear here when monitoring data becomes available.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Monitoring coverage is not available yet.'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Unrecorded time is not counted as sitting, walking or another activity.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('10:00'), findsNothing);
    expect(find.textContaining('Sitting'), findsNothing);
    expect(find.textContaining('15 min'), findsNothing);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();

    expect(find.text('Your dashboard'), findsOneWidget);
    expect(find.text('No activity records yet'), findsNothing);
  });

  testWidgets('Risk assessment opens from dashboard and returns', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openPatientDashboardPreview(tester);

    final riskAssessment = find.text('Risk assessment');
    await tester.ensureVisible(riskAssessment);
    await tester.tap(riskAssessment);
    await tester.pumpAndSettle();

    expect(find.text('Risk assessment'), findsOneWidget);
    expect(find.text('No assessment available'), findsAtLeastNWidgets(1));
    expect(
      find.text(
        'Your risk score and contributing factors will appear when an '
        'assessment is available.',
      ),
      findsOneWidget,
    );
    expect(find.text('Contributing factors'), findsOneWidget);
    expect(find.text('Recent serious fall-related event'), findsOneWidget);
    expect(find.text('Persistent shuffling'), findsOneWidget);
    expect(find.text('Dismissed possible-fall frequency'), findsOneWidget);
    expect(find.text('Mobility decline'), findsOneWidget);
    expect(find.text('Baseline information'), findsOneWidget);
    expect(find.text('Unavailable'), findsAtLeastNWidgets(5));
    expect(
      find.text('The risk score is not a percentage chance of falling.'),
      findsAtLeastNWidgets(1),
    );
    expect(find.textContaining('34'), findsNothing);
    expect(find.textContaining('/ 100'), findsNothing);
    expect(find.textContaining('LOW'), findsNothing);
    expect(find.textContaining('MODERATE'), findsNothing);
    expect(find.textContaining('HIGH'), findsNothing);
    expect(find.textContaining('points'), findsNothing);
    expect(find.textContaining('Assessed today'), findsNothing);
    expect(find.textContaining('override'), findsNothing);
    expect(find.textContaining('baseline not established'), findsNothing);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();

    expect(find.text('Your dashboard'), findsOneWidget);
    expect(find.text('Contributing factors'), findsNothing);
  });

  testWidgets('Emergency Incident Log opens from dashboard and returns', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openPatientDashboardPreview(tester);

    final incidentLog = find.text('Emergency Incident Log');
    await tester.ensureVisible(incidentLog);
    await tester.tap(incidentLog);
    await tester.pumpAndSettle();

    expect(find.text('Emergency Incident Log'), findsWidgets);
    expect(find.text('All recorded incidents'), findsOneWidget);
    expect(find.text('No incident records available'), findsOneWidget);
    expect(
      find.text(
        'Possible-fall alerts and emergency outcomes will appear here.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('An emergency record does not confirm a fall or injury.'),
      findsOneWidget,
    );
    expect(find.textContaining('I\'M OK'), findsNothing);
    expect(find.textContaining('CALL FOR HELP'), findsNothing);
    expect(find.textContaining('09:40'), findsNothing);
    expect(find.textContaining('14:25'), findsNothing);
    expect(find.textContaining('Possible-fall alert dismissed'), findsNothing);
    expect(find.textContaining('notification'), findsNothing);
    expect(find.textContaining('acknowledgement'), findsNothing);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();

    expect(find.text('Your dashboard'), findsOneWidget);
    expect(find.text('No incident records available'), findsNothing);
  });

  testWidgets(
    'Patient dashboard narrow viewport scrolls to actions without overflow',
    (WidgetTester tester) async {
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

      await tester.pumpWidget(const EfrpsApp());

      final preview = find.text('Development preview: Patient dashboard');
      await tester.ensureVisible(preview);
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();

      final lastAction = find.text('Manage caretaker links');
      await tester.ensureVisible(lastAction);
      await tester.pumpAndSettle();

      expect(lastAction, findsOneWidget);
      expect(tester.getRect(lastAction).bottom, lessThanOrEqualTo(480));
      expect(find.text('Reconnect wearable'), findsOneWidget);
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    },
  );

  testWidgets('Risk assessment narrow viewport scrolls without overflow', (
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
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();

    final riskAssessment = find.text('Risk assessment');
    await tester.ensureVisible(riskAssessment);
    await tester.tap(riskAssessment);
    await tester.pumpAndSettle();

    final disclaimer = find.text(
      'The risk score is not a percentage chance of falling.',
    );
    await tester.ensureVisible(disclaimer);
    await tester.pumpAndSettle();

    expect(find.text('Risk assessment'), findsOneWidget);
    expect(find.text('Baseline information'), findsOneWidget);
    expect(tester.getRect(disclaimer).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });

  testWidgets(
    'Emergency Incident Log narrow viewport scrolls without overflow',
    (WidgetTester tester) async {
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
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();

      final incidentLog = find.text('Emergency Incident Log');
      await tester.ensureVisible(incidentLog);
      await tester.tap(incidentLog);
      await tester.pumpAndSettle();

      final note = find.text(
        'An emergency record does not confirm a fall or injury.',
      );
      await tester.ensureVisible(note);
      await tester.pumpAndSettle();

      expect(find.text('Emergency Incident Log'), findsWidgets);
      expect(find.text('No incident records available'), findsOneWidget);
      expect(tester.getRect(note).bottom, lessThanOrEqualTo(480));
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    },
  );

  testWidgets('Manage caretaker links opens, searches, selects and submits', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openPatientDashboardPreview(tester);

    final manageLinks = find.text('Manage caretaker links');
    await tester.ensureVisible(manageLinks);
    await tester.tap(manageLinks);
    await tester.pumpAndSettle();

    expect(find.text('Manage caretaker links'), findsOneWidget);
    expect(
      find.text(
        'Choose a caretaker who already has an account, then send a link request.',
      ),
      findsOneWidget,
    );
    expect(find.text('Preview — sample caretaker accounts'), findsOneWidget);
    expect(find.text('Find a caretaker'), findsOneWidget);
    expect(find.text('Amina Hassan'), findsOneWidget);
    expect(find.text('amina.hassan@example.com'), findsOneWidget);
    expect(find.text('Omar Siddiqui'), findsOneWidget);
    expect(find.text('Sara Malik'), findsOneWidget);
    expect(find.text('Caretaker approval required'), findsOneWidget);
    expect(
      find.text(
        'Your caretaker must accept the request before the link becomes active.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Pending'), findsNothing);
    expect(find.textContaining('Active'), findsNothing);
    expect(find.textContaining('Unlink'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Send link request'));
    await tester.pumpAndSettle();
    expect(
      find.text('Select a caretaker before sending a link request.'),
      findsOneWidget,
    );

    final searchField = find.byType(TextField);
    await tester.enterText(searchField, 'zzz-no-match');
    await tester.pumpAndSettle();
    expect(find.text('No matching caretakers'), findsOneWidget);
    expect(find.text('Amina Hassan'), findsNothing);

    await tester.enterText(searchField, 'omar');
    await tester.pumpAndSettle();
    expect(find.text('Omar Siddiqui'), findsOneWidget);
    expect(find.text('Amina Hassan'), findsNothing);
    expect(find.text('Sara Malik'), findsNothing);

    await tester.tap(find.text('Omar Siddiqui'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);

    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Send link request'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Send link request'));
    await tester.pumpAndSettle();
    expect(
      find.text('Preview only. Link request submission is not connected yet.'),
      findsOneWidget,
    );
    expect(find.textContaining('Pending'), findsNothing);
    expect(find.text('Request status'), findsNothing);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Your dashboard'), findsOneWidget);
    expect(find.text('Find a caretaker'), findsNothing);
  });

  testWidgets(
    'Manage caretaker links narrow viewport scrolls without overflow',
    (WidgetTester tester) async {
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
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();

      final manageLinks = find.text('Manage caretaker links');
      await tester.ensureVisible(manageLinks);
      await tester.tap(manageLinks);
      await tester.pumpAndSettle();

      final sendButton = find.widgetWithText(FilledButton, 'Send link request');
      await tester.ensureVisible(sendButton);
      await tester.pumpAndSettle();

      expect(find.text('Manage caretaker links'), findsOneWidget);
      expect(tester.getRect(sendButton).bottom, lessThanOrEqualTo(480));
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    },
  );

  testWidgets('Caretaker dashboard preview opens and returns to login', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openCaretakerDashboardPreview(tester);

    expect(find.text('Caretaker dashboard'), findsOneWidget);
    expect(
      find.text('Development preview — not an authenticated session.'),
      findsOneWidget,
    );
    expect(find.text('Linked patients'), findsOneWidget);
    expect(find.text('No linked patients yet'), findsOneWidget);
    expect(
      find.text('Patients appear here after you accept their link requests.'),
      findsOneWidget,
    );
    expect(find.text('Link requests'), findsOneWidget);
    expect(find.text('Unlink requests'), findsOneWidget);
    expect(find.text('Link a patient'), findsNothing);
    expect(find.textContaining('34'), findsNothing);
    expect(find.textContaining('Walking'), findsNothing);
    expect(find.textContaining('MODERATE'), findsNothing);

    await tester.tap(find.text('Link requests'));
    await tester.pumpAndSettle();
    expect(find.text('No link requests available'), findsOneWidget);
    expect(
      find.text('Development preview: Sample link request'),
      findsOneWidget,
    );

    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Caretaker dashboard'), findsOneWidget);

    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();
    expect(find.text('No unlink requests available'), findsOneWidget);
    expect(
      find.text('Development preview: Sample unlink request'),
      findsOneWidget,
    );

    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Caretaker dashboard'), findsOneWidget);

    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Caretaker dashboard'), findsNothing);
    expect(find.text('Development preview: Patient dashboard'), findsOneWidget);
    expect(
      find.text('Development preview: Caretaker dashboard'),
      findsOneWidget,
    );
    expect(
      find.text('Development preview: Hospital dashboard'),
      findsOneWidget,
    );
    expect(find.text('Development preview: Admin dashboard'), findsOneWidget);
  });

  testWidgets('Caretaker dashboard narrow viewport scrolls without overflow', (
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

    final preview = find.text('Development preview: Caretaker dashboard');
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();

    final unlink = find.text('Unlink requests');
    await tester.ensureVisible(unlink);
    await tester.pumpAndSettle();

    expect(find.text('Caretaker dashboard'), findsOneWidget);
    expect(find.text('No linked patients yet'), findsOneWidget);
    expect(tester.getRect(unlink).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });

  testWidgets('Caretaker link request list and sample review navigation', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openCaretakerDashboardPreview(tester);

    await tester.ensureVisible(find.text('Link requests'));
    await tester.tap(find.text('Link requests'));
    await tester.pumpAndSettle();

    expect(find.text('Link requests'), findsOneWidget);
    expect(find.text('No link requests available'), findsOneWidget);
    expect(
      find.text(
        'Requests from patients who select you as their caretaker will appear here.',
      ),
      findsOneWidget,
    );
    expect(find.text('Fatima Noor'), findsNothing);
    expect(find.text('Pending'), findsNothing);

    await tester.tap(find.text('Development preview: Sample link request'));
    await tester.pumpAndSettle();

    expect(find.text('Review link request'), findsOneWidget);
    expect(find.text('Preview — fictional link request'), findsOneWidget);
    expect(find.text('Fatima Noor'), findsOneWidget);
    expect(find.text('fatima.noor@example.com'), findsOneWidget);
    expect(find.text('Request status: Pending'), findsOneWidget);
    expect(find.text('If you accept'), findsOneWidget);
    expect(find.textContaining('Emergency Incident Log'), findsOneWidget);
    expect(find.textContaining('34'), findsNothing);
    expect(find.textContaining('Walking'), findsNothing);
    expect(find.text('Amina Hassan'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Accept request'));
    await tester.pumpAndSettle();
    expect(
      find.text('Preview only. Accepting link requests is not connected yet.'),
      findsOneWidget,
    );
    expect(find.text('Request status: Pending'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Reject request'));
    await tester.pumpAndSettle();
    expect(
      find.text('Preview only. Rejecting link requests is not connected yet.'),
      findsOneWidget,
    );
    expect(find.text('Request status: Pending'), findsOneWidget);

    await tester.tap(find.text('‹  Link requests'));
    await tester.pumpAndSettle();
    expect(find.text('No link requests available'), findsOneWidget);
    expect(find.text('Fatima Noor'), findsNothing);

    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('No linked patients yet'), findsOneWidget);
    expect(find.text('Fatima Noor'), findsNothing);
  });

  testWidgets('Link request review narrow viewport scrolls without overflow', (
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

    final preview = find.text('Development preview: Caretaker dashboard');
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Link requests'));
    await tester.tap(find.text('Link requests'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.text('Development preview: Sample link request'),
    );
    await tester.tap(find.text('Development preview: Sample link request'));
    await tester.pumpAndSettle();

    final reject = find.widgetWithText(OutlinedButton, 'Reject request');
    await tester.ensureVisible(reject);
    await tester.pumpAndSettle();

    expect(find.text('Review link request'), findsOneWidget);
    expect(tester.getRect(reject).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });

  testWidgets('Caretaker unlink request list and sample review navigation', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openCaretakerDashboardPreview(tester);

    await tester.ensureVisible(find.text('Unlink requests'));
    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();

    expect(find.text('Unlink requests'), findsOneWidget);
    expect(find.text('No unlink requests available'), findsOneWidget);
    expect(
      find.text(
        'Requests from linked patients to end their caretaker link will appear here.',
      ),
      findsOneWidget,
    );
    expect(find.text('Hassan Ali'), findsNothing);

    await tester.tap(find.text('Development preview: Sample unlink request'));
    await tester.pumpAndSettle();

    expect(find.text('Review unlink request'), findsOneWidget);
    expect(find.text('Preview — fictional unlink request'), findsOneWidget);
    expect(find.text('Hassan Ali'), findsOneWidget);
    expect(find.text('hassan.ali@example.com'), findsOneWidget);
    expect(find.text('Relationship: Linked'), findsOneWidget);
    expect(find.text('Request status: Pending'), findsOneWidget);
    expect(
      find.text('This patient has requested to end their caretaker link.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'The current link remains active until you approve the unlink request.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('does not delete the patient'), findsOneWidget);
    expect(find.text('Fatima Noor'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Approve unlink'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Preview only. Approving unlink requests is not connected yet.',
      ),
      findsOneWidget,
    );
    expect(find.text('Relationship: Linked'), findsOneWidget);
    expect(find.text('Request status: Pending'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Reject request'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Preview only. Rejecting unlink requests is not connected yet.',
      ),
      findsOneWidget,
    );
    expect(find.text('Relationship: Linked'), findsOneWidget);
    expect(find.text('Request status: Pending'), findsOneWidget);

    await tester.tap(find.text('‹  Unlink requests'));
    await tester.pumpAndSettle();
    expect(find.text('No unlink requests available'), findsOneWidget);
    expect(find.text('Hassan Ali'), findsNothing);

    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('No linked patients yet'), findsOneWidget);
    expect(find.text('Hassan Ali'), findsNothing);
  });

  testWidgets(
    'Unlink request review narrow viewport scrolls without overflow',
    (WidgetTester tester) async {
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

      final preview = find.text('Development preview: Caretaker dashboard');
      await tester.ensureVisible(preview);
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Unlink requests'));
      await tester.tap(find.text('Unlink requests'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.text('Development preview: Sample unlink request'),
      );
      await tester.tap(find.text('Development preview: Sample unlink request'));
      await tester.pumpAndSettle();

      final reject = find.widgetWithText(OutlinedButton, 'Reject request');
      await tester.ensureVisible(reject);
      await tester.pumpAndSettle();

      expect(find.text('Review unlink request'), findsOneWidget);
      expect(tester.getRect(reject).bottom, lessThanOrEqualTo(480));
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    },
  );

  testWidgets('Caretaker sample linked patient summary preview', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openCaretakerDashboardPreview(tester);

    expect(find.text('No linked patients yet'), findsOneWidget);
    expect(find.text('Zainab Khan'), findsNothing);

    final sampleEntry = find.text('Development preview: Sample linked patient');
    await tester.ensureVisible(sampleEntry);
    await tester.tap(sampleEntry);
    await tester.pumpAndSettle();

    expect(find.text('Preview — fictional linked patient'), findsOneWidget);
    expect(find.text('Zainab Khan'), findsOneWidget);
    expect(find.text('Sample link: Active'), findsOneWidget);
    expect(find.text('Monitoring information'), findsOneWidget);
    expect(find.text('Sensor update'), findsOneWidget);
    expect(find.text('Summary received'), findsOneWidget);
    expect(find.text('Latest recognised activity'), findsOneWidget);
    expect(find.text('Latest risk assessment'), findsOneWidget);
    expect(find.text('No assessment available'), findsOneWidget);
    expect(find.text('Unavailable'), findsAtLeastNWidgets(3));
    expect(find.textContaining('disconnected'), findsNothing);
    expect(find.textContaining('monitoring active'), findsNothing);
    expect(find.textContaining('34'), findsNothing);
    expect(find.textContaining('MODERATE'), findsNothing);
    expect(find.textContaining('today at'), findsNothing);
    expect(find.text('End patient link'), findsNothing);

    await tester.ensureVisible(find.text('Activity history'));
    await tester.tap(find.text('Activity history'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Preview only. Activity history retrieval is not connected yet.',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Risk assessment'));
    await tester.tap(find.text('Risk assessment'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Preview only. Risk assessment retrieval is not connected yet.',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Emergency Incident Log'));
    await tester.tap(find.text('Emergency Incident Log'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Preview only. Emergency Incident Log retrieval is not connected yet.',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Refresh summary'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Refresh summary'));
    await tester.pumpAndSettle();
    expect(
      find.text('Preview only. Summary refresh is not connected yet.'),
      findsOneWidget,
    );
    expect(find.text('Unavailable'), findsAtLeastNWidgets(3));
    expect(find.textContaining('today at'), findsNothing);

    await tester.tap(find.text('‹  Caretaker dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('No linked patients yet'), findsOneWidget);
    expect(find.text('Zainab Khan'), findsNothing);
  });

  testWidgets(
    'Linked patient summary narrow viewport scrolls without overflow',
    (WidgetTester tester) async {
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

      final preview = find.text('Development preview: Caretaker dashboard');
      await tester.ensureVisible(preview);
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();

      final sampleEntry = find.text(
        'Development preview: Sample linked patient',
      );
      await tester.ensureVisible(sampleEntry);
      await tester.tap(sampleEntry);
      await tester.pumpAndSettle();

      final refresh = find.widgetWithText(FilledButton, 'Refresh summary');
      await tester.ensureVisible(refresh);
      await tester.pumpAndSettle();

      expect(find.text('Zainab Khan'), findsOneWidget);
      expect(tester.getRect(refresh).bottom, lessThanOrEqualTo(480));
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    },
  );

  testWidgets('Hospital dashboard preview opens and returns to login', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openHospitalDashboardPreview(tester);

    expect(find.text('Hospital dashboard'), findsOneWidget);
    expect(
      find.text('Development preview — not an authenticated session.'),
      findsOneWidget,
    );
    expect(find.text('Assigned incidents'), findsOneWidget);
    expect(find.text('No incident records available'), findsOneWidget);
    expect(
      find.text(
        'Emergency incidents assigned to your hospital will appear here.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Development preview: Sample emergency incident'),
      findsOneWidget,
    );
    expect(find.textContaining('DEMO-001'), findsNothing);
    expect(find.textContaining('Example Patient'), findsNothing);
    expect(find.textContaining('acknowledgement'), findsNothing);
    expect(find.textContaining('Pending'), findsNothing);
    expect(find.textContaining('today at'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Refresh incidents'));
    await tester.pumpAndSettle();
    expect(
      find.text('Incident retrieval is not connected yet.'),
      findsOneWidget,
    );
    expect(find.text('No incident records available'), findsOneWidget);
    expect(find.textContaining('DEMO-001'), findsNothing);

    await tester.tap(find.text('‹  Back to sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Hospital dashboard'), findsNothing);
    expect(find.text('Development preview: Patient dashboard'), findsOneWidget);
    expect(
      find.text('Development preview: Caretaker dashboard'),
      findsOneWidget,
    );
    expect(
      find.text('Development preview: Hospital dashboard'),
      findsOneWidget,
    );
    expect(find.text('Development preview: Admin dashboard'), findsOneWidget);
  });

  testWidgets('Hospital dashboard narrow viewport scrolls without overflow', (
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

    final preview = find.text('Development preview: Hospital dashboard');
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();

    final refresh = find.widgetWithText(FilledButton, 'Refresh incidents');
    await tester.ensureVisible(refresh);
    await tester.pumpAndSettle();

    expect(find.text('Hospital dashboard'), findsOneWidget);
    expect(find.text('No incident records available'), findsOneWidget);
    expect(tester.getRect(refresh).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });

  testWidgets(
    'Hospital sample emergency details preview navigation and acknowledge',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());

      await openHospitalDashboardPreview(tester);

      expect(find.text('No incident records available'), findsOneWidget);
      expect(find.textContaining('DEMO-001'), findsNothing);

      final sampleEntry = find.text(
        'Development preview: Sample emergency incident',
      );
      await tester.ensureVisible(sampleEntry);
      await tester.tap(sampleEntry);
      await tester.pumpAndSettle();

      expect(find.text('Emergency details'), findsOneWidget);
      expect(
        find.text('Preview — fictional emergency incident'),
        findsOneWidget,
      );
      expect(find.text('Incident: DEMO-001 · Example Patient'), findsOneWidget);
      expect(find.text('Emergency: help requested'), findsOneWidget);
      expect(find.text('Patient selected CALL FOR HELP.'), findsOneWidget);
      expect(find.text('Event time'), findsOneWidget);
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('Notification status'), findsOneWidget);
      expect(find.text('Delivery not confirmed'), findsOneWidget);
      expect(find.text('Hospital response'), findsOneWidget);
      expect(find.text('No acknowledgement recorded'), findsOneWidget);
      expect(find.textContaining('today at'), findsNothing);
      expect(find.textContaining('Submitted to delivery'), findsNothing);
      expect(find.textContaining('Under review'), findsNothing);
      expect(find.textContaining('period expired'), findsNothing);

      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Acknowledge incident'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Acknowledge incident'),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Preview only. Incident acknowledgement is not connected yet.',
        ),
        findsOneWidget,
      );
      expect(find.text('Delivery not confirmed'), findsOneWidget);
      expect(find.text('No acknowledgement recorded'), findsOneWidget);
      expect(find.text('Patient selected CALL FOR HELP.'), findsOneWidget);
      expect(find.textContaining('today at'), findsNothing);

      final responseEntry = find.text('Development preview: Response update');
      await tester.ensureVisible(responseEntry);
      await tester.tap(responseEntry);
      await tester.pumpAndSettle();

      expect(find.text('Record response update'), findsOneWidget);
      expect(
        find.text('Preview — response updates are not saved'),
        findsOneWidget,
      );
      expect(find.text('Incident: DEMO-001 · Example Patient'), findsOneWidget);
      expect(find.text('Current acknowledgement'), findsOneWidget);
      expect(find.text('No acknowledgement recorded'), findsOneWidget);
      expect(find.text('Hospital response status'), findsOneWidget);
      expect(find.text('Choose a response status'), findsOneWidget);
      expect(find.text('Response note'), findsOneWidget);
      expect(find.textContaining('Under review'), findsNothing);

      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save response update'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Save response update'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Choose a response status.'), findsOneWidget);
      expect(
        find.text(
          'Details validated. Response update submission is not connected yet.',
        ),
        findsNothing,
      );

      await tester.tap(
        find.byType(DropdownButtonFormField<HospitalResponseStatus>),
      );
      await tester.pumpAndSettle();
      expect(find.text('Acknowledged').hitTestable(), findsWidgets);
      expect(find.text('Preparing Response').hitTestable(), findsWidgets);
      expect(find.text('Ambulance Dispatched').hitTestable(), findsWidgets);
      expect(find.text('Unable to Respond').hitTestable(), findsWidgets);

      await tester.tap(find.text('Preparing Response').last);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextFormField),
        'Preview note must not be logged or saved.',
      );
      await tester.pump();

      await tester.tap(
        find.widgetWithText(FilledButton, 'Save response update'),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Details validated. Response update submission is not connected yet.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('‹  Emergency details'));
      await tester.pumpAndSettle();

      expect(find.text('Emergency details'), findsOneWidget);
      expect(find.text('Delivery not confirmed'), findsOneWidget);
      expect(find.text('No acknowledgement recorded'), findsOneWidget);
      expect(find.text('Patient selected CALL FOR HELP.'), findsOneWidget);
      expect(find.textContaining('today at'), findsNothing);
      expect(find.textContaining('Ambulance Dispatched'), findsNothing);
      expect(find.textContaining('Preparing Response'), findsNothing);

      await tester.tap(find.text('‹  Hospital dashboard'));
      await tester.pumpAndSettle();

      expect(find.text('Hospital dashboard'), findsOneWidget);
      expect(find.text('No incident records available'), findsOneWidget);
      expect(find.textContaining('DEMO-001'), findsNothing);
      expect(find.text('Emergency details'), findsNothing);
    },
  );

  testWidgets('Emergency details narrow viewport scrolls without overflow', (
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

    final preview = find.text('Development preview: Hospital dashboard');
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();

    final sampleEntry = find.text(
      'Development preview: Sample emergency incident',
    );
    await tester.ensureVisible(sampleEntry);
    await tester.tap(sampleEntry);
    await tester.pumpAndSettle();

    final acknowledge = find.widgetWithText(
      FilledButton,
      'Acknowledge incident',
    );
    await tester.ensureVisible(acknowledge);
    await tester.pumpAndSettle();

    expect(find.text('Emergency details'), findsOneWidget);
    expect(find.textContaining('DEMO-001'), findsOneWidget);
    expect(tester.getRect(acknowledge).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });

  testWidgets('Response update narrow viewport scrolls without overflow', (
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

    final preview = find.text('Development preview: Hospital dashboard');
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();

    final sampleEntry = find.text(
      'Development preview: Sample emergency incident',
    );
    await tester.ensureVisible(sampleEntry);
    await tester.tap(sampleEntry);
    await tester.pumpAndSettle();

    final responseEntry = find.text('Development preview: Response update');
    await tester.ensureVisible(responseEntry);
    await tester.tap(responseEntry);
    await tester.pumpAndSettle();

    final save = find.widgetWithText(FilledButton, 'Save response update');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();

    expect(find.text('Record response update'), findsOneWidget);
    expect(find.text('Choose a response status'), findsOneWidget);
    expect(tester.getRect(save).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);

    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Choose a response status.'), findsOneWidget);

    await tester.enterText(
      find.byType(TextFormField),
      'Keyboard scrolling check for optional note field.',
    );
    await tester.pump();
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(tester.getRect(save).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });

  testWidgets('Admin dashboard preview opens, filters empty states, returns', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());

    await openAdminDashboardPreview(tester);

    expect(find.text('EFRPS'), findsWidgets);
    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('Hospital requests'), findsOneWidget);
    expect(
      find.text('Development preview — not an authenticated session.'),
      findsOneWidget,
    );
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Approved'), findsOneWidget);
    expect(find.text('Rejected'), findsOneWidget);
    expect(find.text('No pending hospital requests available'), findsOneWidget);
    expect(
      find.text(
        'Pending requests do not provide access to hospital-response '
        'functions.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Development preview: Sample hospital request'),
      findsOneWidget,
    );
    expect(find.textContaining('HREQ-DEMO'), findsNothing);
    expect(find.textContaining('Example Hospital'), findsNothing);
    expect(find.textContaining('Open request'), findsNothing);
    expect(find.textContaining('(2)'), findsNothing);

    await tester.tap(find.text('Approved'));
    await tester.pumpAndSettle();
    expect(
      find.text('No approved hospital requests available'),
      findsOneWidget,
    );
    expect(find.text('No pending hospital requests available'), findsNothing);

    await tester.tap(find.text('Rejected'));
    await tester.pumpAndSettle();
    expect(
      find.text('No rejected hospital requests available'),
      findsOneWidget,
    );
    expect(find.text('No approved hospital requests available'), findsNothing);

    await tester.tap(find.text('Pending'));
    await tester.pumpAndSettle();
    expect(find.text('No pending hospital requests available'), findsOneWidget);

    await tester.tap(find.text('‹  Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Hospital requests'), findsNothing);
    expect(find.text('Development preview: Patient dashboard'), findsOneWidget);
    expect(
      find.text('Development preview: Caretaker dashboard'),
      findsOneWidget,
    );
    expect(
      find.text('Development preview: Hospital dashboard'),
      findsOneWidget,
    );
    expect(find.text('Development preview: Admin dashboard'), findsOneWidget);
  });

  testWidgets('Admin dashboard narrow viewport scrolls without overflow', (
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

    final preview = find.text('Development preview: Admin dashboard');
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();

    final notice = find.text(
      'Pending requests do not provide access to hospital-response functions.',
    );
    await tester.ensureVisible(notice);
    await tester.pumpAndSettle();

    expect(find.text('Hospital requests'), findsOneWidget);
    expect(find.text('No pending hospital requests available'), findsOneWidget);
    expect(tester.getRect(notice).bottom, lessThanOrEqualTo(480));
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);

    final rejected = find.text('Rejected');
    await tester.ensureVisible(rejected);
    await tester.pumpAndSettle();
    await tester.tap(rejected);
    await tester.pumpAndSettle();
    expect(
      find.text('No rejected hospital requests available'),
      findsOneWidget,
    );
    expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
  });

  testWidgets(
    'Admin sample hospital request review preserves filter and actions',
    (WidgetTester tester) async {
      await tester.pumpWidget(const EfrpsApp());

      await openAdminDashboardPreview(tester);

      await tester.tap(find.text('Approved'));
      await tester.pumpAndSettle();
      expect(
        find.text('No approved hospital requests available'),
        findsOneWidget,
      );
      expect(find.textContaining('HREQ-DEMO'), findsNothing);
      expect(find.textContaining('Example Hospital'), findsNothing);

      final sampleEntry = find.text(
        'Development preview: Sample hospital request',
      );
      await tester.ensureVisible(sampleEntry);
      await tester.tap(sampleEntry);
      await tester.pumpAndSettle();

      expect(find.text('Review registration'), findsOneWidget);
      expect(
        find.text('Preview — fictional hospital registration request'),
        findsOneWidget,
      );
      expect(find.text('HREQ-DEMO-001 · Pending review'), findsOneWidget);
      expect(find.text('Submitted hospital details'), findsOneWidget);
      expect(find.text('Example Hospital'), findsOneWidget);
      expect(find.text('hospital@example.com'), findsOneWidget);
      expect(find.text('Not included in this preview'), findsOneWidget);
      expect(find.text('12 Sample Lane, Demo City'), findsOneWidget);
      expect(find.text('Review note'), findsOneWidget);
      expect(
        find.text(
          'Approval permits hospital account activation. Access to each '
          'incident still requires authorisation.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('verified'), findsNothing);
      expect(find.textContaining('today at'), findsNothing);
      expect(find.textContaining('administrator'), findsNothing);

      await tester.enterText(
        find.byType(TextFormField),
        'Preview note must not be logged or saved.',
      );
      await tester.pump();

      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Approve request'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Approve request'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Preview only. Hospital request approval is not connected yet.',
        ),
        findsOneWidget,
      );
      expect(find.text('HREQ-DEMO-001 · Pending review'), findsOneWidget);

      ScaffoldMessenger.of(
        tester.element(find.text('Review registration')),
      ).hideCurrentSnackBar();
      await tester.pumpAndSettle();

      final reject = find.text('Reject request');
      await tester.ensureVisible(reject);
      await tester.tap(reject);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Preview only. Hospital request rejection is not connected yet.',
        ),
        findsOneWidget,
      );
      expect(find.text('HREQ-DEMO-001 · Pending review'), findsOneWidget);
      expect(find.text('Approved'), findsNothing);
      expect(find.text('Rejected'), findsNothing);

      ScaffoldMessenger.of(
        tester.element(find.text('Review registration')),
      ).hideCurrentSnackBar();
      await tester.pumpAndSettle();

      await tester.tap(find.text('‹  Hospital requests'));
      await tester.pumpAndSettle();

      expect(find.text('Hospital requests'), findsOneWidget);
      expect(
        find.text('No approved hospital requests available'),
        findsOneWidget,
      );
      expect(find.textContaining('HREQ-DEMO'), findsNothing);
      expect(find.textContaining('Example Hospital'), findsNothing);
      expect(find.text('Review registration'), findsNothing);
    },
  );

  testWidgets(
    'Hospital request review narrow viewport scrolls without overflow',
    (WidgetTester tester) async {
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

      final preview = find.text('Development preview: Admin dashboard');
      await tester.ensureVisible(preview);
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();

      final sampleEntry = find.text(
        'Development preview: Sample hospital request',
      );
      await tester.ensureVisible(sampleEntry);
      await tester.tap(sampleEntry);
      await tester.pumpAndSettle();

      final reject = find.text('Reject request');
      await tester.ensureVisible(reject);
      await tester.pumpAndSettle();

      expect(find.text('Review registration'), findsOneWidget);
      expect(find.textContaining('HREQ-DEMO-001'), findsOneWidget);
      expect(find.text('Reject request'), findsOneWidget);
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);

      final noteField = find.byType(TextFormField);
      await tester.ensureVisible(noteField);
      await tester.enterText(
        noteField,
        'Keyboard scrolling check for optional review note.',
      );
      await tester.pump();
      await tester.ensureVisible(reject);
      await tester.pumpAndSettle();
      expect(find.text('Reject request'), findsOneWidget);
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    },
  );

  testWidgets('Possible fall demo outcomes and navigation', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const EfrpsApp());
    await openPatientDashboardPreview(tester);

    expect(find.text('No assessment available'), findsOneWidget);

    final entry = find.text('Development preview: Possible fall');
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.text('Possible fall detected'), findsOneWidget);
    expect(find.text('Are you okay?'), findsOneWidget);
    expect(
      find.text('Demo only — no emergency alerts will be sent.'),
      findsOneWidget,
    );
    expect(
      find.text('If time runs out, this demo records a no-response outcome.'),
      findsOneWidget,
    );
    expect(find.text("I'M OK"), findsOneWidget);
    expect(find.text('CALL FOR HELP'), findsOneWidget);

    expect(
      tester.widget<PopScope<Object?>>(find.byType(PopScope).last).canPop,
      isFalse,
    );

    await tester.ensureVisible(find.text("I'M OK"));
    await tester.tap(find.text("I'M OK"));
    await tester.pumpAndSettle();

    expect(find.text('Response recorded'), findsOneWidget);
    expect(find.text("You selected I'M OK."), findsOneWidget);
    expect(find.text('Dismissed'), findsOneWidget);
    expect(
      find.text(
        'This demo does not save the outcome to the Emergency Incident Log.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('confirmed fall'), findsNothing);
    expect(
      tester.widget<PopScope<Object?>>(find.byType(PopScope).last).canPop,
      isTrue,
    );

    await tester.tap(find.text('Return to dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Your dashboard'), findsOneWidget);
    expect(find.text('No assessment available'), findsOneWidget);
    expect(find.text('Possible fall detected'), findsNothing);
  });

  testWidgets('Possible fall demo CALL FOR HELP before expiry', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1200));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });

    var now = DateTime.utc(2026, 9, 21, 15);
    final controller = FallConfirmationPreviewController(
      demoTimeout: const Duration(seconds: 10),
      clock: () => now,
      tickerFactory: (period, onTick) {
        final timer = Timer(period, () {});
        timer.cancel();
        return timer;
      },
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: FallConfirmationDemoScreen(controller: controller)),
    );
    await tester.pump();

    expect(controller.status, FallConfirmationStatus.possibleFall);
    now = now.add(const Duration(seconds: 2));
    final help = find.text('CALL FOR HELP');
    await tester.ensureVisible(help);
    await tester.tap(help);
    await tester.pumpAndSettle();

    expect(controller.status, FallConfirmationStatus.emergencyUserRequested);
    expect(find.text('Help request recorded'), findsOneWidget);
    expect(find.text('You selected CALL FOR HELP.'), findsOneWidget);
    expect(find.text('Not sent — demo only'), findsOneWidget);
    expect(find.text('Not applicable — demo only'), findsOneWidget);
    expect(find.textContaining('on the way'), findsOneWidget);

    now = now.add(const Duration(seconds: 30));
    controller.handleTick();
    await tester.pump();
    expect(controller.status, FallConfirmationStatus.emergencyUserRequested);
  });

  testWidgets('Possible fall demo expiry shows no-response result', (
    WidgetTester tester,
  ) async {
    var now = DateTime.utc(2026, 9, 21, 16);
    final controller = FallConfirmationPreviewController(
      demoTimeout: const Duration(seconds: 10),
      clock: () => now,
      tickerFactory: (period, onTick) {
        final timer = Timer(period, () {});
        timer.cancel();
        return timer;
      },
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: FallConfirmationDemoScreen(controller: controller)),
    );
    await tester.pump();

    now = now.add(const Duration(seconds: 10));
    controller.handleTick();
    await tester.pumpAndSettle();

    expect(controller.status, FallConfirmationStatus.emergencyNoResponse);
    expect(find.text('No response received'), findsOneWidget);
    expect(find.text('The response period expired.'), findsOneWidget);
    expect(find.text('Not sent — demo only'), findsOneWidget);
    expect(find.textContaining('CALL FOR HELP.'), findsNothing);
  });

  testWidgets(
    'Possible fall confirmation narrow viewport keeps actions reachable',
    (WidgetTester tester) async {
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

      var now = DateTime.utc(2026, 9, 21, 17);
      final controller = FallConfirmationPreviewController(
        demoTimeout: const Duration(seconds: 10),
        clock: () => now,
        tickerFactory: (period, onTick) {
          final timer = Timer(period, () {});
          timer.cancel();
          return timer;
        },
      );

      await tester.pumpWidget(
        MaterialApp(home: FallConfirmationDemoScreen(controller: controller)),
      );
      await tester.pump();

      final imOk = find.text("I'M OK");
      final help = find.text('CALL FOR HELP');
      await tester.ensureVisible(imOk);
      await tester.pumpAndSettle();
      await tester.ensureVisible(help);
      await tester.pumpAndSettle();

      expect(imOk, findsOneWidget);
      expect(help, findsOneWidget);
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      controller.dispose();
    },
  );

  testWidgets('Login shows all four role development previews', (
    WidgetTester tester,
  ) async {
    await useTallSurface(tester);
    await tester.pumpWidget(const EfrpsApp());

    expect(find.text('Development preview: Patient dashboard'), findsOneWidget);
    expect(
      find.text('Development preview: Caretaker dashboard'),
      findsOneWidget,
    );
    expect(
      find.text('Development preview: Hospital dashboard'),
      findsOneWidget,
    );
    expect(find.text('Development preview: Admin dashboard'), findsOneWidget);

    await tester.ensureVisible(
      find.text('Development preview: Admin dashboard'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    expect(find.text('Admin'), findsNothing);
  });
}
