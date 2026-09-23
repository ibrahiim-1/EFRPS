import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/patient_fall_event_records.dart';
import 'patient_incident_details_screen.dart';

/// Patient emergency incident log, styled after Figure 4.11(c).
///
/// Product title is “Emergency Incident Log” (prototype label: “Incident
/// history”). With no [history], this is the empty presentation. With a
/// history, it lists that record set newest first and opens a details view.
///
/// List items preserve these runtime outcome distinctions:
/// - Dismissed possible fall: patient selected I'M OK.
/// - User-requested emergency: patient selected CALL FOR HELP.
/// - No-response emergency: the confirmation period expired.
class EmergencyIncidentLogScreen extends StatelessWidget {
  const EmergencyIncidentLogScreen({
    super.key,
    this.history,
    this.isSyntheticPreview = false,
    this.viewedPatientName,
    this.backLabel = '‹  Dashboard',
  });

  final PatientFallEventHistory? history;

  /// Labels a populated screen as the synthetic reference preview.
  final bool isSyntheticPreview;

  /// Optional caretaker-facing identity for the patient being viewed.
  final String? viewedPatientName;

  final String backLabel;

  @override
  Widget build(BuildContext context) {
    final history = this.history;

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
                        _DashboardBackButton(
                          label: backLabel,
                          viewedPatientName: viewedPatientName,
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Emergency Incident Log',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        if (history != null && isSyntheticPreview) ...[
                          const SizedBox(height: 16),
                          const IncidentPreviewBanner(),
                        ],
                        const SizedBox(height: 20),
                        const _SectionLabel(text: 'All recorded incidents'),
                        const SizedBox(height: 16),
                        if (history == null)
                          const _EmptyIncidentsCard()
                        else
                          _IncidentList(
                            history: history,
                            isSyntheticPreview: isSyntheticPreview,
                          ),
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

class _IncidentList extends StatelessWidget {
  const _IncidentList({
    required this.history,
    required this.isSyntheticPreview,
  });

  final PatientFallEventHistory history;
  final bool isSyntheticPreview;

  @override
  Widget build(BuildContext context) {
    final events = history.newestFirst;
    if (events.isEmpty) {
      return const _EmptyIncidentsCard();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < events.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _IncidentCard(
            event: events[i],
            onViewDetails: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PatientIncidentDetailsScreen(
                    patientId: history.patientId,
                    event: events[i],
                    isSyntheticPreview: isSyntheticPreview,
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

class _IncidentCard extends StatelessWidget {
  const _IncidentCard({required this.event, required this.onViewDetails});

  final PatientFallEventRecord event;
  final VoidCallback onViewDetails;

  @override
  Widget build(BuildContext context) {
    final emergency = event.isEmergency;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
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
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Event time: ${event.startedAt}',
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            event.responseLine,
            style: const TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onViewDetails,
              child: Text(
                emergency ? 'View response details ›' : 'View details ›',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashboardBackButton extends StatelessWidget {
  const _DashboardBackButton({
    this.label = '‹  Dashboard',
    this.viewedPatientName,
  });

  final String label;
  final String? viewedPatientName;

  @override
  Widget build(BuildContext context) {
    return Column(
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
            child: Text(label),
          ),
        ),
        if (viewedPatientName != null) ...[
          const SizedBox(height: 12),
          Text(
            'Viewing records for $viewedPatientName',
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
        ],
      ],
    );
  }
}

/// Shared banner for the synthetic incident previews.
class IncidentPreviewBanner extends StatelessWidget {
  const IncidentPreviewBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: const Text(
        'Preview — synthetic reference incidents',
        style: TextStyle(
          color: AppColors.noticeText,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          height: 1.35,
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.label,
          fontSize: 17,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _EmptyIncidentsCard extends StatelessWidget {
  const _EmptyIncidentsCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'No incident records available',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Possible-fall alerts and emergency outcomes will appear here.',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w400,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
