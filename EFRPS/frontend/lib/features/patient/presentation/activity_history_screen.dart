import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/activity_history_records.dart';

/// Patient activity history, styled after Figure 4.11(a).
///
/// With no [history], this is the empty presentation. With a history, it
/// shows the supplied interval's recorded segments and the periods without
/// a record. Durations come from the intervals; nothing is estimated.
class ActivityHistoryScreen extends StatelessWidget {
  const ActivityHistoryScreen({
    super.key,
    this.history,
    this.isSyntheticPreview = false,
    this.viewedPatientName,
    this.backLabel = '‹  Dashboard',
  });

  final ActivityHistoryRecord? history;

  /// Labels a populated screen as the synthetic preview.
  final bool isSyntheticPreview;

  /// Optional caretaker-facing identity for the patient being viewed.
  final String? viewedPatientName;

  final String backLabel;

  @override
  Widget build(BuildContext context) {
    final history = this.history;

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
                            child: Text(backLabel),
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
                        const SizedBox(height: 20),
                        const Text(
                          'Activity history',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        if (history != null && isSyntheticPreview) ...[
                          const SizedBox(height: 16),
                          const _PreviewBanner(),
                        ],
                        const SizedBox(height: 20),
                        if (history == null) ...[
                          const _PeriodLabel(text: 'Today'),
                          const SizedBox(height: 16),
                          const _EmptyRecordsCard(),
                          const SizedBox(height: 16),
                          const _CoverageCard(
                            message:
                                'Monitoring coverage is not available yet.',
                          ),
                        ] else
                          _PopulatedHistory(history: history),
                        const SizedBox(height: 24),
                        const Text(
                          'Unrecorded time is not counted as sitting, '
                          'walking or another activity.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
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

class _PopulatedHistory extends StatelessWidget {
  const _PopulatedHistory({required this.history});

  final ActivityHistoryRecord history;

  @override
  Widget build(BuildContext context) {
    final start = history.intervalStart;
    final end = history.intervalEnd;
    final sameDay = formatDate(start) == formatDate(end);
    final period = sameDay
        ? '${formatDate(start)} · ${formatClock(start)}–${formatClock(end)}'
        : '${formatDate(start)} ${formatClock(start)} – '
              '${formatDate(end)} ${formatClock(end)}';
    final rows = history.timeline;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PeriodLabel(text: period),
        const SizedBox(height: 16),
        _CoverageCard(
          message:
              'Recorded activity: ${formatMinutes(history.recordedDuration)}',
        ),
        if (history.unrecordedDuration > Duration.zero) ...[
          const SizedBox(height: 10),
          _GapNotice(
            text:
                '${formatMinutes(history.unrecordedDuration)} without an '
                'activity record',
          ),
        ],
        const SizedBox(height: 16),
        if (rows.isEmpty)
          const _EmptyRecordsCard()
        else
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            rows[i].isGap
                ? _GapRow(entry: rows[i])
                : _SegmentRow(entry: rows[i]),
          ],
      ],
    );
  }
}

String _rangeLine(ActivityTimelineEntry entry) {
  return '${formatClock(entry.startTime)}–${formatClock(entry.endTime)} · '
      '${formatMinutes(entry.duration)}';
}

class _SegmentRow extends StatelessWidget {
  const _SegmentRow({required this.entry});

  final ActivityTimelineEntry entry;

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
            entry.segment!.displayLabel,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _rangeLine(entry),
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _GapRow extends StatelessWidget {
  const _GapRow({required this.entry});

  final ActivityTimelineEntry entry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'No activity record',
            style: TextStyle(
              color: AppColors.noticeText,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _rangeLine(entry),
            style: const TextStyle(
              color: AppColors.noticeText,
              fontSize: 15,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _GapNotice extends StatelessWidget {
  const _GapNotice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          height: 1.35,
        ),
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
        'Preview — synthetic activity history',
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

class _PeriodLabel extends StatelessWidget {
  const _PeriodLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.label,
          fontSize: 17,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _EmptyRecordsCard extends StatelessWidget {
  const _EmptyRecordsCard();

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
            'No activity records yet',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Recorded activity will appear here when monitoring data '
            'becomes available.',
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

class _CoverageCard extends StatelessWidget {
  const _CoverageCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.roleSelectedFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFA1C9C5)),
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: AppColors.roleSelectedText,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          height: 1.35,
        ),
      ),
    );
  }
}
