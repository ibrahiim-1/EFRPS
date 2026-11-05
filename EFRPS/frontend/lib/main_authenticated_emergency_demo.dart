/// Opt-in Android debug emergency target; real login/FCM and local incident reads.
/// No registration restore, permission prompt or send is started automatically.
library;

import 'main_authenticated_enrollment_demo.dart' as bootstrap;

void main() => bootstrap.startAuthenticatedEnrollmentDemo(emergencyDemo: true);
