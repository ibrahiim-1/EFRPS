import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/incidents/demo_hospital_incidents.dart';
import '../../../core/incidents/incident_models.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sample_emergency_incident.dart';
import 'emergency_details_screen.dart';

/// Hospital dashboard (Figure 4.13 context).
///
/// In the development preview, assigned incidents come from the shared
/// [IncidentService]. The independent sample emergency preview remains
/// separate and does not populate this list.
class HospitalDashboardScreen extends StatefulWidget {
  const HospitalDashboardScreen({
    super.key,
    this.isDevelopmentPreview = false,
    this.backLabel = 'Back to sign in',
  });

  /// When true, labels this screen as a development preview entry (not login).
  final bool isDevelopmentPreview;
  final String backLabel;

  @override
  State<HospitalDashboardScreen> createState() =>
      _HospitalDashboardScreenState();
}

class _HospitalDashboardScreenState extends State<HospitalDashboardScreen> {
  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _refresh() {
    final scope = DevelopmentHospitalIncidents.maybeOf(context);
    if (scope == null) {
      _showMessage('Incident retrieval is not connected yet.');
      return;
    }
    setState(() {});
    _showMessage('Local demo incidents refreshed.');
  }

  @override
  Widget build(BuildContext context) {
    final isDevelopmentPreview = widget.isDevelopmentPreview;
    final scope = DevelopmentHospitalIncidents.maybeOf(context);
    final assignedHospital = scope?.assignedHospital;
    List<EmergencyIncident> incidents = const [];
    String? loadError;
    if (scope != null && isDevelopmentPreview) {
      try {
        incidents = scope.incidentService.incidentsForHospital(
          actorHospitalId: scope.hospital.hospitalId,
        );
      } on IncidentServiceException catch (error) {
        loadError = error.message;
      }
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
                        if (isDevelopmentPreview) ...[
                          _PreviewBanner(
                            hospitalName: scope?.hospital.displayName,
                          ),
                          const SizedBox(height: 16),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: () {
                                Navigator.of(
                                  context,
                                  rootNavigator: true,
                                ).pop();
                              },
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text('‹  ${widget.backLabel}'),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        const Text(
                          'EFRPS',
                          style: TextStyle(
                            color: AppColors.teal,
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Hospital dashboard',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        if (scope != null && isDevelopmentPreview) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Viewing as ${scope.hospital.displayName} '
                            '(demo hospital)',
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 15,
                              height: 1.35,
                            ),
                          ),
                          if (assignedHospital != null) ...[
                            const SizedBox(height: 12),
                            const Text('Demo hospital'),
                            DropdownButton<String>(
                              isExpanded: true,
                              value: scope.hospital.hospitalId,
                              items: [
                                for (final hospital in [
                                  kDemoIncidentHospital,
                                  assignedHospital,
                                ])
                                  DropdownMenuItem(
                                    value: hospital.hospitalId,
                                    child: Text(hospital.displayName),
                                  ),
                              ],
                              onChanged: (hospitalId) {
                                if (hospitalId != null) {
                                  scope.onSelectHospital?.call(hospitalId);
                                }
                              },
                            ),
                          ],
                        ],
                        const SizedBox(height: 24),
                        const Text(
                          'Assigned incidents',
                          style: TextStyle(
                            color: AppColors.label,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (loadError != null)
                          _ErrorCard(message: loadError)
                        else if (incidents.isEmpty)
                          const _EmptyIncidentsCard()
                        else
                          for (final incident in incidents) ...[
                            _IncidentCard(
                              incident: incident,
                              onOpen: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => EmergencyDetailsScreen.live(
                                      incidentId: incident.incidentId,
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                          ],
                        if (kDebugMode && isDevelopmentPreview) ...[
                          const SizedBox(height: 4),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => EmergencyDetailsScreen.sample(
                                    incident: kSampleEmergencyIncident,
                                    isDevelopmentPreview: true,
                                  ),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Sample emergency incident',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: _refresh,
                          child: const Text('Refresh incidents'),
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

class _IncidentCard extends StatelessWidget {
  const _IncidentCard({required this.incident, required this.onOpen});

  final EmergencyIncident incident;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final reasonLabel =
        incident.emergencyReason == EmergencyIncidentReason.userRequested
        ? 'Help requested'
        : 'No response';

    return Material(
      color: AppColors.cardFill,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${incident.incidentId} · ${incident.patientDisplayName}',
                style: const TextStyle(
                  color: AppColors.navy,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Emergency: $reasonLabel',
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 15,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                incident.acknowledgement == null
                    ? 'Acknowledgement: none'
                    : 'Acknowledgement: recorded',
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 14,
                  height: 1.35,
                ),
              ),
            ],
          ),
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
            'Emergency incidents assigned to your hospital will appear here.',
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

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.statusDisconnectedFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.statusDisconnectedBorder),
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: AppColors.statusDisconnectedTitle,
          fontSize: 16,
          height: 1.4,
        ),
      ),
    );
  }
}

class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner({this.hospitalName});

  final String? hospitalName;

  @override
  Widget build(BuildContext context) {
    final text = hospitalName == null
        ? 'Development preview — not an authenticated session.'
        : 'Development preview — shared in-memory incident demo for '
              '$hospitalName. Restarting the app resets this state. Not an '
              'authenticated session.';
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
