import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../fall_confirmation_preview_controller.dart';
import '../fall_confirmation_statuses.dart';

/// Full-screen local possible-fall confirmation demo (Figure 4.10).
///
/// Synthetic preview only — not an OS overlay, model detection, or live
/// emergency notification path.
class FallConfirmationDemoScreen extends StatefulWidget {
  const FallConfirmationDemoScreen({super.key, this.controller});

  /// Optional injected controller for deterministic widget tests.
  final FallConfirmationPreviewController? controller;

  @override
  State<FallConfirmationDemoScreen> createState() =>
      _FallConfirmationDemoScreenState();
}

class _FallConfirmationDemoScreenState extends State<FallConfirmationDemoScreen>
    with WidgetsBindingObserver {
  late final FallConfirmationPreviewController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? FallConfirmationPreviewController();
    _controller.addListener(_onControllerChanged);
    _controller.start();
  }

  void _onControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.recheckExpiry();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onControllerChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _returnToDashboard() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = _controller.isPending;

    return PopScope(
      canPop: !pending,
      child: Scaffold(
        backgroundColor: AppColors.white,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 24,
                ),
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
                      child: pending
                          ? _ConfirmationBody(
                              remainingSeconds: _controller.remainingSeconds,
                              onImOk: _controller.selectImOk,
                              onCallForHelp: _controller.selectCallForHelp,
                            )
                          : _ResultBody(
                              status: _controller.status,
                              onReturn: _returnToDashboard,
                            ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DemoBanner extends StatelessWidget {
  const _DemoBanner();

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
      child: const Text(
        'Demo only — no emergency alerts will be sent.',
        style: TextStyle(
          color: AppColors.noticeText,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          height: 1.35,
        ),
      ),
    );
  }
}

class _ConfirmationBody extends StatelessWidget {
  const _ConfirmationBody({
    required this.remainingSeconds,
    required this.onImOk,
    required this.onCallForHelp,
  });

  final int remainingSeconds;
  final VoidCallback onImOk;
  final VoidCallback onCallForHelp;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'EFRPS',
          style: TextStyle(
            color: AppColors.teal,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 16),
        const _DemoBanner(),
        const SizedBox(height: 28),
        const Icon(
          Icons.warning_amber_rounded,
          size: 56,
          color: AppColors.statusDisconnectedTitle,
        ),
        const SizedBox(height: 16),
        const Text(
          'Possible fall detected',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.navy,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Are you okay?',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.label,
            fontSize: 22,
            fontWeight: FontWeight.w600,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Choose an option below to respond to this alert.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 16,
            fontWeight: FontWeight.w400,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 28),
        _CountdownCard(remainingSeconds: remainingSeconds),
        const SizedBox(height: 12),
        const Text(
          'If time runs out, this demo records a no-response outcome.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 15,
            fontWeight: FontWeight.w400,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 28),
        FilledButton(
          onPressed: onImOk,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(64),
            textStyle: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: const Text("I'M OK"),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: onCallForHelp,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.statusDisconnectedTitle,
            foregroundColor: AppColors.white,
            minimumSize: const Size.fromHeight(64),
            textStyle: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: const Text('CALL FOR HELP'),
        ),
      ],
    );
  }
}

class _CountdownCard extends StatelessWidget {
  const _CountdownCard({required this.remainingSeconds});

  final int remainingSeconds;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: 'Response countdown, $remainingSeconds seconds remaining',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        decoration: BoxDecoration(
          color: AppColors.statusDisconnectedFill,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.statusDisconnectedBorder),
        ),
        child: Column(
          children: [
            const Text(
              'Time remaining',
              style: TextStyle(
                color: AppColors.statusDisconnectedTitle,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '$remainingSeconds',
              style: const TextStyle(
                color: AppColors.statusDisconnectedTitle,
                fontSize: 48,
                fontWeight: FontWeight.w700,
                height: 1.1,
              ),
            ),
            const Text(
              'seconds',
              style: TextStyle(
                color: AppColors.label,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultBody extends StatelessWidget {
  const _ResultBody({required this.status, required this.onReturn});

  final FallConfirmationStatus status;
  final VoidCallback onReturn;

  @override
  Widget build(BuildContext context) {
    switch (status) {
      case FallConfirmationStatus.dismissed:
        return _DismissedResult(onReturn: onReturn);
      case FallConfirmationStatus.emergencyUserRequested:
        return _EmergencyResult(
          title: 'Help request recorded',
          explanation: 'You selected CALL FOR HELP.',
          detail: 'An emergency outcome was recorded for this demo only.',
          onReturn: onReturn,
        );
      case FallConfirmationStatus.emergencyNoResponse:
        return _EmergencyResult(
          title: 'No response received',
          explanation: 'The response period expired.',
          detail:
              'This demo recorded a no-response outcome because time ran out.',
          onReturn: onReturn,
        );
      case FallConfirmationStatus.possibleFall:
        return const SizedBox.shrink();
    }
  }
}

class _DismissedResult extends StatelessWidget {
  const _DismissedResult({required this.onReturn});

  final VoidCallback onReturn;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'EFRPS',
          style: TextStyle(
            color: AppColors.teal,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 16),
        const _DemoBanner(),
        const SizedBox(height: 28),
        const Icon(Icons.check_circle_outline, size: 56, color: AppColors.teal),
        const SizedBox(height: 16),
        const Text(
          'Response recorded',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.navy,
            fontSize: 26,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          "You selected I'M OK.",
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.label,
            fontSize: 18,
            fontWeight: FontWeight.w500,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'This possible-fall alert has been dismissed.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 16,
            fontWeight: FontWeight.w400,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 20),
        const _InfoCard(label: 'Alert status', value: 'Dismissed'),
        const SizedBox(height: 12),
        const Text(
          'This demo does not save the outcome to the Emergency Incident Log.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 15,
            fontWeight: FontWeight.w400,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 28),
        FilledButton(
          onPressed: onReturn,
          child: const Text('Return to dashboard'),
        ),
      ],
    );
  }
}

class _EmergencyResult extends StatelessWidget {
  const _EmergencyResult({
    required this.title,
    required this.explanation,
    required this.detail,
    required this.onReturn,
  });

  final String title;
  final String explanation;
  final String detail;
  final VoidCallback onReturn;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'EFRPS',
          style: TextStyle(
            color: AppColors.teal,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 16),
        const _DemoBanner(),
        const SizedBox(height: 28),
        const Icon(
          Icons.emergency_outlined,
          size: 56,
          color: AppColors.statusDisconnectedTitle,
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.navy,
            fontSize: 26,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          explanation,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.label,
            fontSize: 18,
            fontWeight: FontWeight.w500,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          detail,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.muted,
            fontSize: 16,
            fontWeight: FontWeight.w400,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 20),
        const _InfoCard(label: 'Notifications', value: 'Not sent — demo only'),
        const SizedBox(height: 12),
        const _InfoCard(
          label: 'Hospital acknowledgement',
          value: 'Not applicable — demo only',
        ),
        const SizedBox(height: 12),
        const Text(
          'A recorded demo outcome does not mean that someone has received '
          'an alert, or that help is on the way. It does not confirm a fall, '
          'injury, dispatch or treatment.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 15,
            fontWeight: FontWeight.w400,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 28),
        FilledButton(
          onPressed: onReturn,
          child: const Text('Return to dashboard'),
        ),
      ],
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
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}
