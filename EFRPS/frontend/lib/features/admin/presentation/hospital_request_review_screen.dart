import 'package:flutter/material.dart';

import '../../../core/hospital_registration/hospital_registration_models.dart';
import '../../../core/incidents/hospital_admin_demo.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sample_hospital_registration_request.dart';

const Color _rejectActionColor = Color(0xFFA4452D);

/// Admin hospital-registration review (Figure 4.14(b)).
///
/// Use [HospitalRequestReviewScreen.sample] for the disconnected fixture, or
/// [HospitalRequestReviewScreen.live] for the shared registration service.
class HospitalRequestReviewScreen extends StatefulWidget {
  /// Presentation fixture only. Approve/Reject show preview messages.
  // ignore: prefer_const_constructors_in_immutables
  HospitalRequestReviewScreen.sample({
    super.key,
    required SampleHospitalRegistrationRequest request,
  }) : sampleRequest = request,
       requestId = null;

  /// Live review backed by the shared in-memory registration service.
  const HospitalRequestReviewScreen.live({
    super.key,
    required String this.requestId,
  }) : sampleRequest = null;

  final SampleHospitalRegistrationRequest? sampleRequest;
  final String? requestId;

  bool get isLive => requestId != null;

  @override
  State<HospitalRequestReviewScreen> createState() =>
      _HospitalRequestReviewScreenState();
}

