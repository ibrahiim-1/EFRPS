import 'package:flutter/material.dart';

import '../../../core/links/link_models.dart';
import '../../../core/links/link_service.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sample_link_request.dart';

/// Caretaker review of a patient-sent link request (Figure 4.12(b) style).
///
/// Use [LinkRequestReviewScreen.sample] for the disconnected presentation
/// fixture, or [LinkRequestReviewScreen.live] for the shared in-memory
/// workflow driven by [LinkService].
class LinkRequestReviewScreen extends StatefulWidget {
  /// Sample-only review of a disconnected presentation fixture.
  // ignore: prefer_const_constructors_in_immutables
  LinkRequestReviewScreen.sample({
    super.key,
    required SampleLinkRequest request,
  }) : sampleRequest = request,
       linkService = null,
       requestId = null,
       actorCaretakerId = null,
       _patientDisplayName = null,
       _patientEmail = null;

  /// Live review backed by the shared in-memory [LinkService].
  const LinkRequestReviewScreen.live({
    super.key,
    required LinkService this.linkService,
    required String this.requestId,
    required String this.actorCaretakerId,
    required String patientDisplayName,
    required String patientEmail,
  }) : sampleRequest = null,
       _patientDisplayName = patientDisplayName,
       _patientEmail = patientEmail;

  final SampleLinkRequest? sampleRequest;
  final LinkService? linkService;
  final String? requestId;
  final String? actorCaretakerId;
  final String? _patientDisplayName;
  final String? _patientEmail;

  String get patientDisplayName =>
      sampleRequest?.patientDisplayName ?? _patientDisplayName!;

  String get patientEmail => sampleRequest?.patientEmail ?? _patientEmail!;

  bool get isLive => linkService != null && requestId != null;

  @override
  State<LinkRequestReviewScreen> createState() =>
      _LinkRequestReviewScreenState();
}

class _LinkRequestReviewScreenState extends State<LinkRequestReviewScreen> {
  static const Color _rejectColor = Color(0xFFA4452D);

