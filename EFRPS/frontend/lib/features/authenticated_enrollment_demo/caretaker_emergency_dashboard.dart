import 'package:flutter/material.dart';

import '../../core/push/authenticated_emergency_alert_controller.dart';

/// Presentation only; the existing controller authorizes every incident read.
class CaretakerEmergencyDashboard extends StatelessWidget {
  const CaretakerEmergencyDashboard({
    required this.controller,
    this.linkedPatients,
    super.key,
  });
  final AuthenticatedEmergencyAlertController controller;
  final Widget? linkedPatients;

  String _time(BuildContext context, String value) {
    final time = DateTime.tryParse(value)?.toLocal();
    if (time == null) return 'Time unavailable';
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatCompactDate(time)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: true)}';
  }

  Widget _card(
    BuildContext context,
    String title,
    List<Widget> children, {
    bool attention = false,
  }) => Card(
    color: attention ? Theme.of(context).colorScheme.errorContainer : null,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final incident = controller.incident;
      final hospital = incident?.hospital;
      final response = hospital?.latestResponse;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _card(
            context,
            incident == null ? 'Emergency alerts' : 'Emergency incident',
            [
              if (controller.banner != null) ...[
                const Text('A new emergency alert is waiting for review.'),
                FilledButton.icon(
                  key: const Key('emergency-open'),
                  onPressed: controller.openBanner,
                  icon: const Icon(Icons.notification_important_outlined),
                  label: const Text('Open emergency alert'),
                ),
                TextButton(
                  onPressed: controller.dismissBanner,
                  child: const Text('Dismiss banner'),
                ),
              ],
              if (incident == null) ...[
                if (controller.phase == AuthenticatedEmergencyPhase.idle &&
                    controller.banner == null)
                  const Text(
                    'Waiting for an emergency alert. You can also reopen a recent emergency below.',
                  ),
                if (controller.phase == AuthenticatedEmergencyPhase.checking)
                  const Text('Checking current incident access…'),
                if (controller.phase ==
                    AuthenticatedEmergencyPhase.waitingForAccount)
                  const Text(
                    'A verified active Caretaker account is required to review the alert.',
                  ),
                if (controller.phase ==
                    AuthenticatedEmergencyPhase.unavailable) ...[
                  const Text(
                    'Incident details are unavailable. Access or connection may have changed.',
                  ),
                  TextButton(
                    onPressed: controller.retry,
                    child: const Text('Check access again'),
                  ),
                ],
              ] else ...[
                Text(
                  incident.fall.record.outcomeTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  'Latest hospital response',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (hospital == null)
                  const Text(
                    'Hospital response information is unavailable for this incident.',
                  )
                else ...[
                  Text(
                    'Assigned hospital: ${hospital.assignedHospital?.name ?? 'Not assigned'}',
                  ),
                  Text(hospital.routingLabel),
                  if (response != null) ...[
                    Text(
                      'Hospital reported: ${response.status.label}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text('Reported by: ${response.hospitalName}'),
                    Text(
                      'Response recorded: ${_time(context, response.recordedAt)}',
                    ),
                  ] else
                    const Text('No hospital response recorded yet.'),
                  if (hospital.dispatchedAt case final dispatch?) ...[
                    Text('Dispatch reported: ${_time(context, dispatch)}'),
                    const Text(
                      'Dispatch is hospital-reported; vehicle arrival is not confirmed.',
                    ),
                  ],
                ],
                const SizedBox(height: 8),
                const Text(
                  'Access and hospital response are rechecked while this view is open.',
                ),
                ExpansionTile(
                  key: ValueKey(
                    'caretaker-incident-details-${incident.alert.caretakerId}-${incident.alert.linkId}-${incident.alert.fallDocumentId}',
                  ),
                  title: const Text('Incident details'),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText('Patient: ${incident.alert.patientId}'),
                    SelectableText(
                      'Incident: ${incident.alert.fallDocumentId}',
                    ),
                    SelectableText('Link: ${incident.alert.linkId}'),
                    Text('Started: ${incident.fall.record.startedAt}'),
                    Text('Resolved: ${incident.fall.record.resolvedAt}'),
                    if (response != null)
                      Text('Response recorded (UTC): ${response.recordedAt}'),
                    if (hospital?.dispatchedAt case final dispatch?)
                      Text('Dispatch reported (UTC): $dispatch'),
                  ],
                ),
                OutlinedButton(
                  onPressed: controller.closeIncident,
                  child: const Text('Close incident'),
                ),
              ],
            ],
            attention: incident != null || controller.banner != null,
          ),
          ?linkedPatients,
          _card(context, 'Recent emergencies', [
            const Text(
              'Reopen a saved emergency, including after restarting the app. Each incident is checked again before opening.',
            ),
            OutlinedButton.icon(
              onPressed:
                  controller.canLoadRecent &&
                      controller.recentPhase != RecentEmergencyPhase.loading
                  ? controller.loadRecent
                  : null,
              icon: const Icon(Icons.history),
              label: const Text('Load recent emergencies'),
            ),
            if (controller.recentPhase == RecentEmergencyPhase.loading)
              const Text('Checking recent emergency access…'),
            if (controller.recentPhase == RecentEmergencyPhase.unavailable)
              const Text(
                'Recent emergencies are unavailable. Check your account and connection, then load again.',
              ),
            if (controller.recentPhase == RecentEmergencyPhase.ready &&
                controller.recentItems.isEmpty)
              const Text('No accessible recent emergencies found.'),
            for (final item in controller.recentItems)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Emergency received: ${_time(context, item.createdAt)}',
                      ),
                      FilledButton(
                        onPressed: () => controller.openRecent(item),
                        child: const Text('Review emergency'),
                      ),
                      ExpansionTile(
                        key: ValueKey(
                          'recent-details-${item.payload.dedupeKey}',
                        ),
                        title: const Text('Reference details'),
                        expandedCrossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText('Patient: ${item.patientId}'),
                          SelectableText(
                            'Incident: ${item.payload.fallDocumentId}',
                          ),
                          Text('Alert created (UTC): ${item.createdAt}'),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ]),
        ],
      );
    },
  );
}
