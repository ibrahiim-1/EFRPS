import 'package:flutter/material.dart';

import '../../../core/links/link_models.dart';
import '../../../core/links/link_service.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sample_unlink_request.dart';

/// Caretaker review of a patient unlink request.
///
/// Use [UnlinkRequestReviewScreen.sample] for the disconnected presentation
/// fixture, or [UnlinkRequestReviewScreen.live] for the shared in-memory
/// workflow driven by [LinkService].
class UnlinkRequestReviewScreen extends StatefulWidget {
  /// Sample-only review of a disconnected presentation fixture.
  // ignore: prefer_const_constructors_in_immutables
  UnlinkRequestReviewScreen.sample({
    super.key,
    required SampleUnlinkRequest request,
  }) : sampleRequest = request,
       linkService = null,
       requestId = null,
       actorCaretakerId = null,
       _patientDisplayName = null,
       _patientEmail = null;

  /// Live review backed by the shared in-memory [LinkService].
  const UnlinkRequestReviewScreen.live({
    super.key,
    required LinkService this.linkService,
    required String this.requestId,
    required String this.actorCaretakerId,
    required String patientDisplayName,
    required String patientEmail,
  }) : sampleRequest = null,
       _patientDisplayName = patientDisplayName,
       _patientEmail = patientEmail;

  final SampleUnlinkRequest? sampleRequest;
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
  State<UnlinkRequestReviewScreen> createState() =>
      _UnlinkRequestReviewScreenState();
}

class _UnlinkRequestReviewScreenState extends State<UnlinkRequestReviewScreen> {
  static const Color _rejectColor = Color(0xFFA4452D);

  bool _busy = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    widget.linkService?.addListener(_onServiceChanged);
  }

  @override
  void didUpdateWidget(covariant UnlinkRequestReviewScreen oldWidget) {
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

  UnlinkRequest? get _liveRequest {
    final service = widget.linkService;
    final requestId = widget.requestId;
    final caretakerId = widget.actorCaretakerId;
    if (service == null || requestId == null || caretakerId == null) {
      return null;
    }
    for (final request in service.unlinkRequestsForCaretaker(caretakerId)) {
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
      case UnlinkRequestStatus.pending:
        return 'Pending';
      case UnlinkRequestStatus.approved:
        return 'Approved';
      case UnlinkRequestStatus.rejected:
        return 'Rejected';
    }
  }

  String get _relationshipLabel {
    if (!widget.isLive) {
      return widget.sampleRequest!.relationshipLabel;
    }
    final request = _liveRequest;
    if (request == null) {
      return 'Unknown';
    }
    final active = widget.linkService!.activeRelationshipForPatient(
      request.patientId,
    );
    if (active != null && active.linkId == request.linkId) {
      return 'Linked';
    }
    return request.status == UnlinkRequestStatus.approved ? 'Ended' : 'Linked';
  }

  bool get _canDecide {
    if (!widget.isLive) {
      return true;
    }
    final request = _liveRequest;
    return request != null &&
        request.status == UnlinkRequestStatus.pending &&
        !_busy;
  }

  Future<void> _approve() async {
    if (!widget.isLive) {
      _showMessage(
        'Preview only. Approving unlink requests is not connected yet.',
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
      widget.linkService!.approveUnlink(
        actorCaretakerId: widget.actorCaretakerId!,
        requestId: widget.requestId!,
      );
      if (!mounted) {
        return;
      }
      _showMessage('Unlink request approved.');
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
        'Preview only. Rejecting unlink requests is not connected yet.',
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
      widget.linkService!.rejectUnlink(
        actorCaretakerId: widget.actorCaretakerId!,
        requestId: widget.requestId!,
      );
      if (!mounted) {
        return;
      }
      _showMessage('Unlink request rejected.');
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
        return 'This unlink request is no longer available.';
      case LinkServiceErrorCode.actorMismatch:
        return 'Only the linked caretaker can decide this unlink request.';
      case LinkServiceErrorCode.permissionDenied:
        return 'This unlink action was denied. The relationship may be '
            'incomplete or not writable from this account.';
      case LinkServiceErrorCode.conflictingDecision:
        return 'This request was already decided differently.';
      case LinkServiceErrorCode.relationshipEnded:
        return 'This relationship is no longer active.';
      default:
        return 'Could not update this unlink request. Please try again.';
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
                            child: const Text('‹  Unlink requests'),
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Review unlink request',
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
                            relationshipLabel: _relationshipLabel,
                            statusLabel: _statusLabel,
                          ),
                          if (_errorMessage != null) ...[
                            const SizedBox(height: 16),
                            _ErrorNotice(message: _errorMessage!),
                          ],
                          const SizedBox(height: 20),
                          const Text(
                            'This patient has requested to end their caretaker '
                            'link.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 17,
                              fontWeight: FontWeight.w400,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 16),
                          const _ActiveLinkNotice(),
                          const SizedBox(height: 20),
                          const Text(
                            'Approving ends your access through this link and '
                            'allows the patient to request a new caretaker. It '
                            'does not delete the patient’s records.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 16,
                              fontWeight: FontWeight.w400,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 28),
                          FilledButton(
                            onPressed: _canDecide ? _approve : null,
                            child: Text(_busy ? 'Working…' : 'Approve unlink'),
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
            ? 'Development preview — shared in-memory unlink request. '
                  'Restarting the app resets this state.'
            : 'Preview — fictional unlink request',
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

class _ActiveLinkNotice extends StatelessWidget {
  const _ActiveLinkNotice();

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
      child: const Text(
        'The current link remains active until you approve the unlink request.',
        style: TextStyle(
          color: AppColors.noticeText,
          fontSize: 16,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
      ),
    );
  }
}

class _RequesterCard extends StatelessWidget {
  const _RequesterCard({
    required this.patientDisplayName,
    required this.patientEmail,
    required this.relationshipLabel,
    required this.statusLabel,
  });

  final String patientDisplayName;
  final String patientEmail;
  final String relationshipLabel;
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
            'Relationship: $relationshipLabel',
            style: const TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 6),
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
            'This unlink request could not be found for the current demo '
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
