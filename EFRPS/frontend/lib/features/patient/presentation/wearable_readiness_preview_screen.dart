import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/wearable_status_demo_fixtures.dart';
import 'wearable_status_screen.dart';

/// Debug-only wearable readiness scenarios.
///
/// Scenario selection stays on this preview. It does not change the
/// ordinary dashboard, history, risk, incidents, or fall demo.
class WearableReadinessPreviewScreen extends StatefulWidget {
  const WearableReadinessPreviewScreen({
    super.key,
    this.initialScenario =
        WearableReadinessPreviewScenario.validStreamCalibrationPending,
  });

  final WearableReadinessPreviewScenario initialScenario;

  @override
  State<WearableReadinessPreviewScreen> createState() =>
      _WearableReadinessPreviewScreenState();
}

class _WearableReadinessPreviewScreenState
    extends State<WearableReadinessPreviewScreen> {
  late WearableReadinessPreviewScenario _scenario;

  @override
  void initState() {
    super.initState();
    _scenario = widget.initialScenario;
  }

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) {
      return const WearableStatusScreen();
    }

    final snapshot = wearableStatusForPreviewScenario(_scenario);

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
                        const SizedBox(height: 16),
                        const _NoticeBanner(
                          text:
                              'Development preview: Wearable readiness. '
                              'These observations are simulated. No physical '
                              'device was checked. Scenario selection stays '
                              'on this preview only.',
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Wearable readiness',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Choose a simulated scenario. This does not change '
                          'the ordinary dashboard, activity history, risk '
                          'assessment, incidents, or possible-fall demo.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Preview scenario',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<
                          WearableReadinessPreviewScenario
                        >(
                          initialValue: _scenario,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Simulated wearable scenario',
                          ),
                          items: [
                            for (final scenario
                                in WearableReadinessPreviewScenario.values)
                              DropdownMenuItem(
                                value: scenario,
                                child: Text(
                                  scenario.label,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) {
                            if (value == null) {
                              return;
                            }
                            setState(() {
                              _scenario = value;
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => WearableStatusScreen(
                                  snapshot: snapshot,
                                  isDevelopmentPreview: true,
                                ),
                              ),
                            );
                          },
                          child: const Text('Open simulated status'),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'On-device inference remains not integrated in '
                          'every scenario. A valid stream does not invent '
                          'UCI context or run real models.',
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

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.text});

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
