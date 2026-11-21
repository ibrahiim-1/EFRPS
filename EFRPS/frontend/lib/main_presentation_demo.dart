import 'features/presentation_demo/presentation_demo_app.dart';
import 'main_authenticated_enrollment_demo.dart' as bootstrap;

void main() => bootstrap.startAuthenticatedEnrollmentDemo(
  emergencyDemo: true,
  usePresentationAccounts: true,
  appBuilder: (scope) => PresentationDemoApp(scope: scope),
);
