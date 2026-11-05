import 'package:flutter/material.dart';

import '../../core/push/authenticated_emergency_alert_controller.dart';

class AuthenticatedEmergencyPanel extends StatefulWidget {
  const AuthenticatedEmergencyPanel({required this.controller, super.key});
  final AuthenticatedEmergencyAlertController controller;
  @override
  State<AuthenticatedEmergencyPanel> createState() => _PanelState();
}

class _PanelState extends State<AuthenticatedEmergencyPanel>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      widget.controller.setForeground(state == AppLifecycleState.resumed);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final incident = controller.incident;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          const Text(
            'Emergency alerts',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          if (controller.banner != null) ...[
            const Text(
              'Emergency alert received. Open to check access and review.',
            ),
            FilledButton(
              key: const Key('emergency-open'),
              onPressed: controller.openBanner,
              child: const Text('Open emergency alert'),
            ),
            TextButton(
              onPressed: controller.dismissBanner,
              child: const Text('Dismiss banner'),
            ),
          ],
          if (controller.phase == AuthenticatedEmergencyPhase.idle &&
              controller.banner == null)
            const Text('Waiting for an emergency alert.'),
          if (controller.phase == AuthenticatedEmergencyPhase.checking)
            const Text('Checking current incident access…'),
          if (controller.phase == AuthenticatedEmergencyPhase.waitingForAccount)
            const Text(
              'A verified active caretaker account is required to review the alert.',
            ),
          if (controller.phase == AuthenticatedEmergencyPhase.unavailable) ...[
            const Text(
              'Incident details are unavailable. Access or connection may have changed.',
            ),
            TextButton(
              onPressed: controller.retry,
              child: const Text('Check access again'),
            ),
          ],
          if (incident != null) ...[
            const SizedBox(height: 12),
            const Text(
              'Emergency incident',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            Text(incident.fall.record.outcomeTitle),
            SelectableText('Patient: ${incident.alert.patientId}'),
            SelectableText('Incident: ${incident.alert.fallDocumentId}'),
            Text('Started: ${incident.fall.record.startedAt}'),
            Text('Resolved: ${incident.fall.record.resolvedAt}'),
            const Text('Access is rechecked while this view is open.'),
            OutlinedButton(
              onPressed: controller.closeIncident,
              child: const Text('Close incident'),
            ),
          ],
        ],
      );
    },
  );
}
