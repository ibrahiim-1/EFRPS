import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/hospital_registration/hospital_registration_models.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sample_hospital_registration_request.dart';
import 'hospital_request_review_screen.dart';

/// Admin hospital-requests views (Figure 4.14(a)).
///
/// In the development preview, lists come from the shared
/// [HospitalRegistrationService] for Sara. The independent sample-review entry
/// remains separate and does not populate these filters.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({
    super.key,
    this.isDevelopmentPreview = false,
    this.backLabel = 'Sign in',
  });

  /// When true, labels this screen as a development preview entry (not login).
  final bool isDevelopmentPreview;
  final String backLabel;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

enum _HospitalRequestFilter { pending, approved, rejected }

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  _HospitalRequestFilter _filter = _HospitalRequestFilter.pending;

  HospitalRegistrationStatus get _status {
    switch (_filter) {
      case _HospitalRequestFilter.pending:
        return HospitalRegistrationStatus.pending;
      case _HospitalRequestFilter.approved:
        return HospitalRegistrationStatus.approved;
      case _HospitalRequestFilter.rejected:
        return HospitalRegistrationStatus.rejected;
    }
  }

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

  String _statusLabel(HospitalRegistrationStatus status) {
    switch (status) {
      case HospitalRegistrationStatus.pending:
        return 'Pending review';
      case HospitalRegistrationStatus.approved:
        return 'Approved';
      case HospitalRegistrationStatus.rejected:
        return 'Rejected';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = DevelopmentHospitalRegistration.maybeOf(context);
    final liveScope = widget.isDevelopmentPreview && kDebugMode ? scope : null;

    List<HospitalRegistrationRequest> requests = const [];
    String? loadError;
    if (liveScope != null) {
      try {
        requests = liveScope.registrationService.requestsForAdmin(
          actorAdminId: liveScope.previewAdmin.id,
          status: _status,
        );
      } on HospitalRegistrationServiceException catch (error) {
        loadError = error.message;
      }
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
                        if (widget.isDevelopmentPreview) ...[
                          _PreviewBanner(
                            adminName: liveScope?.previewAdmin.displayName,
                          ),
                          const SizedBox(height: 16),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: () {
                                Navigator.of(
                                  context,
                                  rootNavigator: true,
                                ).pop();
                              },
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text('‹  ${widget.backLabel}'),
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
                        if (liveScope != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Reviewing as ${liveScope.previewAdmin.displayName}',
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 15,
                              fontWeight: FontWeight.w400,
                              height: 1.3,
                            ),
                          ),
                        ],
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
                        if (loadError != null)
                          _EmptyRequestsCard(title: loadError)
                        else if (requests.isEmpty)
                          _EmptyRequestsCard(title: _emptyTitle)
                        else
                          for (var i = 0; i < requests.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _RequestTile(
                              request: requests[i],
                              statusLabel: _statusLabel(requests[i].status),
                              onOpen: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        HospitalRequestReviewScreen.live(
                                          requestId: requests[i].requestId,
                                        ),
                                  ),
                                );
                              },
                            ),
                          ],
                        if (kDebugMode && widget.isDevelopmentPreview) ...[
                          const SizedBox(height: 16),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      HospitalRequestReviewScreen.sample(
                                        request:
                                            kSampleHospitalRegistrationRequest,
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

class _RequestTile extends StatelessWidget {
  const _RequestTile({
    required this.request,
    required this.statusLabel,
    required this.onOpen,
  });

  final HospitalRegistrationRequest request;
  final String statusLabel;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.cardFill,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      request.details.hospitalName,
                      style: const TextStyle(
                        color: AppColors.navy,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Request: ${request.requestId}',
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 15,
                        fontWeight: FontWeight.w400,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Status: $statusLabel',
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.muted),
            ],
          ),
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
  const _PreviewBanner({this.adminName});

  final String? adminName;

  @override
  Widget build(BuildContext context) {
    final text = adminName == null
        ? 'Development preview — not an authenticated session.'
        : 'Development preview — reviewing as $adminName. '
              'Not an authenticated session.';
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
