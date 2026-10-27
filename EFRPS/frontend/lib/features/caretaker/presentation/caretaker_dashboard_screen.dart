import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_models.dart';
import '../../../core/auth/auth_models.dart';
import '../../../core/links/authenticated_link_models.dart';
import '../../../core/links/demo_link_accounts.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/links/link_models.dart';
import '../../../core/push/emergency_alert_push_feature.dart';
import '../../../core/push/emergency_alert_push_state.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sample_linked_patient.dart';
import 'authenticated_linked_patient_records_screen.dart';
import 'authenticated_enrollment_panel.dart';
import 'caretaker_profile_screen.dart';
import 'link_requests_screen.dart';
import 'linked_patient_live_summary_screen.dart';
import 'linked_patient_summary_screen.dart';
import 'unlink_requests_screen.dart';

/// Caretaker dashboard empty/linked state.
///
/// Locked workflow: patients send link requests to an existing caretaker;
/// the caretaker accepts or rejects. Unlink also requires caretaker approval.
/// Linked patients come from the shared development [LinkService] only —
/// archived risk/activity/incident fixtures are not attached here.
class CaretakerDashboardScreen extends StatelessWidget {
  const CaretakerDashboardScreen({
    super.key,
    this.isDevelopmentPreview = false,
    this.accountIdentity,
    this.accountProfile,
    this.onSignOut,
  });

  /// When true, labels this screen as a development preview entry (not login).
  final bool isDevelopmentPreview;

  final AuthenticatedIdentity? accountIdentity;
  final AccountProfile? accountProfile;
  final Future<void> Function()? onSignOut;

  @override
  Widget build(BuildContext context) {
    final demo = DevelopmentLinkDemo.maybeOf(context);
    if (demo == null && !isDevelopmentPreview) {
      final workflow = AppSessionScope.of(context).linkWorkflow;
      return ListenableBuilder(
        listenable: workflow,
        builder: (context, _) {
          return _CaretakerDashboardBody(
            isDevelopmentPreview: isDevelopmentPreview,
            accountProfile: accountProfile,
            onSignOut: onSignOut,
            demo: null,
            linkedDemo: const <CaretakerRelationship>[],
            linkedAuthenticated: workflow.activeRelationships,
            directoryEnsureError: workflow.directoryEnsureError,
            directoryEnsureLoading: workflow.directoryEnsureLoading,
            onRetryDirectoryEnsure: workflow.retryDirectoryEnsure,
          );
        },
      );
    }

    final linked = demo == null
        ? const <CaretakerRelationship>[]
        : demo.linkService.activeRelationshipsForCaretaker(
            demo.previewCaretaker.id,
          );

    return _CaretakerDashboardBody(
      isDevelopmentPreview: isDevelopmentPreview,
      accountProfile: accountProfile,
      onSignOut: onSignOut,
      demo: demo,
      linkedDemo: linked,
      linkedAuthenticated: const <AuthenticatedRelationship>[],
    );
  }
}

class _CaretakerDashboardBody extends StatelessWidget {
  const _CaretakerDashboardBody({
    required this.isDevelopmentPreview,
    required this.accountProfile,
    required this.onSignOut,
    required this.demo,
    required this.linkedDemo,
    required this.linkedAuthenticated,
    this.directoryEnsureError,
    this.directoryEnsureLoading = false,
    this.onRetryDirectoryEnsure,
  });

  final bool isDevelopmentPreview;
  final AccountProfile? accountProfile;
  final Future<void> Function()? onSignOut;
  final DevelopmentLinkDemo? demo;
  final List<CaretakerRelationship> linkedDemo;
  final List<AuthenticatedRelationship> linkedAuthenticated;
  final Object? directoryEnsureError;
  final bool directoryEnsureLoading;
  final Future<void> Function()? onRetryDirectoryEnsure;

