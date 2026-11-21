import 'package:flutter/material.dart';

import '../../../core/push/push_bridge_transport.dart';
import '../../authenticated_enrollment_demo/authenticated_enrollment_demo_config.dart';
import '../../authenticated_enrollment_demo/demo_account_session.dart';
import 'authenticated_patient_monitoring_page.dart';

const patientMonitoringAppName = 'efrps-patient-monitoring';
typedef PatientMonitoringSession = DemoAccountSession;

/// Preserves the existing Patient app name and its persisted independent login.
class PatientMonitoringEntry extends StatelessWidget {
  const PatientMonitoringEntry({
    super.key,
    required this.config,
    required this.transport,
    required this.active,
    this.pageKey,
    this.onCreateAccount,
  });
  final AuthenticatedEnrollmentDemoConfig config;
  final PushBridgeTransport transport;
  final bool active;
  final GlobalKey<AuthenticatedPatientMonitoringPageState>? pageKey;
  final VoidCallback? onCreateAccount;

  @override
  Widget build(BuildContext context) => DemoAccountEntry(
    config: config,
    area: DemoAccountArea.patient,
    presentationAccountsTransport: transport,
    builder: (session) => AuthenticatedPatientMonitoringPage(
      key: pageKey,
      scope: session,
      active: active,
      transport: transport,
      onCreateAccount: onCreateAccount,
    ),
  );
}
