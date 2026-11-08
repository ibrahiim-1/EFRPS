import 'package:flutter/material.dart';

import '../../core/push/authenticated_emergency_alert_controller.dart';

class AuthenticatedEmergencyPanel extends StatelessWidget {
  const AuthenticatedEmergencyPanel({required this.controller, super.key});
  final AuthenticatedEmergencyAlertController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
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
            const SizedBox(height: 12),
            const Text(
              'Hospital response',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            if (incident.hospital case final hospital?) ...[
              Text(
                'Assigned hospital: ${hospital.assignedHospital?.name ?? 'Not assigned'}',
              ),
              Text('Routing: ${hospital.routingLabel}'),
              if (hospital.latestResponse case final response?) ...[
                Text(
                  'Latest hospital-reported response: ${response.status.label}',
                ),
                Text('Reported by: ${response.hospitalName}'),
                Text('Response recorded (UTC): ${response.recordedAt}'),
              ] else
                const Text('No hospital response recorded yet.'),
              if (hospital.dispatchedAt case final dispatchedAt?) ...[
                Text('Dispatch reported (UTC): $dispatchedAt'),
                const Text(
                  'Dispatch is hospital-reported; vehicle arrival is not confirmed.',
                ),
              ],
            ] else
              const Text(
                'Hospital response information is unavailable for this incident.',
              ),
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