  bool _busy = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    widget.linkService?.addListener(_onServiceChanged);
  }

  @override
  void didUpdateWidget(covariant LinkRequestReviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.linkService != widget.linkService) {
      oldWidget.linkService?.removeListener(_onServiceChanged);
      widget.linkService?.addListener(_onServiceChanged);
    }
  }

  @override
  void dispose() {
    widget.linkService?.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  LinkRequest? get _liveRequest {
    final service = widget.linkService;
    final requestId = widget.requestId;
    final caretakerId = widget.actorCaretakerId;
    if (service == null || requestId == null || caretakerId == null) {
      return null;
    }
    for (final request in service.linkRequestsForCaretaker(caretakerId)) {
      if (request.requestId == requestId) {
        return request;
      }
    }
    return null;
  }

  String get _statusLabel {
    if (!widget.isLive) {
      return widget.sampleRequest!.statusLabel;
    }
    final request = _liveRequest;
    if (request == null) {
      return 'Unavailable';
    }
    switch (request.status) {
      case LinkRequestStatus.pending:
        return 'Pending';
      case LinkRequestStatus.accepted:
        return 'Accepted';
      case LinkRequestStatus.rejected:
        return 'Rejected';
    }
  }

  bool get _canDecide {
    if (!widget.isLive) {
      return true;
    }
    final request = _liveRequest;
    return request != null &&
        request.status == LinkRequestStatus.pending &&
        !_busy;
  }

  Future<void> _accept() async {
    if (!widget.isLive) {
      _showMessage(
        'Preview only. Accepting link requests is not connected yet.',
      );
      return;
    }
    if (!_canDecide) {
      return;
    }

    setState(() {
      _busy = true;
      _errorMessage = null;
    });

    try {
      widget.linkService!.acceptLinkRequest(
        actorCaretakerId: widget.actorCaretakerId!,
        requestId: widget.requestId!,
      );
      if (!mounted) {
        return;
      }
      _showMessage('Link request accepted.');
    } on LinkServiceException catch (error) {
      if (!mounted) {
        return;
      }
      final message = _decisionMessage(error);
      setState(() {
        _errorMessage = message;
      });
      _showMessage(message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _reject() async {
    if (!widget.isLive) {
      _showMessage(
        'Preview only. Rejecting link requests is not connected yet.',
      );
      return;
    }
    if (!_canDecide) {
      return;
    }

    setState(() {
      _busy = true;
      _errorMessage = null;
    });

    try {
      widget.linkService!.rejectLinkRequest(
        actorCaretakerId: widget.actorCaretakerId!,
        requestId: widget.requestId!,
      );
      if (!mounted) {
        return;
      }
      _showMessage('Link request rejected.');
    } on LinkServiceException catch (error) {
      if (!mounted) {
        return;
      }
      final message = _decisionMessage(error);
      setState(() {
        _errorMessage = message;
      });
      _showMessage(message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  String _decisionMessage(LinkServiceException error) {
    switch (error.code) {
      case LinkServiceErrorCode.unknownRequest:
        return 'This link request is no longer available.';
      case LinkServiceErrorCode.actorMismatch:
        return 'Only the caretaker who received this request can decide it.';
      case LinkServiceErrorCode.permissionDenied:
        return 'This link action was denied. The request or relationship may '
            'be incomplete or not writable from this account.';
      case LinkServiceErrorCode.conflictingDecision:
        return 'This request was already decided differently.';
      case LinkServiceErrorCode.relationshipEnded:
        return 'This relationship is no longer active.';
      default:
        return 'Could not update this link request. Please try again.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveMissing = widget.isLive && _liveRequest == null;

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
                            child: const Text('‹  Link requests'),
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Review link request',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 16),
                        _PreviewBanner(isLive: widget.isLive),
                        const SizedBox(height: 20),
                        if (liveMissing)
                          const _StaleRequestCard()
                        else ...[
                          _RequesterCard(
                            patientDisplayName: widget.patientDisplayName,
                            patientEmail: widget.patientEmail,
                            statusLabel: _statusLabel,
                          ),
                          if (_errorMessage != null) ...[
                            const SizedBox(height: 16),
                            _ErrorNotice(message: _errorMessage!),
                          ],
                          const SizedBox(height: 24),
                          const Text(
                            'If you accept',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'You will be able to view this patient’s permitted '
                            'monitoring summary, activity history, risk '
                            'assessments and Emergency Incident Log.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 17,
                              fontWeight: FontWeight.w400,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 28),
                          FilledButton(
                            onPressed: _canDecide ? _accept : null,
                            child: Text(_busy ? 'Working…' : 'Accept request'),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: _canDecide ? _reject : null,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _rejectColor,
                              minimumSize: const Size.fromHeight(58),
                              side: const BorderSide(
                                color: _rejectColor,
                                width: 2,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            child: const Text('Reject request'),
                          ),
                        ],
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

class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner({required this.isLive});

  final bool isLive;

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
        isLive
            ? 'Development preview — shared in-memory link request. '
                  'Restarting the app resets this state.'
            : 'Preview — fictional link request',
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

class _RequesterCard extends StatelessWidget {
  const _RequesterCard({
    required this.patientDisplayName,
    required this.patientEmail,
    required this.statusLabel,
  });

  final String patientDisplayName;
  final String patientEmail;
  final String statusLabel;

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
            patientDisplayName,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            patientEmail,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w400,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Request status: $statusLabel',
            style: const TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}

class _StaleRequestCard extends StatelessWidget {
  const _StaleRequestCard();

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
            'Request unavailable',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'This link request could not be found for the current demo '
            'caretaker. It may have been addressed to someone else or '
            'removed when the app restarted.',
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

class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
      ),
    );
  }
}
