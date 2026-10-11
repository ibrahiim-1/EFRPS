import 'package:flutter_test/flutter_test.dart';

import 'support/test_efrps_app.dart';

void main() {
  testWidgets('local test banner visible when requested', (tester) async {
    await pumpTestEfrpsApp(
      tester,
      enableDevelopmentPreviews: false,
      showLocalTestEnvironmentBanner: true,
    );
    expect(
      find.text('Local test environment — synthetic data'),
      findsOneWidget,
    );
  });

  testWidgets('local test banner hidden by default', (tester) async {
    await pumpTestEfrpsApp(tester, enableDevelopmentPreviews: false);
    expect(find.text('Local test environment — synthetic data'), findsNothing);
  });

  testWidgets(
    'development preview links hidden when enableDevelopmentPreviews is false',
    (tester) async {
      await pumpTestEfrpsApp(tester, enableDevelopmentPreviews: false);
      expect(
        find.text('Development preview: Patient dashboard'),
        findsNothing,
      );
      expect(
        find.text('Development preview: Caretaker dashboard'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'development preview links shown when enableDevelopmentPreviews is true',
    (tester) async {
      await pumpTestEfrpsApp(tester, enableDevelopmentPreviews: true);
      expect(
        find.text('Development preview: Patient dashboard'),
        findsOneWidget,
      );
    },
  );
}
