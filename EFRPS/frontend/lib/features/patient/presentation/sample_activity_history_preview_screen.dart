import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';
import '../data/activity_history_records.dart';
import 'activity_history_screen.dart';

/// Loads the report's illustrative activity interval for the debug preview.
///
/// Shows a loading state, then either the populated history or an error.
/// A failed read does not invent records or totals.
class SampleActivityHistoryPreviewScreen extends StatefulWidget {
  const SampleActivityHistoryPreviewScreen({super.key, this.readFixture});

  /// Test hook. Production preview reads [kReportActivityHistoryAsset].
  final Future<String> Function()? readFixture;

  @override
  State<SampleActivityHistoryPreviewScreen> createState() =>
      _SampleActivityHistoryPreviewScreenState();
}

class _SampleActivityHistoryPreviewScreenState
    extends State<SampleActivityHistoryPreviewScreen> {
  ActivityHistoryRecord? _history;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final source = await (widget.readFixture ?? _readBundledFixture)();
      final history = parseActivityHistoryRecord(source);
      if (!mounted) {
        return;
      }
      setState(() {
        _history = history;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _history = null;
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<String> _readBundledFixture() {
    // cache: false avoids reusing a Future completed in an earlier test zone.
    return rootBundle.loadString(kReportActivityHistoryAsset, cache: false);
  }

  @override
  Widget build(BuildContext context) {
    final history = _history;
    if (!_loading && !_failed && history != null) {
      return ActivityHistoryScreen(history: history, isSyntheticPreview: true);
    }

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
                        const SizedBox(height: 20),
                        if (_loading)
                          const _StatusCard(
                            title: 'Loading reference activity history',
                            body:
                                'The synthetic activity history is being read.',
                          )
                        else
                          const _StatusCard(
                            title:
                                'Reference activity history could not be read.',
                            body:
                                'No activity is shown because the reference data is missing or malformed.',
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

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.title, required this.body});

  final String title;
  final String body;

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
            title,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            body,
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
