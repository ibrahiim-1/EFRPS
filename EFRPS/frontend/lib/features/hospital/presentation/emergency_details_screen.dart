import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/incidents/incident_models.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sample_emergency_incident.dart';
import 'response_update_screen.dart';

String formatIncidentTimestamp(DateTime value) {
  final utc = value.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)} UTC';
}

/// Hospital emergency details (Figure 4.13(a)).
///
/// Use [EmergencyDetailsScreen.sample] for the disconnected DEMO-001 fixture,
/// or [EmergencyDetailsScreen.live] for the shared [IncidentService].
class EmergencyDetailsScreen extends StatefulWidget {
  /// Sample-only presentation fixture (independent of the live demo list).
  // ignore: prefer_const_constructors_in_immutables
  EmergencyDetailsScreen.sample({
    super.key,
    required SampleEmergencyIncident incident,
    this.isDevelopmentPreview = false,
  }) : sampleIncident = incident,
       incidentId = null;

  /// Live details backed by the shared in-memory incident service.
  const EmergencyDetailsScreen.live({
    super.key,
    required String this.incidentId,
  }) : sampleIncident = null,
       isDevelopmentPreview = true;

  final SampleEmergencyIncident? sampleIncident;
  final String? incidentId;

  /// When true on sample mode, shows the sample response-update entry.
  final bool isDevelopmentPreview;

  bool get isLive => incidentId != null;

  @override
  State<EmergencyDetailsScreen> createState() => _EmergencyDetailsScreenState();
}

class _EmergencyDetailsScreenState extends State<EmergencyDetailsScreen> {
  bool _busy = false;
  String? _errorMessage;

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _acknowledgeLive() {
    if (_busy) {
      return;
    }
    final scope = DevelopmentHospitalIncidents.maybeOf(context);
    if (scope == null || widget.incidentId == null) {
      setState(() {
        _errorMessage = 'Incident service is not available in this preview.';
      });
      return;
    }

    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      scope.incidentService.acknowledgeIncident(
        actorHospitalId: scope.hospital.hospitalId,
        actorAccountId: scope.staffAccountId,
        incidentId: widget.incidentId!,
      );
      if (!mounted) {
        return;
      }
      setState(() => _busy = false);
      _showMessage('Acknowledgement saved for this demo session.');
    } on IncidentServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _errorMessage = error.message;
      });
      _showMessage(error.message);
    }
  }

  EmergencyIncident? _loadLiveIncident(DevelopmentHospitalIncidents scope) {
    try {
      return scope.incidentService.incidentDetails(
        actorHospitalId: scope.hospital.hospitalId,
        incidentId: widget.incidentId!,
      );
    } on IncidentServiceException catch (error) {
      _errorMessage ??= error.message;
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isLive) {
      return _SampleEmergencyDetailsBody(
        incident: widget.sampleIncident!,
        isDevelopmentPreview: widget.isDevelopmentPreview,
        onAcknowledgePreview: () {
          _showMessage(
            'Preview only. Incident acknowledgement is not connected yet.',
          );
        },
      );
    }

    final scope = DevelopmentHospitalIncidents.maybeOf(context);
    if (scope == null) {
      return _AccessErrorScaffold(
        message: 'Incident service is not available in this preview.',
      );
    }

    final incident = _loadLiveIncident(scope);
    if (incident == null) {
      return _AccessErrorScaffold(
        message: _errorMessage ?? 'Unable to load this incident.',
      );
    }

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
                            child: const Text('‹  Hospital dashboard'),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const _NoticeBanner(
                          text:
                              'Development preview — shared in-memory '
                              'incident. Restarting the app resets this state.',
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Emergency details',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Incident: ${incident.incidentId} · '
                          '${incident.patientDisplayName}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 20),
                        _EmergencyReasonCard(reason: incident.emergencyReason),
                        const SizedBox(height: 12),
                        _InfoCard(
                          label: 'Event time',
                          value: formatIncidentTimestamp(incident.recordedAt),
                        ),
                        const SizedBox(height: 12),
                        _NoticeStatusCard(
                          title: 'Notification status',
                          body: _deliveryLabel(incident.delivery),
                        ),
                        const SizedBox(height: 12),
                        _HospitalAcknowledgementCard(
                          acknowledgement: incident.acknowledgement,
                        ),
                        const SizedBox(height: 12),
                        _ResponseHistoryCard(history: incident.responseHistory),
                        if (_errorMessage != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _errorMessage!,
                            style: const TextStyle(
                              color: AppColors.statusDisconnectedTitle,
                              fontSize: 14,
                              height: 1.35,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: (_busy || incident.acknowledgement != null)
                              ? null
                              : _acknowledgeLive,
                          child: Text(
                            _busy
                                ? 'Saving…'
                                : incident.acknowledgement != null
                                ? 'Acknowledged'
                                : 'Acknowledge incident',
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Acknowledgement records that hospital staff '
                          'received the incident for review. It does not '
                          'confirm ambulance dispatch or treatment.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => ResponseUpdateScreen.live(
                                  incidentId: incident.incidentId,
                                ),
                              ),
                            );
                          },
                          child: const Text('Record response update'),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'An emergency record does not confirm a fall or '
                          'injury.',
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

String _deliveryLabel(NotificationDeliveryInfo delivery) {
  switch (delivery.state) {
    case NotificationDeliveryState.unknown:
      return 'Delivery not recorded';
    case NotificationDeliveryState.submittedUnconfirmed:
      return delivery.detail ?? 'Submitted; delivery confirmation unavailable';
    case NotificationDeliveryState.submissionFailed:
      return delivery.detail ?? 'Submission failed';
  }
}

class _SampleEmergencyDetailsBody extends StatelessWidget {
  const _SampleEmergencyDetailsBody({
    required this.incident,
    required this.isDevelopmentPreview,
    required this.onAcknowledgePreview,
  });

  final SampleEmergencyIncident incident;
  final bool isDevelopmentPreview;
  final VoidCallback onAcknowledgePreview;

  @override
  Widget build(BuildContext context) {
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
                            child: const Text('‹  Hospital dashboard'),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const _NoticeBanner(
                          text: 'Preview — fictional emergency incident',
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Emergency details',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Incident: ${incident.incidentId} · '
                          '${incident.patientDisplayName}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const _EmergencyReasonCard(
                          reason: EmergencyIncidentReason.userRequested,
                        ),
                        const SizedBox(height: 12),
                        const _InfoCard(
                          label: 'Event time',
                          value: 'Unavailable',
                        ),
                        const SizedBox(height: 12),
                        const _NoticeStatusCard(
                          title: 'Notification status',
                          body: 'Delivery not confirmed',
                        ),
                        const SizedBox(height: 12),
                        const _SectionCard(
                          title: 'Hospital response',
                          body: 'No acknowledgement recorded',
                        ),
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: onAcknowledgePreview,
                          child: const Text('Acknowledge incident'),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Acknowledgement records that hospital staff '
                          'received the incident for review. It does not '
                          'confirm ambulance dispatch or treatment.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                            height: 1.4,
                          ),
                        ),
                        if (kDebugMode && isDevelopmentPreview) ...[
                          const SizedBox(height: 16),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => ResponseUpdateScreen.sample(
                                    incident: incident,
                                  ),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Response update',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        const Text(
                          'An emergency record does not confirm a fall or '
                          'injury.',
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

class _AccessErrorScaffold extends StatelessWidget {
  const _AccessErrorScaffold({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('‹  Hospital dashboard'),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                message,
                style: const TextStyle(
                  color: AppColors.statusDisconnectedTitle,
                  fontSize: 16,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.text});

  final String text;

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
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          height: 1.35,
        ),
      ),
    );
  }
}