class _HospitalRequestReviewScreenState
    extends State<HospitalRequestReviewScreen> {
  final _noteController = TextEditingController();

  bool _deciding = false;
  String? _operationId;
  HospitalRegistrationStatus? _operationStatus;
  String? _operationNote;
  String? _errorMessage;

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _newOperationId() {
    return 'hreg-decide-${DateTime.now().microsecondsSinceEpoch}';
  }

  String? _normalizedNote() {
    final note = _noteController.text.trim();
    return note.isEmpty ? null : note;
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

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  Future<void> _decideLive(HospitalRegistrationStatus status) async {
    if (_deciding) {
      return;
    }

    final scope = DevelopmentHospitalRegistration.maybeOf(context);
    if (scope == null || widget.requestId == null) {
      setState(() {
        _errorMessage =
            'Hospital registration service is not available in this preview.';
      });
      return;
    }

    final note = _normalizedNote();
    if (_operationId == null ||
        _operationStatus != status ||
        _operationNote != note) {
      _operationId = _newOperationId();
      _operationStatus = status;
      _operationNote = note;
    }

    setState(() {
      _deciding = true;
      _errorMessage = null;
    });

    try {
      final HospitalRegistrationRequest updated;
      if (status == HospitalRegistrationStatus.approved) {
        updated = scope.registrationService.approveRequest(
          actorAdminId: scope.previewAdmin.id,
          requestId: widget.requestId!,
          operationId: _operationId!,
          reviewNote: note,
        );
      } else {
        updated = scope.registrationService.rejectRequest(
          actorAdminId: scope.previewAdmin.id,
          requestId: widget.requestId!,
          operationId: _operationId!,
          reviewNote: note,
        );
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _deciding = false;
      });
      _showMessage(
        updated.status == HospitalRegistrationStatus.approved
            ? 'Registration decision recorded as approved — demo only.'
            : 'Registration decision recorded as rejected — demo only.',
      );
    } on HospitalRegistrationServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _deciding = false;
        _errorMessage = error.message;
      });
      _showMessage(error.message);
    }
  }

  void _assignDemoIncident(DevelopmentHospitalRegistration scope) {
    try {
      scope.hospitalAdminDemo!.assignIncident(
        adminId: scope.previewAdmin.id,
        requestId: widget.requestId!,
      );
      setState(() {});
    } on HospitalRegistrationServiceException catch (error) {
      _showMessage(error.message);
    } on StateError catch (error) {
      _showMessage(error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isLive) {
      return _buildSampleReview();
    }
    return _buildLiveReview();
  }

  Widget _buildSampleReview() {
    final request = widget.sampleRequest!;

    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                            child: const Text('‹  Hospital requests'),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const _Banner(
                          text:
                              'Preview — fictional hospital registration request',
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Review registration',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '${request.requestId} · ${request.statusLabel}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 20),
                        _SubmittedDetailsCard(
                          hospitalName: request.hospitalName,
                          email: request.email,
                          contactNumber: request.contactNumber,
                          address: request.address,
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Review note',
                          style: TextStyle(
                            color: AppColors.label,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: _noteController,
                          minLines: 4,
                          maxLines: 8,
                          textInputAction: TextInputAction.newline,
                          decoration: const InputDecoration(
                            hintText:
                                'Record the checks completed and the reason '
                                'for your decision.',
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const _ApprovalNotice(
                          text:
                              'Approval permits hospital account activation. '
                              'Access to each incident still requires '
                              'authorisation.',
                        ),
                        const SizedBox(height: 24),
                        _DecisionActions(
                          deciding: false,
                          onApprove: () {
                            _showMessage(
                              'Preview only. Hospital request approval is '
                              'not connected yet.',
                            );
                          },
                          onReject: () {
                            _showMessage(
                              'Preview only. Hospital request rejection is '
                              'not connected yet.',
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

  Widget _buildLiveReview() {
    final scope = DevelopmentHospitalRegistration.maybeOf(context);
    if (scope == null) {
      return Scaffold(
        backgroundColor: AppColors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _errorMessage ??
                  'Hospital registration service is not available in this preview.',
              style: const TextStyle(
                color: AppColors.statusDisconnectedTitle,
                fontSize: 16,
                height: 1.4,
              ),
            ),
          ),
        ),
      );
    }

    HospitalRegistrationRequest? request;
    String? loadError = _errorMessage;
    try {
      request = scope.registrationService.requestDetails(
        actorAdminId: scope.previewAdmin.id,
        requestId: widget.requestId!,
      );
      loadError = _errorMessage;
    } on HospitalRegistrationServiceException catch (error) {
      loadError = error.message;
    }

    if (request == null) {
      return Scaffold(
        backgroundColor: AppColors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('‹  Hospital requests'),
                ),
                const SizedBox(height: 24),
                Text(
                  loadError ?? 'Registration request is unavailable.',
                  style: const TextStyle(
                    color: AppColors.statusDisconnectedTitle,
                    fontSize: 16,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final liveRequest = request;
    final resolved = liveRequest.status != HospitalRegistrationStatus.pending;
    final decision = liveRequest.decision;
    final demo = scope.hospitalAdminDemo;

    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                            child: const Text('‹  Hospital requests'),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const _Banner(
                          text:
                              'Shared in-memory registration demo. Approval '
                              'records a demo decision only.',
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Review registration',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '${liveRequest.requestId} · ${_statusLabel(liveRequest.status)}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Submitted ${_formatDateTime(liveRequest.submittedAt)}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 20),
                        _SubmittedDetailsCard(
                          hospitalName: liveRequest.details.hospitalName,
                          email: liveRequest.details.officialEmail,
                          contactNumber: liveRequest.details.contactNumber,
                          address: liveRequest.details.address,
                        ),
                        if (resolved && decision != null) ...[
                          const SizedBox(height: 24),
                          _DecisionRecordCard(
                            statusLabel: _statusLabel(decision.status),
                            adminId: decision.actorAdminId,
                            decidedAtLabel: _formatDateTime(decision.decidedAt),
                            reviewNote: decision.reviewNote,
                          ),
                        ] else ...[
                          const SizedBox(height: 24),
                          const Text(
                            'Review note',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _noteController,
                            enabled: !_deciding,
                            minLines: 4,
                            maxLines: 8,
                            textInputAction: TextInputAction.newline,
                            decoration: const InputDecoration(
                              hintText:
                                  'Record the checks completed and the reason '
                                  'for your decision.',
                              alignLabelWithHint: true,
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        const _ApprovalNotice(
                          text:
                              'Approval records a demo registration decision. '
                              'Incident assignment is a separate demo step.',
                        ),
                        if (demo != null &&
                            liveRequest.status ==
                                HospitalRegistrationStatus.approved) ...[
                          const SizedBox(height: 16),
                          if (demo.assignedRequestId == null)
                            OutlinedButton(
                              onPressed: () => _assignDemoIncident(scope),
                              child: const Text('Assign demo incident'),
                            )
                          else
                            Text(
                              demo.assignedRequestId == liveRequest.requestId
                                  ? 'Assigned incident: $kAdminDemoIncidentId'
                                  : 'Demo incident already assigned to '
                                        '${demo.assignedHospital!.displayName}.',
                            ),
                        ],
                        if (loadError != null) ...[
                          const SizedBox(height: 16),
                          Text(
                            loadError,
                            style: const TextStyle(
                              color: AppColors.statusDisconnectedTitle,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              height: 1.35,
                            ),
                          ),
                        ],
                        if (!resolved) ...[
                          const SizedBox(height: 24),
                          _DecisionActions(
                            deciding: _deciding,
                            onApprove: () => _decideLive(
                              HospitalRegistrationStatus.approved,
                            ),
                            onReject: () => _decideLive(
                              HospitalRegistrationStatus.rejected,
                            ),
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

class _Banner extends StatelessWidget {
  const _Banner({required this.text});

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

class _SubmittedDetailsCard extends StatelessWidget {
  const _SubmittedDetailsCard({
    required this.hospitalName,
    required this.email,
    required this.contactNumber,
    required this.address,
  });

  final String hospitalName;
  final String email;
  final String contactNumber;
  final String address;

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
          const Text(
            'Submitted hospital details',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 14),
          _DetailRow(label: 'Hospital', value: hospitalName),
          const SizedBox(height: 12),
          _DetailRow(label: 'Email', value: email),
          const SizedBox(height: 12),
          _DetailRow(label: 'Contact number', value: contactNumber),
          const SizedBox(height: 12),
          _DetailRow(label: 'Address', value: address),
        ],
      ),
    );
  }
}

class _DecisionRecordCard extends StatelessWidget {
  const _DecisionRecordCard({
    required this.statusLabel,
    required this.adminId,
    required this.decidedAtLabel,
    required this.reviewNote,
  });

  final String statusLabel;
  final String adminId;
  final String decidedAtLabel;
  final String? reviewNote;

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
          const Text(
            'Recorded decision',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 14),
          _DetailRow(label: 'Decision', value: statusLabel),
          const SizedBox(height: 12),
          _DetailRow(label: 'Deciding admin ID', value: adminId),
          const SizedBox(height: 12),
          _DetailRow(label: 'Decision time', value: decidedAtLabel),
          const SizedBox(height: 12),
          _DetailRow(
            label: 'Review note',
            value: (reviewNote == null || reviewNote!.isEmpty)
                ? 'No note recorded'
                : reviewNote!,
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.muted,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: AppColors.navy,
            fontSize: 17,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
      ],
    );
  }
}

class _ApprovalNotice extends StatelessWidget {
  const _ApprovalNotice({required this.text});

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

class _DecisionActions extends StatelessWidget {
  const _DecisionActions({
    required this.onApprove,
    required this.onReject,
    required this.deciding,
  });

  final VoidCallback onApprove;
  final VoidCallback onReject;
  final bool deciding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = constraints.maxWidth >= 400;
        final approve = FilledButton(
          onPressed: deciding ? null : onApprove,
          child: Text(deciding ? 'Saving…' : 'Approve request'),
        );
        final reject = OutlinedButton(
          onPressed: deciding ? null : onReject,
          style: OutlinedButton.styleFrom(
            foregroundColor: _rejectActionColor,
            minimumSize: const Size.fromHeight(58),
            side: const BorderSide(color: _rejectActionColor, width: 2),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            textStyle: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: const Text('Reject request'),
        );

        if (sideBySide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: approve),
              const SizedBox(width: 12),
              Expanded(child: reject),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [approve, const SizedBox(height: 12), reject],
        );
      },
    );
  }
}
