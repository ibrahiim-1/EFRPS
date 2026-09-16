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
}
