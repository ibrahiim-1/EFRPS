import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/patient_fall_event_records.dart';
import 'emergency_incident_log_screen.dart';

/// Patient-facing details for one recorded fall event.
///
/// Shows the recorded outcome and times only. Notification delivery and
/// hospital acknowledgement are separate from the outcome; the reference
/// records hold neither, so those fields say so rather than implying a
/// result. Model fields (probability, window counts) are not shown here.
class PatientIncidentDetailsScreen extends StatelessWidget {
  const PatientIncidentDetailsScreen({
    super.key,
    required this.patientId,
    required this.event,
    this.isSyntheticPreview = false,
    this.fallResponsePanel,
  });

  final String patientId;
  final PatientFallEventRecord event;
  final bool isSyntheticPreview;

  /// Optional patient-owned fall-response UI (Stage 2).
  final Widget? fallResponsePanel;

  static const String _notInRecord = 'Not available in this reference record';

  @override
  Widget build(BuildContext context) {
    final emergency = event.isEmergency;

    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 48,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppTheme.dashboardMaxWidth,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('‹  Emergency Incident Log'),
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Incident details',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        if (isSyntheticPreview) ...[
                          const SizedBox(height: 16),
                          const IncidentPreviewBanner(),
                        ],
                        const SizedBox(height: 20),
                        _OutcomeCard(event: event, emergency: emergency),
                        if (fallResponsePanel != null) ...[
                          const SizedBox(height: 20),
                          fallResponsePanel!,
                        ],
                        const SizedBox(height: 12),
                        _InfoCard(label: 'Event ID', value: event.eventId),
                        const SizedBox(height: 12),
                        _InfoCard(label: 'Started', value: event.startedAt),
                        const SizedBox(height: 12),
                        _InfoCard(
                          label: 'Resolved',
                          value: event.resolvedAt ?? 'Not resolved',
                        ),
                        if (emergency) ...[
                          const SizedBox(height: 12),
                          const _InfoCard(
                            label: 'Notification delivery',
                            value: _notInRecord,
                          ),
                          const SizedBox(height: 12),
                          const _InfoCard(
                            label: 'Hospital acknowledgement',
                            value: _notInRecord,
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'A recorded request does not mean that someone '
                            'has received it or that help is on the way.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 16,
                              fontWeight: FontWeight.w400,
                              height: 1.4,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        const Text(
                          'An emergency record does not confirm a fall or injury.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _OutcomeCard extends StatelessWidget {
  const _OutcomeCard({required this.event, required this.emergency});

  final PatientFallEventRecord event;
  final bool emergency;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: emergency
            ? AppColors.statusDisconnectedFill
            : AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: emergency
              ? AppColors.statusDisconnectedBorder
              : AppColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            event.outcomeTitle,
            style: TextStyle(
              color: emergency
                  ? AppColors.statusDisconnectedTitle
                  : AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            event.outcomeExplanation,
            style: const TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Recorded outcome: ${event.status.code}',
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 14,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}
