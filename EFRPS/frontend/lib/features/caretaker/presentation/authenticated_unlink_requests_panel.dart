import 'package:flutter/material.dart';

import '../../../core/links/authenticated_link_models.dart';
import '../../../core/links/link_models.dart';
import '../../../core/links/link_service.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/session/link_workflow_controller.dart';
import '../../../core/theme/app_theme.dart';

/// Authenticated caretaker pending unlink-request list and decisions.
class AuthenticatedUnlinkRequestsPanel extends StatelessWidget {
  const AuthenticatedUnlinkRequestsPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final workflow = AppSessionScope.of(context).linkWorkflow;
    return ListenableBuilder(
      listenable: workflow,
      builder: (context, _) {
        final pending = workflow.unlinkRequests
            .where((item) => item.status == UnlinkRequestStatus.pending)
            .toList(growable: false);

        return Scaffold(
          backgroundColor: AppColors.white,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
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
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Approve or reject patient-initiated unlink requests. '
                        'The relationship stays active until you approve.',
                        style: TextStyle(color: AppColors.muted, fontSize: 15),
                      ),
                      const SizedBox(height: 20),
                      if (pending.isEmpty)
                        const Text(
                          'No pending unlink requests.',
                          style: TextStyle(color: AppColors.muted),
                        )
                      else
                        for (final request in pending) ...[
                          _Card(
                            title: request.patientDisplayName,
                            subtitle: 'Link ${request.linkId}',
                            busy: workflow.isMutationInFlight,
                            onApprove: () => _decide(
                              context,
                              workflow,
                              () => workflow.approveUnlink(request.requestId),
                              successMessage: 'Unlink approved.',
                            ),
                            onReject: () => _decide(
                              context,
                              workflow,
                              () => workflow.rejectUnlink(request.requestId),
                              successMessage: 'Unlink rejected.',
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _decide(
    BuildContext context,
    LinkWorkflowController workflow,
    Future<void> Function() action, {
    required String successMessage,
  }) async {
    await action();
    if (!context.mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (workflow.mutationPhase == LinkMutationPhase.succeeded) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(successMessage)));
      workflow.acknowledgeResult();
    } else if (workflow.mutationPhase == LinkMutationPhase.failed) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(_decisionMessage(workflow.mutationError))),
        );
      workflow.acknowledgeResult();
    }
  }

  String _decisionMessage(Object? error) {
    if (error is CaretakerLinkException) {
      return switch (error.code) {
        LinkServiceErrorCode.actorMismatch =>
          'Only the linked caretaker may decide this unlink request.',
        LinkServiceErrorCode.permissionDenied =>
          'This unlink action was denied. The relationship may be incomplete '
              'or not writable from this account.',
        LinkServiceErrorCode.conflictingDecision =>
          'That unlink request already has a conflicting decision.',
        LinkServiceErrorCode.relationshipEnded =>
          'This relationship has already ended.',
        _ => 'Could not update the unlink request. Please try again.',
      };
    }
    return 'Could not update the unlink request. Please try again.';
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.subtitle,
    required this.onApprove,
    required this.onReject,
    required this.busy,
  });

  final String title;
  final String subtitle;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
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
              color: AppColors.navy,
              fontWeight: FontWeight.w700,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 4),
          Text(subtitle, style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: busy ? null : onApprove,
                  child: const Text('Approve unlink'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : onReject,
                  child: const Text('Reject'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
