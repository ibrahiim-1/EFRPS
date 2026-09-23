import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/wearable_status_snapshot.dart';
import 'wearable_status_labels.dart';

/// Wearable connection and readiness presentation.
///
/// Without a [snapshot], the ordinary route shows disconnected / no
/// observations. This screen does not request Bluetooth permissions,
/// start monitoring, or run inference.
class WearableStatusScreen extends StatelessWidget {
  const WearableStatusScreen({
    super.key,
    this.snapshot,
    this.isDevelopmentPreview = false,
  });

  final WearableStatusSnapshot? snapshot;
  final bool isDevelopmentPreview;

  @override
  Widget build(BuildContext context) {
    final observed = snapshot ?? const WearableStatusSnapshot.unobserved();
    final rows = wearableStatusRows(observed);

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
                            child: const Text('‹  Dashboard'),
                          ),
                        ),
                        if (isDevelopmentPreview) ...[
                          const SizedBox(height: 16),
                          const _PreviewBanner(
                            text:
                                'Development preview — simulated wearable '
                                'observations. No physical device was checked. '
                                'Restarting the app resets this state.',
                          ),
                        ],
                        const SizedBox(height: 20),
                        const Text(
                          'Wearable status',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          snapshot == null
                              ? 'No wearable observations are available on '
                                    'this route.'
                              : 'These rows describe recorded readiness only. '
                                    'A Bluetooth connection alone does not mean '
                                    'monitoring is operating.',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 20),
                        for (var i = 0; i < rows.length; i++) ...[
                          if (i > 0) const SizedBox(height: 12),
                          _StatusRowCard(copy: rows[i]),
                        ],
                        const SizedBox(height: 24),
                        const Text(
                          'Location and notification readiness are separate '
                          'from sensor and model readiness. This screen does '
                          'not start or stop monitoring.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                            height: 1.4,
                          ),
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

class _StatusRowCard extends StatelessWidget {
  const _StatusRowCard({required this.copy});

  final WearableStatusRowCopy copy;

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
            copy.title,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            copy.status,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            copy.explanation,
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

class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner({required this.text});

  final String text;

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
        text,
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