class _EmergencyReasonCard extends StatelessWidget {
  const _EmergencyReasonCard({required this.reason});

  final EmergencyIncidentReason reason;

  @override
  Widget build(BuildContext context) {
    final isHelp = reason == EmergencyIncidentReason.userRequested;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.statusDisconnectedFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.statusDisconnectedBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isHelp ? 'Emergency: help requested' : 'Emergency: no response',
            style: const TextStyle(
              color: AppColors.statusDisconnectedTitle,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            isHelp
                ? 'Patient selected CALL FOR HELP.'
                : 'The confirmation period expired without a patient response.',
            style: const TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Reason code: ${reason.code}',
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 14,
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
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoticeStatusCard extends StatelessWidget {
  const _NoticeStatusCard({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.noticeText,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.body});

  final String title;
  final String body;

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
            title,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}

class _HospitalAcknowledgementCard extends StatelessWidget {
  const _HospitalAcknowledgementCard({required this.acknowledgement});

  final HospitalAcknowledgement? acknowledgement;

  @override
  Widget build(BuildContext context) {
    final ack = acknowledgement;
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
          const Text(
            'Hospital acknowledgement',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          if (ack == null)
            const Text(
              'Not acknowledged',
              style: TextStyle(
                color: AppColors.navy,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            )
          else ...[
            const Text(
              'Acknowledged',
              style: TextStyle(
                color: AppColors.navy,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              ack.actorAccountId,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                fontWeight: FontWeight.w500,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              formatIncidentTimestamp(ack.recordedAt),
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                fontWeight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ResponseHistoryCard extends StatelessWidget {
  const _ResponseHistoryCard({required this.history});

  final List<HospitalResponseHistoryEntry> history;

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
          const Text(
            'Response history',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          if (history.isEmpty)
            const Text(
              'No response updates recorded',
              style: TextStyle(
                color: AppColors.navy,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            )
          else
            for (var i = 0; i < history.length; i++) ...[
              if (i > 0) const SizedBox(height: 14),
              Text(
                history[i].status.label,
                style: const TextStyle(
                  color: AppColors.navy,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
              if (history[i].note != null) ...[
                const SizedBox(height: 4),
                Text(
                  history[i].note!,
                  style: const TextStyle(
                    color: AppColors.label,
                    fontSize: 15,
                    height: 1.35,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                '${history[i].actorAccountId} · '
                '${formatIncidentTimestamp(history[i].recordedAt)}',
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 14,
                  height: 1.35,
                ),
              ),
            ],
        ],
      ),
    );
  }
}
