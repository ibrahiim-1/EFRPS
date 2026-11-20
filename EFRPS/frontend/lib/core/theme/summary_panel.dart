import 'package:flutter/material.dart';

import 'app_theme.dart';

enum SummaryTone { neutral, positive, caution, urgent }

/// A labelled group of related status information, with colour as a secondary cue.
class SummaryPanel extends StatelessWidget {
  const SummaryPanel({
    super.key,
    required this.title,
    required this.children,
    this.tone = SummaryTone.neutral,
    this.icon,
  });

  final String title;
  final List<Widget> children;
  final SummaryTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (fill, border, heading) = switch (tone) {
      SummaryTone.neutral => (
        AppColors.cardFill,
        AppColors.cardBorder,
        AppColors.navy,
      ),
      SummaryTone.positive => (
        AppColors.roleSelectedFill,
        const Color(0xFFA1C9C8),
        AppColors.roleSelectedText,
      ),
      SummaryTone.caution => (
        AppColors.noticeFill,
        AppColors.noticeBorder,
        AppColors.noticeText,
      ),
      SummaryTone.urgent => (
        AppColors.statusDisconnectedFill,
        AppColors.statusDisconnectedBorder,
        AppColors.statusDisconnectedTitle,
      ),
    };
    return Card(
      color: fill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, color: heading, size: 20),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: heading,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (children.isNotEmpty) const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}
