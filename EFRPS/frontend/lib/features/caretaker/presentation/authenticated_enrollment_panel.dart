import 'package:flutter/material.dart';

import '../../../core/push/authenticated_enrollment_controller.dart';
import '../../../core/push/proof_of_receipt_enrollment_controller.dart';

/// Shows confirmation separately from permission and FCM acceptance.
class AuthenticatedEnrollmentPanel extends StatelessWidget {
  const AuthenticatedEnrollmentPanel({required this.controller, super.key});

  final AuthenticatedEnrollmentController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isEnabled) return const SizedBox.shrink();
        final state = controller.state;
        final String message;
        if (state.cleanupUncertain) {
          message = kEnrollmentCleanupUncertainMessage;
        } else if (controller.isRegistered) {
          message = 'Device enrolled for notifications';
        } else if (state.lastError != null) {
          message = 'Enrollment could not be confirmed. Device not enrolled.';
        } else if (state.phase == ProofOfReceiptEnrollmentPhase.pending ||
            state.phase == ProofOfReceiptEnrollmentPhase.confirming) {
          message = 'Waiting for device confirmation. Keep this app open.';
        } else {
          message = switch (controller.action) {
            AuthenticatedEnrollmentAction.preparing =>
              'Preparing notification enrollment…',
            AuthenticatedEnrollmentAction.permissionDenied =>
              'Notification permission was not granted.',
            AuthenticatedEnrollmentAction.tokenUnavailable =>
              'Notification enrollment is unavailable. Please try again.',
            AuthenticatedEnrollmentAction.failed ||
            AuthenticatedEnrollmentAction.requested =>
              'Enrollment could not be confirmed. Device not enrolled.',
            AuthenticatedEnrollmentAction.caretakerRequired =>
              'An active caretaker account is required.',
            _ => 'Device not enrolled for notifications',
          };
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message, key: const Key('caretaker-enrollment-status')),
              if (!controller.isRegistered)
                TextButton(
                  key: const Key('start-caretaker-enrollment'),
                  onPressed: controller.canStart
                      ? controller.startEnrollment
                      : null,
                  child: const Text('Enroll this device for notifications'),
                ),
            ],
          ),
        );
      },
    );
  }
}
