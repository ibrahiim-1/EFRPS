import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/sample_linked_patient.dart';
import 'link_requests_screen.dart';
import 'linked_patient_summary_screen.dart';
import 'unlink_requests_screen.dart';

/// Initial caretaker dashboard empty state.
///
/// Locked workflow: patients send link requests to an existing caretaker;
/// the caretaker accepts or rejects. Unlink also requires caretaker approval.
/// This screen does not invent linked patients or copy Figure 4.12(c)’s
/// populated monitoring summary.
class CaretakerDashboardScreen extends StatelessWidget {
  const CaretakerDashboardScreen({
    super.key,
    this.isDevelopmentPreview = false,
  });

  /// When true, labels this screen as a development preview entry (not login).
  final bool isDevelopmentPreview;

  @override
  Widget build(BuildContext context) {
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
                        if (isDevelopmentPreview) ...[
                          const _PreviewBanner(),
                          const SizedBox(height: 16),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: () => Navigator.of(context).pop(),
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('‹  Back to sign in'),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        const Text(
                          'EFRPS',
                          style: TextStyle(
                            color: AppColors.teal,
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Caretaker dashboard',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Linked patients',
                          style: TextStyle(
                            color: AppColors.label,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const _EmptyLinkedPatientsCard(),
                        if (kDebugMode && isDevelopmentPreview) ...[
                          const SizedBox(height: 16),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => LinkedPatientSummaryScreen(
                                    patient: kSampleLinkedPatient,
                                  ),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Sample linked patient',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        _DashboardActionButton(
                          label: 'Link requests',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => LinkRequestsScreen(
                                  isDevelopmentPreview: isDevelopmentPreview,
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _DashboardActionButton(
                          label: 'Unlink requests',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => UnlinkRequestsScreen(
                                  isDevelopmentPreview: isDevelopmentPreview,
                                ),
                              ),
                            );
                          },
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

class _EmptyLinkedPatientsCard extends StatelessWidget {
  const _EmptyLinkedPatientsCard();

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
            'No linked patients yet',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Patients appear here after you accept their link requests.',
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

class _DashboardActionButton extends StatelessWidget {
  const _DashboardActionButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.label,
        backgroundColor: AppColors.cardFill,
        minimumSize: const Size.fromHeight(52),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        side: const BorderSide(color: AppColors.cardBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          const Icon(Icons.chevron_right, color: AppColors.muted),
        ],
      ),
    );
  }
}

class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner();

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
        'Development preview — not an authenticated session.',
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
