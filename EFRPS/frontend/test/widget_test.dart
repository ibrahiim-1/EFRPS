import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';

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
}
