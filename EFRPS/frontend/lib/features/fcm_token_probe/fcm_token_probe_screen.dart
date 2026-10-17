import 'package:flutter/material.dart';

import '../../core/push/fcm_token_probe.dart';

/// Debug screen for one real FCM token read. Not registration or delivery.
class FcmTokenProbeScreen extends StatefulWidget {
  const FcmTokenProbeScreen({
    super.key,
    required this.projectId,
    required this.controller,
  });

  final String projectId;
  final FcmTokenProbeController controller;

  @override
  State<FcmTokenProbeScreen> createState() => _FcmTokenProbeScreenState();
}

class _FcmTokenProbeScreenState extends State<FcmTokenProbeScreen> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    widget.controller.loadPermission();
    widget.controller.startDeliveryObservation();
  }

  @override
  void didUpdateWidget(covariant FcmTokenProbeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
      widget.controller.loadPermission();
      widget.controller.startDeliveryObservation();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final probe = widget.controller;
    final busy =
        probe.phase == FcmTokenProbePhase.requestingPermission ||
        probe.phase == FcmTokenProbePhase.acquiring;
    return Scaffold(
      appBar: AppBar(title: const Text(kFcmDeliveryTestTitle)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          MaterialBanner(
            content: const Text(kFcmTokenProbeBanner),
            backgroundColor: const Color(0xFFE8F4FD),
            actions: const [SizedBox.shrink()],
          ),
          const SizedBox(height: 16),
          Text('Firebase project: ${widget.projectId}'),
          Text('Android application id: $kFcmTokenProbeApplicationId'),
          const SizedBox(height: 12),
          const Text(
            'This screen asks Firebase Messaging for a device token only. '
            'It does not sign in, register a caretaker, write Firestore, '
            'or send a notification. A returned token may already be cached. '
            'It is not proof of a newly generated token, current connectivity, '
            'or delivery.',
          ),
          const SizedBox(height: 16),
          Text('Permission: ${probe.permission.name}'),
          Text(
            'Saved auto-init before this attempt: ${_autoInitLabel(probe.persistedAutoInit)}',
          ),
          Text(
            'Manifest auto-init is false and does not override a previously '
            'saved true. This probe does not enable auto-init. '
            'Disable attempt: ${probe.autoInitCleanup.name}.',
          ),
          Text('Status: ${_statusLabel(probe.phase)}'),
          if (probe.fingerprint != null) ...[
            const SizedBox(height: 8),
            Text('Token fingerprint: ${probe.fingerprint}'),
            const Text(
              'The token itself is not shown. A fingerprint is not registration '
              'or delivery.',
            ),
          ],
          if (probe.failure != null) ...[
            const SizedBox(height: 8),
            Text(
              probe.failure!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: busy ? null : probe.acquireToken,
            child: Text(busy ? 'Contacting Firebase…' : 'Obtain FCM token'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: probe.canCopyToken ? () => _copyToken(probe) : null,
            child: const Text(kFcmCopyTokenLabel),
          ),
          const SizedBox(height: 16),
          const Text(kFcmDeliveryCheckExplanation),
          const SizedBox(height: 12),
          Text(
            probe.openedFromTestNotification
                ? kFcmOpenedFromTestNotification
                : 'No test notification has opened this app.',
          ),
          if (probe.openedReceipt != null)
            Text(_receiptLine(probe.openedReceipt!)),
          if (probe.coldStartNote != null) Text(probe.coldStartNote!),
          const SizedBox(height: 8),
          const Text('Foreground receipts'),
          if (probe.foregroundReceipts.isEmpty)
            const Text('No foreground message recorded.')
          else
            for (final receipt in probe.foregroundReceipts)
              Text(_receiptLine(receipt)),
          const SizedBox(height: 12),
          const Text(
            'Uses the development Firebase project when a new token must be '
            'fetched. USB reverse is not the transport. Offline can still '
            'show a cached token.',
            style: TextStyle(fontSize: 13, color: Colors.black54),
          ),
        ],
      ),
    );
  }

  Future<void> _copyToken(FcmTokenProbeController probe) async {
    final copied = await probe.copyToken();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          copied ? 'Token copied to the clipboard.' : 'Token was not copied.',
        ),
      ),
    );
  }

  String _receiptLine(FcmDeliveryReceipt receipt) {
    final when = receipt.receivedAt.toIso8601String();
    return 'Message id: ${receipt.messageIdLabel}. '
        'Received locally: $when. '
        'Title: ${receipt.titleLabel}. '
        'Body: ${receipt.bodyLabel}.';
  }

  String _autoInitLabel(bool? enabled) {
    return switch (enabled) {
      true => 'enabled',
      false => 'disabled',
      null => 'unknown',
    };
  }

  String _statusLabel(FcmTokenProbePhase phase) {
    return switch (phase) {
      FcmTokenProbePhase.idle => 'Waiting for the button',
      FcmTokenProbePhase.requestingPermission => 'Requesting permission',
      FcmTokenProbePhase.acquiring => 'Requesting a token',
      FcmTokenProbePhase.obtained =>
        'Token available (may be cached; not registered, not delivered)',
      FcmTokenProbePhase.denied => 'Permission denied',
      FcmTokenProbePhase.failed => 'Failed',
    };
  }
}
