import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/links/demo_link_accounts.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/links/link_models.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sample_unlink_request.dart';
import 'authenticated_unlink_requests_panel.dart';
import 'unlink_request_review_screen.dart';

/// Unlink-request list for caretakers.
///
/// Shows pending unlink requests addressed to the current demo caretaker from
/// the shared [DevelopmentLinkDemo] service. The separate sample-review entry
/// remains a disconnected presentation fixture.
class UnlinkRequestsScreen extends StatelessWidget {
  const UnlinkRequestsScreen({super.key, this.isDevelopmentPreview = false});

  /// When true (debug preview path), shows the sample-review entry as well.
  final bool isDevelopmentPreview;

  @override
  Widget build(BuildContext context) {
    final demo = DevelopmentLinkDemo.maybeOf(context);
    if (demo == null) {
      return const AuthenticatedUnlinkRequestsPanel();
    }
    final liveDemo = demo;
    final pending = liveDemo.linkService
        .unlinkRequestsForCaretaker(liveDemo.previewCaretaker.id)
        .where((request) => request.status == UnlinkRequestStatus.pending)
        .toList(growable: false);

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
                        const SizedBox(height: 20),
                        const Text(
                          'Unlink requests',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Showing requests for ${liveDemo.previewCaretaker.displayName}.',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 20),
                        if (pending.isEmpty)
                          const _EmptyRequestsCard()
                        else
                          for (var i = 0; i < pending.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _PendingUnlinkTile(
                              request: pending[i],
                              patient: liveDemo.patient,
                              onOpen: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        UnlinkRequestReviewScreen.live(
                                          linkService: liveDemo.linkService,
                                          requestId: pending[i].requestId,
                                          actorCaretakerId:
                                              liveDemo.previewCaretaker.id,
                                          patientDisplayName:
                                              liveDemo.patient.displayName,
                                          patientEmail: liveDemo.patient.email,
                                        ),
                                  ),
                                );
                              },
                            ),
                          ],
                        if (kDebugMode && isDevelopmentPreview) ...[
                          const SizedBox(height: 24),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      UnlinkRequestReviewScreen.sample(
                                        request: kSamplePendingUnlinkRequest,
                                      ),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Sample unlink request',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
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

class _PendingUnlinkTile extends StatelessWidget {
  const _PendingUnlinkTile({
    required this.request,
    required this.patient,
    required this.onOpen,
  });

  final UnlinkRequest request;
  final DemoLinkAccount patient;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final isDemoPatient = request.patientId == patient.id;
    final name = isDemoPatient ? patient.displayName : request.patientId;
    final email = isDemoPatient ? patient.email : '';

    return Material(
      color: AppColors.cardFill,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Row(
            children: [
              Expanded(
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
                    const SizedBox(height: 8),
                    const Text(
                      'Status: Pending',
                      style: TextStyle(
                        color: AppColors.label,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyRequestsCard extends StatelessWidget {
  const _EmptyRequestsCard();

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
            'No unlink requests available',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Requests from linked patients to end their caretaker link will '
            'appear here.',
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
