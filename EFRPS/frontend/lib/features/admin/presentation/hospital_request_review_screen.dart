import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/sample_hospital_registration_request.dart';

const Color _rejectActionColor = Color(0xFFA4452D);

/// Development preview of admin hospital-registration review (Figure 4.14(b)).
///
/// Presentation fixture only. Approve/Reject show preview messages and do not
/// change status, activate accounts, send email, grant incident access, save
/// notes, invent administrator identity, or claim authenticity verification.
class HospitalRequestReviewScreen extends StatefulWidget {
  const HospitalRequestReviewScreen({super.key, required this.request});

  final SampleHospitalRegistrationRequest request;

  @override
  State<HospitalRequestReviewScreen> createState() =>
      _HospitalRequestReviewScreenState();
}

class _HospitalRequestReviewScreenState
    extends State<HospitalRequestReviewScreen> {
  final _noteController = TextEditingController();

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

  @override
  Widget build(BuildContext context) {
    final request = widget.request;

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
                        const _PreviewBanner(),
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
                        _SubmittedDetailsCard(request: request),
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
                        const _ApprovalNotice(),
                        const SizedBox(height: 24),
                        _DecisionActions(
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
        'Preview — fictional hospital registration request',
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

class _SubmittedDetailsCard extends StatelessWidget {
  const _SubmittedDetailsCard({required this.request});

  final SampleHospitalRegistrationRequest request;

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
          _DetailRow(label: 'Hospital', value: request.hospitalName),
          const SizedBox(height: 12),
          _DetailRow(label: 'Email', value: request.email),
          const SizedBox(height: 12),
          _DetailRow(label: 'Contact number', value: request.contactNumber),
          const SizedBox(height: 12),
          _DetailRow(label: 'Address', value: request.address),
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
  const _ApprovalNotice();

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
        'Approval permits hospital account activation. Access to each '
        'incident still requires authorisation.',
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

class _DecisionActions extends StatelessWidget {
  const _DecisionActions({required this.onApprove, required this.onReject});

  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = constraints.maxWidth >= 400;
        final approve = FilledButton(
          onPressed: onApprove,
          child: const Text('Approve request'),
        );
        final reject = OutlinedButton(
          onPressed: onReject,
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
