import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_models.dart';
import '../../../core/auth/auth_models.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../emergency/presentation/fall_confirmation_demo_screen.dart';
import 'activity_history_screen.dart';
import 'authenticated_activity_history_screen.dart';
import 'authenticated_dashboard_risk_summary.dart';
import 'authenticated_incident_log_screen.dart';
import 'authenticated_risk_assessment_screen.dart';
import 'caretaker_links_screen.dart';
import 'emergency_incident_log_screen.dart';
import 'patient_profile_screen.dart';
import 'risk_assessment_screen.dart';
import 'sample_activity_history_preview_screen.dart';
import 'sample_incident_log_preview_screen.dart';
import 'sample_risk_assessment_preview_screen.dart';
import 'wearable_readiness_preview_screen.dart';
import 'wearable_status_screen.dart';

/// Patient dashboard showing the disconnected / no-data state from Figure 4.9(b).
///
/// Monitoring start/stop controls are intentionally omitted: monitoring is
/// expected to run automatically when the system is active and ready.
class PatientDashboardScreen extends StatelessWidget {
  const PatientDashboardScreen({
    super.key,
    this.isDevelopmentPreview = false,
    this.accountIdentity,
    this.accountProfile,
    this.onSignOut,
  });

  /// When true, labels this screen as a development preview entry (not login).
  final bool isDevelopmentPreview;

  /// Authenticated identity when opened from [AccountSessionReady].
  final AuthenticatedIdentity? accountIdentity;

  /// Authenticated account profile when opened from [AccountSessionReady].
  final AccountProfile? accountProfile;

  final Future<void> Function()? onSignOut;

  void _showMessage(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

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
                        if (isDevelopmentPreview) ...[
                          const _PreviewBanner(),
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
                              child: const Text('‹  Back to sign in'),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ] else if (accountProfile != null) ...[
                          _AuthenticatedAccountBanner(
                            displayName: accountProfile!.displayName,
                            email: accountProfile!.email,
                            onSignOut: onSignOut,
                          ),
                          const SizedBox(height: 16),
                        ],
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'EFRPS',
                                style: TextStyle(
                                  color: AppColors.teal,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  height: 1.2,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                if (isDevelopmentPreview) {
                                  if (DevelopmentPatientProfile.maybeOf(
                                        context,
                                      ) ==
                                      null) {
                                    _showMessage(
                                      context,
                                      'Profile is available in the development '
                                      'patient preview only.',
                                    );
                                    return;
                                  }
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const PatientProfileScreen(),
                                    ),
                                  );
                                  return;
                                }
                                if (accountIdentity == null ||
                                    accountProfile == null) {
                                  _showMessage(
                                    context,
                                    'Profile requires a signed-in Patient '
                                    'account.',
                                  );
                                  return;
                                }
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const PatientProfileScreen(
                                      mode: PatientProfileMode.authenticated,
                                    ),
                                  ),
                                );
                              },
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('Profile'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Your dashboard',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const _StatusCard(
                          title: 'Wearable disconnected',
                          lines: [
                            'Sensor monitoring unavailable',
                            'No sensor data received yet',
                          ],
                        ),
                        const SizedBox(height: 16),
                        const DashboardInfoCard(
                          label: 'Current activity',
                          value: 'Unavailable',
                          detail:
                              'Connect your wearable to receive movement observations.',
                        ),
                        const SizedBox(height: 16),
                        if (!isDevelopmentPreview &&
                            accountIdentity != null &&
                            AppSessionScope.maybeOf(context) != null)
                          const AuthenticatedDashboardRiskSummary()
                        else
                          const DashboardInfoCard(
                            label: 'Latest risk assessment',
                            value: 'No assessment available',
                            detail:
                                'The risk score is not a percentage chance of falling.',
                          ),
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const WearableStatusScreen(),
                              ),
                            );
                          },
                          child: const Text('Wearable status'),
                        ),
                        if (kDebugMode && isDevelopmentPreview) ...[
                          const SizedBox(height: 16),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      const WearableReadinessPreviewScreen(),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Wearable readiness',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      const FallConfirmationDemoScreen(),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Possible fall',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      const SampleRiskAssessmentPreviewScreen(),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Sample risk assessment',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      const SampleIncidentLogPreviewScreen(),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Sample incident log',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      const SampleActivityHistoryPreviewScreen(),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Sample activity history',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        _DashboardActionButton(
                          label: 'Activity history',
                          onPressed: () {
                            final authenticated =
                                !isDevelopmentPreview &&
                                AppSessionScope.maybeOf(context) != null;
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => authenticated
                                    ? const AuthenticatedActivityHistoryScreen()
                                    : const ActivityHistoryScreen(),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _DashboardActionButton(
                          label: 'Risk assessment',
                          onPressed: () {
                            final authenticated =
                                !isDevelopmentPreview &&
                                AppSessionScope.maybeOf(context) != null;
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => authenticated
                                    ? const AuthenticatedRiskAssessmentScreen()
                                    : const RiskAssessmentScreen(),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _DashboardActionButton(
                          label: 'Emergency Incident Log',
                          onPressed: () {
                            final authenticated =
                                !isDevelopmentPreview &&
                                AppSessionScope.maybeOf(context) != null;
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => authenticated
                                    ? const AuthenticatedIncidentLogScreen()
                                    : const EmergencyIncidentLogScreen(),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _DashboardActionButton(
                          label: 'Manage caretaker links',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const CaretakerLinksScreen(),
                              ),
                            );
                          },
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

/// Reusable content card used for activity and risk summary blocks.
class DashboardInfoCard extends StatelessWidget {
  const DashboardInfoCard({
    super.key,
    required this.label,
    required this.value,
    required this.detail,
  });

  final String label;
  final String value;
  final String detail;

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
              fontSize: 24,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            detail,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 14,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.title, required this.lines});

  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$title. ${lines.join('. ')}',
      child: Container(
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
              title,
              style: const TextStyle(
                color: AppColors.statusDisconnectedTitle,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 8),
            for (final line in lines) ...[
              Text(
                line,
                style: const TextStyle(
                  color: AppColors.label,
                  fontSize: 16,
                  fontWeight: FontWeight.w400,
                  height: 1.35,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DashboardActionButton extends StatelessWidget {
  const _DashboardActionButton({required this.label, required this.onPressed});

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

class _AuthenticatedAccountBanner extends StatelessWidget {
  const _AuthenticatedAccountBanner({
    required this.displayName,
    required this.email,
    this.onSignOut,
  });

  final String displayName;
  final String email;
  final Future<void> Function()? onSignOut;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            displayName,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            email,
            style: const TextStyle(color: AppColors.muted, fontSize: 14),
          ),
          if (onSignOut != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => onSignOut!(),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Sign out'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner();

  @override
  Widget build(BuildContext context) {
    final demo = DevelopmentLinkDemo.maybeOf(context);
    final profileScope = DevelopmentPatientProfile.maybeOf(context);
    final name = profileScope != null
        ? profileScope.profileService
              .profileFor(profileScope.patientId)
              .displayName
        : (demo?.patient.displayName ?? 'Bilal Ahmed');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        'Development preview — $name demo patient. Shared in-memory '
        'link and profile demo; restarting the app resets this state. Not an '
        'authenticated session.',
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
