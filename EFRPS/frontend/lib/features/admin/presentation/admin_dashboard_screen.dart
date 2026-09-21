import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/sample_hospital_registration_request.dart';
import 'hospital_request_review_screen.dart';

/// Admin hospital-requests empty views (Figure 4.14(a)).
///
/// Presentation fixture only. Does not query requests, show counts, invent
/// sample hospitals, or demonstrate administrator authorization. Real admin
/// access must be assigned and enforced through the account/backend system.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key, this.isDevelopmentPreview = false});

  /// When true, labels this screen as a development preview entry (not login).
  final bool isDevelopmentPreview;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

enum _HospitalRequestFilter { pending, approved, rejected }

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  _HospitalRequestFilter _filter = _HospitalRequestFilter.pending;

  String get _emptyTitle {
    switch (_filter) {
      case _HospitalRequestFilter.pending:
        return 'No pending hospital requests available';
      case _HospitalRequestFilter.approved:
        return 'No approved hospital requests available';
      case _HospitalRequestFilter.rejected:
        return 'No rejected hospital requests available';
    }
  }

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
                        if (widget.isDevelopmentPreview) ...[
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
                              child: const Text('‹  Sign in'),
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
                        const SizedBox(height: 6),
                        const Text(
                          'Admin',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Hospital requests',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            _FilterChip(
                              label: 'Pending',
                              selected:
                                  _filter == _HospitalRequestFilter.pending,
                              onSelected: () {
                                setState(() {
                                  _filter = _HospitalRequestFilter.pending;
                                });
                              },
                            ),
                            _FilterChip(
                              label: 'Approved',
                              selected:
                                  _filter == _HospitalRequestFilter.approved,
                              onSelected: () {
                                setState(() {
                                  _filter = _HospitalRequestFilter.approved;
                                });
                              },
                            ),
                            _FilterChip(
                              label: 'Rejected',
                              selected:
                                  _filter == _HospitalRequestFilter.rejected,
                              onSelected: () {
                                setState(() {
                                  _filter = _HospitalRequestFilter.rejected;
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _EmptyRequestsCard(title: _emptyTitle),
                        if (kDebugMode && widget.isDevelopmentPreview) ...[
                          const SizedBox(height: 16),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => HospitalRequestReviewScreen(
                                    request: kSampleHospitalRegistrationRequest,
                                  ),
                                ),
                              );
                            },
                            child: const Text(
                              'Development preview: Sample hospital request',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        const _PendingAccessNotice(),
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

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final borderColor = selected ? AppColors.teal : AppColors.inputBorder;
    final background = selected ? AppColors.roleSelectedFill : AppColors.white;
    final textColor = selected ? AppColors.roleSelectedText : AppColors.label;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onSelected,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor, width: selected ? 2 : 1),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: textColor,
                fontSize: 16,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                height: 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyRequestsCard extends StatelessWidget {
  const _EmptyRequestsCard({required this.title});

  final String title;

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
      child: Text(
        title,
        style: const TextStyle(
          color: AppColors.navy,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          height: 1.25,
        ),
      ),
    );
  }
}

class _PendingAccessNotice extends StatelessWidget {
  const _PendingAccessNotice();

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
        'Pending requests do not provide access to hospital-response '
        'functions.',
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
