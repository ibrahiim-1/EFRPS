import 'package:flutter/material.dart';

import '../../../core/incidents/incident_models.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/theme/app_theme.dart';
import '../data/hospital_response_status.dart';
import '../data/sample_emergency_incident.dart';
import 'emergency_details_screen.dart';

/// Hospital response-update form (Figure 4.13(b)).
///
/// Use [ResponseUpdateScreen.sample] for the disconnected preview-only form,
/// or [ResponseUpdateScreen.live] for the shared [IncidentService].
class ResponseUpdateScreen extends StatefulWidget {
  /// Sample-only form. Validates locally and does not save.
  // ignore: prefer_const_constructors_in_immutables
  ResponseUpdateScreen.sample({
    super.key,
    required SampleEmergencyIncident incident,
  }) : sampleIncident = incident,
       incidentId = null;

  /// Live form backed by the shared in-memory incident service.
  const ResponseUpdateScreen.live({super.key, required String this.incidentId})
    : sampleIncident = null;

  final SampleEmergencyIncident? sampleIncident;
  final String? incidentId;

  bool get isLive => incidentId != null;

  @override
  State<ResponseUpdateScreen> createState() => _ResponseUpdateScreenState();
}

class _ResponseUpdateScreenState extends State<ResponseUpdateScreen> {
  final _formKey = GlobalKey<FormState>();
  final _noteController = TextEditingController();

  HospitalResponseStatus? _selectedStatus;
  bool _saving = false;
  String? _operationId;
  HospitalResponseStatus? _operationStatus;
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
    return 'op-${DateTime.now().microsecondsSinceEpoch}';
  }

  String? _normalizedNote() {
    final note = _noteController.text.trim();
    return note.isEmpty ? null : note;
  }

  void _submitSample() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    _showMessage(
      'Details validated. Response update submission is not connected yet.',
    );
  }

  Future<void> _submitLive() async {
    if (_saving) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final scope = DevelopmentHospitalIncidents.maybeOf(context);
    if (scope == null || widget.incidentId == null) {
      setState(() {
        _errorMessage = 'Incident service is not available in this preview.';
      });
      return;
    }

    final status = _selectedStatus!;
    final note = _normalizedNote();

    // Retain one operationId for retries of this unchanged submission.
    if (_operationId == null ||
        _operationStatus != status ||
        _operationNote != note) {
      _operationId = _newOperationId();
      _operationStatus = status;
      _operationNote = note;
    }

    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      scope.incidentService.addResponseUpdate(
        actorHospitalId: scope.hospital.hospitalId,
        actorAccountId: scope.staffAccountId,
        incidentId: widget.incidentId!,
        status: status,
        operationId: _operationId!,
        note: note,
      );
      if (!mounted) {
        return;
      }
      setState(() => _saving = false);
      _showMessage('Response update saved for this demo session.');
      Navigator.of(context).pop();
    } on IncidentServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _saving = false;
        _errorMessage = error.message;
      });
      _showMessage(error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isLive) {
      return _buildForm(
        titleLine:
            'Incident: ${widget.sampleIncident!.incidentId} · '
            '${widget.sampleIncident!.patientDisplayName}',
        banner: 'Preview — response updates are not saved',
        acknowledgementBody: 'No acknowledgement recorded',
        onSave: _submitSample,
        showDemoDispatchNotice: false,
      );
    }

    final scope = DevelopmentHospitalIncidents.maybeOf(context);
    if (scope == null) {
      return Scaffold(
        backgroundColor: AppColors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _errorMessage ??
                  'Incident service is not available in this preview.',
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

    EmergencyIncident? incident;
    try {
      incident = scope.incidentService.incidentDetails(
        actorHospitalId: scope.hospital.hospitalId,
        incidentId: widget.incidentId!,
      );
    } on IncidentServiceException catch (error) {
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
                  child: const Text('‹  Emergency details'),
                ),
                const SizedBox(height: 16),
                Text(
                  error.message,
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

    final ack = incident.acknowledgement;
    final ackBody = ack == null
        ? 'No acknowledgement recorded'
        : '${ack.actorAccountId}\n${formatIncidentTimestamp(ack.recordedAt)}';

    return _buildForm(
      titleLine:
          'Incident: ${incident.incidentId} · ${incident.patientDisplayName}',
      banner:
          'Development preview — shared in-memory response updates. '
          'Restarting the app resets this state.',
      acknowledgementBody: ackBody,
      onSave: _submitLive,
      showDemoDispatchNotice: true,
    );
  }

  Widget _buildForm({
    required String titleLine,
    required String banner,
    required String acknowledgementBody,
    required VoidCallback onSave,
    required bool showDemoDispatchNotice,
  }) {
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
                          _Banner(text: banner),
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
                            titleLine,
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 20),
                          _AcknowledgementCard(body: acknowledgementBody),
                          if (showDemoDispatchNotice) ...[
                            const SizedBox(height: 16),
                            const _Banner(
                              text:
                                  'Demo only. Recording a response does not '
                                  'contact anyone or dispatch an ambulance.',
                            ),
                          ],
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
                            initialValue: _selectedStatus,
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
                            onChanged: (value) {
                              setState(() => _selectedStatus = value);
                            },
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
                          if (_errorMessage != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _errorMessage!,
                              style: const TextStyle(
                                color: AppColors.statusDisconnectedTitle,
                                fontSize: 14,
                                height: 1.35,
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          FilledButton(
                            onPressed: _saving ? null : onSave,
                            child: Text(
                              _saving ? 'Saving…' : 'Save response update',
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: _saving
                                ? null
                                : () => Navigator.of(context).pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.teal,
                              minimumSize: const Size.fromHeight(52),
                              side: const BorderSide(color: AppColors.teal),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: const Text('Cancel'),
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

class _AcknowledgementCard extends StatelessWidget {
  const _AcknowledgementCard({required this.body});

  final String body;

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Current acknowledgement',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: const TextStyle(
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
