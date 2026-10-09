import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/risk_assessment_snapshot.dart';

/// Patient risk assessment, styled after Figure 4.11(b).
///
/// With no [snapshot], this is the empty presentation. With a snapshot, it
/// displays that record only. It does not calculate a score, classify a
/// level, or apply a safety override.
class RiskAssessmentScreen extends StatelessWidget {
  const RiskAssessmentScreen({
    super.key,
    this.snapshot,
    this.isSyntheticPreview = false,
    this.viewedPatientName,
    this.backLabel = '‹  Dashboard',
  });

  final RiskAssessmentSnapshot? snapshot;

  /// Labels a snapshot screen as the synthetic reference preview.
  final bool isSyntheticPreview;

  /// Optional caretaker-facing identity for the patient being viewed.
  final String? viewedPatientName;

  final String backLabel;

  static const List<String> _factorLabels = [
    'Recent serious fall-related event',
    'Persistent shuffling',
    'Dismissed possible-fall frequency',
    'Mobility decline',
  ];

  @override
  Widget build(BuildContext context) {
    final snapshot = this.snapshot;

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
                    child: snapshot == null
                        ? _EmptyBody(
                            factorLabels: _factorLabels,
                            viewedPatientName: viewedPatientName,
                            backLabel: backLabel,
                          )
                        : _PopulatedBody(
                            snapshot: snapshot,
                            showPreviewBanner: isSyntheticPreview,
                            viewedPatientName: viewedPatientName,
                            backLabel: backLabel,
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

class _EmptyBody extends StatelessWidget {
  const _EmptyBody({
    required this.factorLabels,
    this.viewedPatientName,
    this.backLabel = '‹  Dashboard',
  });

  final List<String> factorLabels;
  final String? viewedPatientName;
  final String backLabel;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DashboardBackButton(
          label: backLabel,
          viewedPatientName: viewedPatientName,
        ),
        const SizedBox(height: 20),
        const _Title(),
        const SizedBox(height: 20),
        const _EmptyAssessmentCard(),
        const SizedBox(height: 24),
        const _FactorsHeading(),
        const SizedBox(height: 12),
        for (final label in factorLabels) ...[
          _FactorRow(label: label, value: 'Unavailable'),
          const SizedBox(height: 10),
        ],
        const _FactorRow(label: 'Baseline information', value: 'Unavailable'),
        const SizedBox(height: 24),
        const _NotAPercentageNote(),
      ],
    );
  }
}

class _PopulatedBody extends StatelessWidget {
  const _PopulatedBody({
    required this.snapshot,
    required this.showPreviewBanner,
    this.viewedPatientName,
    this.backLabel = '‹  Dashboard',
  });

  final RiskAssessmentSnapshot snapshot;
  final bool showPreviewBanner;
  final String? viewedPatientName;
  final String backLabel;

  @override
  Widget build(BuildContext context) {
    final factors = <(String, String)>[
      (
        'Recent serious fall-related event',
        snapshot.recentSeriousFallEvent.measuredLabel(),
      ),
      ('Persistent shuffling', snapshot.persistentShuffling.measuredLabel()),
      (
        'Dismissed possible-fall frequency',
        snapshot.possibleFallFrequency.measuredLabel(),
      ),
      (
        'Mobility decline',
        snapshot.mobilityDecline.measuredLabel(
          requireExplicitlyAvailable: true,
        ),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DashboardBackButton(
          label: backLabel,
          viewedPatientName: viewedPatientName,
        ),
        const SizedBox(height: 20),
        const _Title(),
        if (showPreviewBanner) ...[
          const SizedBox(height: 16),
          const _PreviewBanner(),
        ],
        const SizedBox(height: 20),
        _ScoreCard(snapshot: snapshot),
        const SizedBox(height: 24),
        const _FactorsHeading(),
        const SizedBox(height: 12),
        for (final factor in factors) ...[
          _FactorRow(label: factor.$1, value: factor.$2),
          const SizedBox(height: 10),
        ],
        if (snapshot.showInsufficientCurrentDayCoverage) ...[
          const _CoverageNote(
            text: 'Current-day waking coverage is insufficient.',
          ),
          const SizedBox(height: 10),
        ],
        Text(
          snapshot.subtotalLabel,
          style: const TextStyle(
            color: AppColors.label,
            fontSize: 16,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 16),
        for (final line in snapshot.overrideLines) ...[
          _OverrideNote(text: line),
          const SizedBox(height: 10),
        ],
        for (final reason in snapshot.reasons) ...[
          _OverrideNote(text: reason),
          const SizedBox(height: 10),
        ],
        _FactorRow(
          label: 'Baseline information',
          value: snapshot.baselineLabel,
        ),
        const SizedBox(height: 24),
        const _NotAPercentageNote(),
      ],
    );
  }
}

class _DashboardBackButton extends StatelessWidget {
  const _DashboardBackButton({
    this.label = '‹  Dashboard',
    this.viewedPatientName,
  });

  final String label;
  final String? viewedPatientName;

  @override
  Widget build(BuildContext context) {
    return Column(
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
            child: Text(label),
          ),
        ),
        if (viewedPatientName != null) ...[
          const SizedBox(height: 12),
          Text(
            'Viewing records for $viewedPatientName',
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
        ],
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title();

  @override
  Widget build(BuildContext context) {
    return const Text(
      'Risk assessment',
      style: TextStyle(
        color: AppColors.navy,
        fontSize: 26,
        fontWeight: FontWeight.w700,
        height: 1.2,
      ),
    );
  }
}

class _FactorsHeading extends StatelessWidget {
  const _FactorsHeading();

  @override
  Widget build(BuildContext context) {
    return const Text(
      'Contributing factors',
      style: TextStyle(
        color: AppColors.label,
        fontSize: 19,
        fontWeight: FontWeight.w700,
        height: 1.25,
      ),
    );
  }
}

class _NotAPercentageNote extends StatelessWidget {
  const _NotAPercentageNote();

  @override
  Widget build(BuildContext context) {
    return const Text(
      'The risk score is not a percentage chance of falling.',
      style: TextStyle(
        color: AppColors.muted,
        fontSize: 16,
        fontWeight: FontWeight.w400,
        height: 1.4,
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
        'Preview — synthetic reference assessment',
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

class _ScoreCard extends StatelessWidget {
  const _ScoreCard({required this.snapshot});

  final RiskAssessmentSnapshot snapshot;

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            snapshot.scoreLabel,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            snapshot.assessedLabel,
            style: const TextStyle(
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

class _EmptyAssessmentCard extends StatelessWidget {
  const _EmptyAssessmentCard();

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
            'No assessment available',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Your risk score and contributing factors will appear when an '
            'assessment is available.',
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

class _FactorRow extends StatelessWidget {
  const _FactorRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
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
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverageNote extends StatelessWidget {
  const _CoverageNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: AppColors.muted,
        fontSize: 16,
        fontWeight: FontWeight.w400,
        height: 1.4,
      ),
    );
  }
}

class _OverrideNote extends StatelessWidget {
  const _OverrideNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 16,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
      ),
    );
  }
}
