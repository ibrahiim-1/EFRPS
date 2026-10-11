import 'package:flutter/material.dart';

import '../../../core/links/authenticated_link_models.dart';
import '../../../core/links/link_service.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/session/link_workflow_controller.dart';
import '../../../core/theme/app_theme.dart';

/// Authenticated patient manage-links surface backed by [LinkWorkflowController].
class AuthenticatedCaretakerLinksPanel extends StatefulWidget {
  const AuthenticatedCaretakerLinksPanel({super.key});

  @override
  State<AuthenticatedCaretakerLinksPanel> createState() =>
      _AuthenticatedCaretakerLinksPanelState();
}

class _AuthenticatedCaretakerLinksPanelState
    extends State<AuthenticatedCaretakerLinksPanel> {
  final _searchController = TextEditingController();
  String? _selectedCaretakerId;
  String? _selectedCaretakerName;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _onSearchChanged(LinkWorkflowController workflow, String value) {
    return workflow.searchCaretakers(value);
  }

  Future<void> _submit(LinkWorkflowController workflow) async {
    if (_selectedCaretakerId == null || _selectedCaretakerName == null) {
      _toast('Select a caretaker before sending a link request.');
      return;
    }
    await workflow.sendLinkRequest(
      caretakerId: _selectedCaretakerId!,
      caretakerDisplayName: _selectedCaretakerName!,
    );
    if (!mounted) {
      return;
    }
    if (workflow.mutationPhase == LinkMutationPhase.succeeded) {
      setState(() {
        _selectedCaretakerId = null;
        _selectedCaretakerName = null;
        _searchController.clear();
      });
      _toast('Link request sent.');
      workflow.acknowledgeResult();
    } else if (workflow.mutationPhase == LinkMutationPhase.failed) {
      _toast(_patientFacingMessage(workflow.mutationError));
      workflow.acknowledgeResult();
    }
  }

  Future<void> _requestUnlink(LinkWorkflowController workflow) async {
    await workflow.requestUnlink();
    if (!mounted) {
      return;
    }
    if (workflow.mutationPhase == LinkMutationPhase.succeeded) {
      _toast('Unlink request sent.');
      workflow.acknowledgeResult();
    } else if (workflow.mutationPhase == LinkMutationPhase.failed) {
      _toast(_unlinkFacingMessage(workflow.mutationError));
      workflow.acknowledgeResult();
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _patientFacingMessage(Object? error) {
    if (error is CaretakerLinkException) {
      return switch (error.code) {
        LinkServiceErrorCode.patientAlreadyPendingOrLinked =>
          'You already have a pending request or an active caretaker link.',
        LinkServiceErrorCode.unknownCaretaker =>
          'That caretaker account is not available.',
        LinkServiceErrorCode.actorMismatch =>
          'You do not have permission to send this link request.',
        LinkServiceErrorCode.permissionDenied =>
          'This link action was denied by security rules. Try again or check '
              'the account session.',
        _ =>
          'Could not send the link request right now. Check your connection '
              'and try again.',
      };
    }
    return 'Could not send the link request right now. Check your connection '
        'and try again.';
  }

  String _unlinkFacingMessage(Object? error) {
    if (error is CaretakerLinkException &&
        error.code == LinkServiceErrorCode.noActiveRelationship) {
      return 'There is no active caretaker link to unlink.';
    }
    return 'Could not send the unlink request. Please try again.';
  }

  @override
  Widget build(BuildContext context) {
    final workflow = AppSessionScope.of(context).linkWorkflow;
    return ListenableBuilder(
      listenable: workflow,
      builder: (context, _) {
        final state = workflow.patientState;
        final pending = workflow.pendingLinkRequest;
        final pendingUnlink = workflow.pendingUnlinkRequest;
        final active =
            state.phase == PatientLinkPhase.linked ||
                state.phase == PatientLinkPhase.pendingUnlink
            ? workflow.activeRelationshipForPatient
            : null;
        final canSearch =
            active == null && pending == null && workflow.canPatientMutate;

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
                          child: const Text('‹  Dashboard'),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Manage caretaker links',
                        style: TextStyle(
                          color: AppColors.navy,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Search for a caretaker by name, then send a link '
                        'request. Duplicate names show a short ID suffix.',
                        style: TextStyle(color: AppColors.muted, fontSize: 16),
                      ),
                      const SizedBox(height: 24),
                      if (active != null) ...[
                        _StatusCard(
                          title: 'Linked caretaker',
                          body: workflow.resolvedCaretakerDisplayName(
                            caretakerId: active.caretakerId,
                            fallback: active.caretakerDisplayName.isEmpty
                                ? active.caretakerId
                                : active.caretakerDisplayName,
                          ),
                          footer: pendingUnlink != null
                              ? 'Unlink request pending caretaker decision. '
                                    'Your link stays active until approved.'
                              : null,
                          actionLabel: pendingUnlink == null
                              ? 'Request unlink'
                              : null,
                          actionBusy: workflow.isMutationInFlight,
                          onAction: pendingUnlink == null
                              ? () => _requestUnlink(workflow)
                              : null,
                        ),
                        const SizedBox(height: 16),
                      ] else if (pending != null) ...[
                        _StatusCard(
                          title: 'Pending link request',
                          body: workflow.resolvedCaretakerDisplayName(
                            caretakerId: pending.caretakerId,
                            fallback: pending.caretakerDisplayName,
                          ),
                          footer:
                              'Waiting for the caretaker to accept or reject.',
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (canSearch) ...[
                        TextField(
                          controller: _searchController,
                          decoration: const InputDecoration(
                            labelText: 'Search caretakers',
                            hintText: 'At least 2 letters',
                          ),
                          onChanged: (value) =>
                              _onSearchChanged(workflow, value),
                        ),
                        const SizedBox(height: 12),
                        if (workflow.searchLoading)
                          const LinearProgressIndicator()
                        else if (workflow.searchError != null)
                          const Text(
                            'Could not search caretakers right now.',
                            style: TextStyle(color: AppColors.muted),
                          )
                        else if (workflow.searchResults.isEmpty &&
                            _searchController.text.trim().length >= 2)
                          const Text(
                            'No matching caretakers.',
                            style: TextStyle(color: AppColors.muted),
                          )
                        else
                          for (final entry in workflow.searchResults)
                            ListTile(
                              selected:
                                  _selectedCaretakerId == entry.caretakerId,
                              title: Text(entry.displayName),
                              subtitle: Text(entry.disambiguator),
                              onTap: () {
                                setState(() {
                                  _selectedCaretakerId = entry.caretakerId;
                                  _selectedCaretakerName = entry.displayName;
                                });
                              },
                            ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: workflow.isMutationInFlight
                              ? null
                              : () => _submit(workflow),
                          child: Text(
                            workflow.isMutationInFlight
                                ? 'Sending…'
                                : 'Send link request',
                          ),
                        ),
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
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.title,
    required this.body,
    this.footer,
    this.actionLabel,
    this.onAction,
    this.actionBusy = false,
  });

  final String title;
  final String body;
  final String? footer;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool actionBusy;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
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
          const SizedBox(height: 8),
          Text(body, style: const TextStyle(fontSize: 16)),
          if (footer != null) ...[
            const SizedBox(height: 8),
            Text(
              footer!,
              style: const TextStyle(color: AppColors.muted, fontSize: 14),
            ),
          ],
          if (actionLabel != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: actionBusy ? null : onAction,
              child: Text(actionBusy ? 'Working…' : actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}
