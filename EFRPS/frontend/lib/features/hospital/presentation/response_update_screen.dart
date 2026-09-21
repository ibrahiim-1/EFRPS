import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/hospital_response_status.dart';
import '../data/sample_emergency_incident.dart';

/// Development preview of the hospital response-update form (Figure 4.13(b)).
///
/// Unsaved local form values only. Does not persist updates, change
/// acknowledgement or emergency reason, claim dispatch, alter delivery
/// status, invent timestamps/staff identity, or populate dashboards.
class ResponseUpdateScreen extends StatefulWidget {
  const ResponseUpdateScreen({super.key, required this.incident});

  final SampleEmergencyIncident incident;

  @override
  State<ResponseUpdateScreen> createState() => _ResponseUpdateScreenState();
}

class _ResponseUpdateScreenState extends State<ResponseUpdateScreen> {
  final _formKey = GlobalKey<FormState>();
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

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    // Selection and note remain unsaved form values only.
    _showMessage(
      'Details validated. Response update submission is not connected yet.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final incident = widget.incident;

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
                    child: Form(
                      key: _formKey,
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
                              child: const Text('‹  Emergency details'),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const _PreviewBanner(),
                          const SizedBox(height: 20),
                          const Text(
                            'Record response update',
                            style: TextStyle(
                              color: AppColors.navy,
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Incident: ${incident.incidentId} · '
                            '${incident.patientDisplayName}',
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 20),
                          const _AcknowledgementCard(),
                          const SizedBox(height: 24),
                          const Text(
                            'Hospital response status',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<HospitalResponseStatus>(
                            initialValue: null,
                            isExpanded: true,
                            hint: const Text('Choose a response status'),
                            decoration: const InputDecoration(),
                            items: [
                              for (final status
                                  in HospitalResponseStatus.dropdownValues)
                                DropdownMenuItem<HospitalResponseStatus>(
                                  value: status,
                                  child: Text(status.label),
                                ),
                            ],
                            onChanged: (_) {},
                            validator: (value) {
                              if (value == null) {
                                return 'Choose a response status.';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 20),
                          const Text(
                            'Response note',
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
                                  'Enter the action taken or the current '
                                  'response information.',
                              alignLabelWithHint: true,
                            ),
                          ),
                          const SizedBox(height: 24),
                          FilledButton(
                            onPressed: _submit,
                            child: const Text('Save response update'),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'The original emergency reason remains in the '
                            'incident record.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 15,
                              fontWeight: FontWeight.w400,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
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
        'Preview — response updates are not saved',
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

class _AcknowledgementCard extends StatelessWidget {
  const _AcknowledgementCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Current acknowledgement',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'No acknowledgement recorded',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}
