import 'package:flutter/material.dart';

import '../../../core/links/development_link_demo.dart';
import '../../../core/records/records_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../patient/presentation/activity_history_screen.dart';
import '../../patient/presentation/emergency_incident_log_screen.dart';
import '../../patient/presentation/risk_assessment_screen.dart';
import 'caretaker_record_access.dart';
import 'caretaker_record_query_screen.dart';

/// Service-backed linked-patient summary for an active demo relationship.
class LinkedPatientLiveSummaryScreen extends StatelessWidget {
  const LinkedPatientLiveSummaryScreen({
    super.key,
    required this.patientId,
    required this.caretakerId,
  });

  final String patientId;
  final String caretakerId;

  @override
  Widget build(BuildContext context) {
    final demo = DevelopmentLinkDemo.maybeOf(context);
    final records = DevelopmentCaretakerRecords.maybeOf(context);
    if (demo == null || records == null) {
      return const CaretakerAccessUnavailableView(
        message:
            'Caretaker records are available in the development preview only.',
      );
    }

    final patientName = demo.patient.id == patientId
        ? demo.patient.displayName
        : patientId;
    final scope = CaretakerRecordAccessScope(
      caretakerId: caretakerId,
      patientId: patientId,
      patientDisplayName: patientName,
    );
    final denied = caretakerRecordsUnavailableMessage(
      context: context,
      scope: scope,
    );
    if (denied != null) {
      return CaretakerAccessUnavailableView(message: denied);
    }

    final result = records.recordsService.recordSet(
      requestingCaretakerId: caretakerId,
      patientId: patientId,
    );
    final set = result.value ?? PatientRecordSet(patientId: patientId);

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
                            child: const Text('‹  Caretaker dashboard'),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const _NoticeBanner(
                          text:
                              'Shared in-memory records demo. Refresh rereads '
                              'local state only. Restarting the app resets '
                              'this state.',
                        ),
                        const SizedBox(height: 20),
                        Text(
                          patientName,
                          style: const TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Viewing as ${demo.previewCaretaker.displayName}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Link status: Active',
                          style: TextStyle(
                            color: AppColors.teal,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const _MonitoringCard(),
                        const SizedBox(height: 12),
                        _InfoCard(
                          label: 'Latest recognised activity',
                          value: set.activityHistory == null
                              ? 'Unavailable'
                              : 'Record available',
                        ),
                        const SizedBox(height: 12),
                        _InfoCard(
                          label: 'Latest risk assessment',
                          value: set.riskAssessment == null
                              ? 'No assessment available'
                              : 'Record available',
                        ),
                        const SizedBox(height: 24),
                        _ActionRow(
                          label: 'Activity history',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => CaretakerRecordQueryScreen(
                                  scope: scope,
                                  title: 'Activity history',
                                  load: (recordsService) =>
                                      recordsService.activityHistory(
                                        requestingCaretakerId: caretakerId,
                                        patientId: patientId,
                                      ),
                                  builder: (record) => ActivityHistoryScreen(
                                    history: record,
                                    viewedPatientName: patientName,
                                    backLabel: '‹  Linked patient',
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _ActionRow(
                          label: 'Risk assessment',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => CaretakerRecordQueryScreen(
                                  scope: scope,
                                  title: 'Risk assessment',
                                  load: (recordsService) =>
                                      recordsService.riskAssessment(
                                        requestingCaretakerId: caretakerId,
                                        patientId: patientId,
                                      ),
                                  builder: (record) => RiskAssessmentScreen(
                                    snapshot: record,
                                    viewedPatientName: patientName,
                                    backLabel: '‹  Linked patient',
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _ActionRow(
                          label: 'Emergency Incident Log',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => CaretakerRecordQueryScreen(
                                  scope: scope,
                                  title: 'Emergency Incident Log',
                                  load: (recordsService) =>
                                      recordsService.incidentHistory(
                                        requestingCaretakerId: caretakerId,
                                        patientId: patientId,
                                      ),
                                  builder: (record) =>
                                      EmergencyIncidentLogScreen(
                                        history: record,
                                        viewedPatientName: patientName,
                                        backLabel: '‹  Linked patient',
                                      ),
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () {
                            final messenger = ScaffoldMessenger.of(context);
                            messenger
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Local demo records refreshed.',
                                  ),
                                ),
                              );
                          },
                          child: const Text('Refresh summary'),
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

class _MonitoringCard extends StatelessWidget {
  const _MonitoringCard();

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
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Monitoring information',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Unavailable',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
          SizedBox(height: 14),
          Text(
            'Sensor update',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Unavailable',
            style: TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          SizedBox(height: 12),
          Text(
            'Summary received',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Unavailable',
            style: TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.3,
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
              fontSize: 22,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.label,
        backgroundColor: AppColors.cardFill,
        minimumSize: const Size.fromHeight(52),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        side: const BorderSide(color: AppColors.cardBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          const Icon(Icons.chevron_right, color: AppColors.muted),
        ],
      ),
    );
  }
}
