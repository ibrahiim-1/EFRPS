import 'package:flutter/material.dart';

import '../../../core/fall_response/fall_response_controller.dart';
import '../../../core/fall_response/fall_response_errors.dart';
import '../../../core/fall_response/fall_response_models.dart';
import '../../../core/theme/app_theme.dart';

/// Patient-owned fall-response actions for an armed workflow.
class FallResponseActionPanel extends StatelessWidget {
  const FallResponseActionPanel({
    super.key,
    required this.controller,
  });

  final FallResponseController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final remaining = controller.remainingSeconds;
        final state = controller.interactionState;
        final showActions = controller.canRespond && !controller.actionsDisabled;
        final awaitingProcessor =
            state == FallResponseInteractionState.acceptedAwaiting ||
            (remaining == 0 &&
                state != FallResponseInteractionState.applied &&
                state != FallResponseInteractionState.rejectedConflict &&
                state != FallResponseInteractionState.rejectedLate);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Your response',
              style: TextStyle(
                color: AppColors.navy,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (remaining != null) ...[
              Text(
                remaining > 0
                    ? 'Time remaining: ${remaining}s'
                    : 'Response period ended — awaiting confirmation',
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 16,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (showActions) ...[
              _ActionButton(
                label: "I'M OK",
                onPressed: controller.submitImOk,
                filled: false,
              ),
              const SizedBox(height: 10),
              _ActionButton(
                label: 'CALL FOR HELP',
                onPressed: controller.submitCallForHelp,
                filled: true,
              ),
            ] else ...[
              Text(
                _statusMessage(state, awaitingProcessor: awaitingProcessor),
                style: const TextStyle(
                  color: AppColors.label,
                  fontSize: 16,
                  height: 1.35,
                ),
              ),
            ],
            if (state == FallResponseInteractionState.failed &&
                controller.lastError != null) ...[
              const SizedBox(height: 10),
              Text(
                describeFallResponseError(controller.lastError!),
                style: const TextStyle(
                  color: AppColors.statusDisconnectedTitle,
                  fontSize: 14,
                  height: 1.35,
                ),
              ),
            ],
            const SizedBox(height: 8),
            const Text(
              'Submitting a response records your choice for processing. '
              'It does not mean help is on the way.',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                height: 1.35,
              ),
            ),
          ],
        );
      },
    );
  }

  String _statusMessage(
    FallResponseInteractionState state, {
    required bool awaitingProcessor,
  }) {
    switch (state) {
      case FallResponseInteractionState.sending:
        return 'Sending your response…';
      case FallResponseInteractionState.acceptedAwaiting:
        return 'Response received — waiting for confirmation.';
      case FallResponseInteractionState.applied:
        return 'Your response was applied.';
      case FallResponseInteractionState.rejectedConflict:
        return 'Another response was applied first.';
      case FallResponseInteractionState.rejectedLate:
        return 'Your response arrived after the deadline.';
      case FallResponseInteractionState.unavailable:
        return 'Response is not available for this incident.';
      case FallResponseInteractionState.failed:
        return 'Your response could not be sent.';
      case FallResponseInteractionState.idle:
        if (awaitingProcessor) {
          return 'Waiting for confirmation after the response period.';
        }
        return 'Response actions are unavailable.';
    }
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.onPressed,
    required this.filled,
  });

  final String label;
  final VoidCallback onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final style = filled
        ? FilledButton.styleFrom(
            backgroundColor: AppColors.statusDisconnectedTitle,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          )
        : OutlinedButton.styleFrom(
            foregroundColor: AppColors.navy,
            padding: const EdgeInsets.symmetric(vertical: 14),
            side: const BorderSide(color: AppColors.cardBorder),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          );
    return SizedBox(
      width: double.infinity,
      child: filled
          ? FilledButton(onPressed: onPressed, style: style, child: Text(label))
          : OutlinedButton(
              onPressed: onPressed,
              style: style,
              child: Text(label),
            ),
    );
  }
}
