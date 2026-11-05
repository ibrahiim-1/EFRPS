import 'package:flutter/material.dart';

import '../../core/push/authenticated_device_cleanup_controller.dart';

class AuthenticatedDeviceCleanupPanel extends StatelessWidget {
  const AuthenticatedDeviceCleanupPanel({required this.controller, super.key});
  final AuthenticatedDeviceCleanupController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final binding = controller.binding;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          const Text(
            'Notification cleanup',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const Text(
            'Check this device registration before choosing the exact generation to clean up.',
          ),
          OutlinedButton(
            key: const Key('device-cleanup-check'),
            onPressed: controller.busy ? null : controller.check,
            child: const Text('Check this device registration'),
          ),
          if (controller.busy) const Text('Checking notification cleanup…'),
          if (binding != null) ...[
            Text('Server generation: ${binding.generation}'),
            Text('Server active: ${binding.active}'),
            FilledButton(
              key: const Key('device-cleanup-confirm'),
              onPressed: controller.busy
                  ? null
                  : controller.deactivateDisplayedGeneration,
              child: Text(
                binding.active
                    ? 'Deactivate generation ${binding.generation}'
                    : 'Confirm cleanup for generation ${binding.generation}',
              ),
            ),
          ],
          if (controller.phase == DeviceCleanupPhase.confirmed)
            const Text('This generation’s cleanup is confirmed.'),
          if (controller.phase == DeviceCleanupPhase.missing)
            const Text(
              'No registration found for this account and installation.',
            ),
          if (controller.phase == DeviceCleanupPhase.changed)
            const Text(
              'Registration changed. Check it again before choosing a generation.',
            ),
          if (controller.phase == DeviceCleanupPhase.failed)
            const Text(
              'Cleanup is unconfirmed. Check this device registration again.',
            ),
        ],
      );
    },
  );
}