  @override
  Widget build(BuildContext context) {
    final hasAuthenticatedLinks = linkedAuthenticated.isNotEmpty;
    final hasDemoLinks = linkedDemo.isNotEmpty;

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
                            caretakerName:
                                demo?.previewCaretaker.displayName ??
                                'demo caretaker',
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
                          const _EmergencyAlertPushEnablePanel(),
                          if (directoryEnsureError != null) ...[
                            _DirectoryUnavailableBanner(
                              loading: directoryEnsureLoading,
                              onRetry: onRetryDirectoryEnsure,
                            ),
                            const SizedBox(height: 16),
                          ],
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppColors.noticeFill,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.cardBorder),
                            ),
                            child: const Text(
                              'Linked patients and link requests below come '
                              'from your signed-in caretaker account. Patient '
                              'records remain unavailable until a later '
                              'records milestone.',
                              style: TextStyle(
                                color: AppColors.muted,
                                fontSize: 14,
                                height: 1.35,
                              ),
                            ),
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
                            if (!isDevelopmentPreview && accountProfile != null)
                              TextButton(
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const CaretakerProfileScreen(),
                                    ),
                                  );
                                },
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text('Edit profile'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Caretaker dashboard',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        if (demo case final liveDemo?) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Viewing as ${liveDemo.previewCaretaker.displayName} '
                            '(demo caretaker)',
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 15,
                              fontWeight: FontWeight.w400,
                              height: 1.35,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        const Text(
                          'Linked patients',
                          style: TextStyle(
                            color: AppColors.label,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (!hasDemoLinks && !hasAuthenticatedLinks)
                          const _EmptyLinkedPatientsCard()
                        else if (hasDemoLinks)
                          for (var i = 0; i < linkedDemo.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _LinkedPatientCard(
                              relationship: linkedDemo[i],
                              patient: demo?.patient,
                              caretakerId: demo?.previewCaretaker.id,
                            ),
                          ]
                        else
                          for (
                            var i = 0;
                            i < linkedAuthenticated.length;
                            i++
                          ) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _AuthenticatedLinkedPatientCard(
                              relationship: linkedAuthenticated[i],
                            ),
                          ],
                        if (kDebugMode && isDevelopmentPreview) ...[
                          const SizedBox(height: 16),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => LinkedPatientSummaryScreen(
                                    patient: kSampleLinkedPatient,
                                  ),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Sample linked patient',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        _DashboardActionButton(
                          label: 'Link requests',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => LinkRequestsScreen(
                                  isDevelopmentPreview: isDevelopmentPreview,
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _DashboardActionButton(
                          label: 'Unlink requests',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => UnlinkRequestsScreen(
                                  isDevelopmentPreview: isDevelopmentPreview,
                                ),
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

class _DirectoryUnavailableBanner extends StatelessWidget {
  const _DirectoryUnavailableBanner({
    required this.loading,
    required this.onRetry,
  });

  final bool loading;
  final Future<void> Function()? onRetry;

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
          const Text(
            'Directory listing unavailable',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Patients may not be able to find you by name until directory '
            'setup succeeds. Retry when your connection is ready.',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 14,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: loading || onRetry == null ? null : () => onRetry!(),
            child: Text(loading ? 'Retrying…' : 'Retry directory setup'),
          ),
        ],
      ),
    );
  }
}

class _AuthenticatedLinkedPatientCard extends StatelessWidget {
  const _AuthenticatedLinkedPatientCard({required this.relationship});

  final AuthenticatedRelationship relationship;

  @override
  Widget build(BuildContext context) {
    final name = relationship.patientDisplayName.isEmpty
        ? relationship.patientId
        : relationship.patientDisplayName;
    return Material(
      color: AppColors.cardFill,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          final scope = AppSessionScope.of(context);
          scope.recordsAccess.selectLinkedPatient(
            patientId: relationship.patientId,
            patientDisplayName: name,
          );
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AuthenticatedLinkedPatientRecordsScreen(
                relationship: relationship,
              ),
            ),
          );
        },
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
                name,
                style: const TextStyle(
                  color: AppColors.navy,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Active link · open read-only clinical records',
                style: TextStyle(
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

class _LinkedPatientCard extends StatelessWidget {
  const _LinkedPatientCard({
    required this.relationship,
    required this.patient,
    required this.caretakerId,
  });

  final CaretakerRelationship relationship;
  final DemoLinkAccount? patient;
  final String? caretakerId;

  @override
  Widget build(BuildContext context) {
    final isDemoPatient =
        patient != null && relationship.patientId == patient!.id;
    final name = isDemoPatient ? patient!.displayName : relationship.patientId;
    final email = isDemoPatient ? patient!.email : '';

    final card = Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          if (email.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              email,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 15,
                fontWeight: FontWeight.w400,
                height: 1.3,
              ),
            ),
          ],
          const SizedBox(height: 10),
          const Text(
            'Link status: Active',
            style: TextStyle(
              color: AppColors.label,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Monitoring summaries are not attached to this demo link yet.',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 14,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
        ],
      ),
    );

    if (caretakerId == null) {
      return card;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => LinkedPatientLiveSummaryScreen(
                patientId: relationship.patientId,
                caretakerId: caretakerId!,
              ),
            ),
          );
        },
        child: card,
      ),
    );
  }
}

class _EmptyLinkedPatientsCard extends StatelessWidget {
  const _EmptyLinkedPatientsCard();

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
            'No linked patients yet',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Patients appear here after you accept their link requests.',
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
  const _PreviewBanner({required this.caretakerName});

  final String caretakerName;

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
        'Development preview — viewing as $caretakerName (demo caretaker). '
        'Shared in-memory link demo; restarting the app resets this state. '
        'Not an authenticated session.',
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

/// Explicit caretaker action to enable emergency alert push (no startup prompt).
class _EmergencyAlertPushEnablePanel extends StatelessWidget {
  const _EmergencyAlertPushEnablePanel();

  @override
  Widget build(BuildContext context) {
    if (!isEmergencyAlertPushRuntimeEligible) {
      return const SizedBox.shrink();
    }
    final scope = AppSessionScope.of(context);
    final enrollment = scope.caretakerEnrollmentController;
    if (enrollment != null) {
      if (!identical(enrollment.accountSession, scope.accountSession)) {
        return const Text('Notification enrollment unavailable.');
      }
      return AuthenticatedEnrollmentPanel(controller: enrollment);
    }
    final push = scope.emergencyAlertPushController;
    if (push == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: push,
      builder: (context, _) {
        final state = push.state;
        final label = switch (state.phase) {
          EmergencyAlertPushPhase.registered => 'Emergency alerts enabled',
          EmergencyAlertPushPhase.enabling => 'Enabling notifications…',
          EmergencyAlertPushPhase.permissionDenied =>
            'Notification permission denied',
          EmergencyAlertPushPhase.backendUnavailable =>
            'Push registration unavailable',
          EmergencyAlertPushPhase.failed =>
            state.lastError ?? 'Could not enable notifications',
          EmergencyAlertPushPhase.idle || EmergencyAlertPushPhase.inactive =>
            'Enable emergency alert notifications',
        };
        final canEnable =
            state.phase == EmergencyAlertPushPhase.idle ||
            state.phase == EmergencyAlertPushPhase.permissionDenied ||
            state.phase == EmergencyAlertPushPhase.failed ||
            state.phase == EmergencyAlertPushPhase.backendUnavailable;
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: canEnable ? () => push.enableNotifications() : null,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(label),
            ),
          ),
        );
      },
    );
  }
}
