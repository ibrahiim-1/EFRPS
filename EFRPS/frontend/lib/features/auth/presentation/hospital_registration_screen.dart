import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/hospital_registration/hospital_registration_models.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/theme/app_theme.dart';

typedef SubmitHospitalWithCoordinates =
    Future<HospitalRegistrationRequest> Function(
      String operationId,
      HospitalRegistrationDetails details,
      double latitude,
      double longitude,
    );

/// Hospital registration request matching Figure 4.8(c).
///
/// When [DevelopmentHospitalRegistration] is available, submissions go to the
/// shared in-memory demo service. Outside that host, validation still runs and
/// the form reports that submission is not connected — it never invents mock
/// success.
class HospitalRegistrationScreen extends StatefulWidget {
  const HospitalRegistrationScreen({
    super.key,
    this.backLabel = 'Back to sign in',
    this.submitWithCoordinates,
    this.initialOfficialEmail,
  });

  final String backLabel;
  final SubmitHospitalWithCoordinates? submitWithCoordinates;
  final String? initialOfficialEmail;

  @override
  State<HospitalRegistrationScreen> createState() =>
      _HospitalRegistrationScreenState();
}

class _HospitalRegistrationScreenState
    extends State<HospitalRegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _hospitalNameController = TextEditingController();
  late final _emailController = TextEditingController(
    text: widget.initialOfficialEmail,
  );
  final _contactController = TextEditingController();
  final _addressController = TextEditingController();
  final _latitudeController = TextEditingController();
  final _longitudeController = TextEditingController();

  static final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  static final RegExp _contactAllowed = RegExp(r'^\+?[\d\s()\-]+$');

  bool _submitting = false;
  String? _operationId;
  String? _operationHospitalName;
  String? _operationEmail;
  String? _operationContact;
  String? _operationAddress;
  double? _operationLatitude;
  double? _operationLongitude;
  String? _errorMessage;
  HospitalRegistrationRequest? _receipt;

  @override
  void dispose() {
    _hospitalNameController.dispose();
    _emailController.dispose();
    _contactController.dispose();
    _addressController.dispose();
    _latitudeController.dispose();
    _longitudeController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _newOperationId() {
    return 'hreg-submit-${DateTime.now().microsecondsSinceEpoch}';
  }

  void _prepareAnotherSubmission() {
    setState(() {
      _receipt = null;
      _errorMessage = null;
      _submitting = false;
      _operationId = null;
      _operationHospitalName = null;
      _operationEmail = null;
      _operationContact = null;
      _operationAddress = null;
      _operationLatitude = null;
      _operationLongitude = null;
      _hospitalNameController.clear();
      _emailController.clear();
      _contactController.clear();
      _addressController.clear();
      _latitudeController.clear();
      _longitudeController.clear();
    });
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final scope = DevelopmentHospitalRegistration.maybeOf(context);
    final submitWithCoordinates = widget.submitWithCoordinates;
    if (scope == null && submitWithCoordinates == null) {
      // Outside the debug host — never invent a successful mock submission.
      _showMessage(
        'Details validated. Hospital request submission is not connected yet.',
      );
      return;
    }

    final hospitalName = _hospitalNameController.text.trim();
    final email = _emailController.text.trim();
    final contact = _contactController.text.trim();
    final address = _addressController.text.trim();
    final latitude = double.tryParse(_latitudeController.text.trim());
    final longitude = double.tryParse(_longitudeController.text.trim());

    // One operation ID per logical submission; preserve it for identical retries.
    if (_operationId == null ||
        _operationHospitalName != hospitalName ||
        _operationEmail != email ||
        _operationContact != contact ||
        _operationAddress != address ||
        _operationLatitude != latitude ||
        _operationLongitude != longitude) {
      _operationId = _newOperationId();
      _operationHospitalName = hospitalName;
      _operationEmail = email;
      _operationContact = contact;
      _operationAddress = address;
      _operationLatitude = latitude;
      _operationLongitude = longitude;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final request = submitWithCoordinates != null
          ? await submitWithCoordinates(
              _operationId!,
              HospitalRegistrationDetails(
                hospitalName: hospitalName,
                officialEmail: email,
                contactNumber: contact,
                address: address,
              ),
              latitude!,
              longitude!,
            )
          : scope!.registrationService.submitRegistrationRequest(
              operationId: _operationId!,
              hospitalName: hospitalName,
              officialEmail: email,
              contactNumber: contact,
              address: address,
            );
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _receipt = request;
      });
    } on HospitalRegistrationServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _errorMessage = error.message;
      });
      _showMessage(error.message);
    }
  }

  Widget _coordinateField(
    String label,
    TextEditingController controller,
    int limit,
  ) => TextFormField(
    controller: controller,
    decoration: InputDecoration(labelText: label),
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
    validator: (input) {
      final number = double.tryParse(input?.trim() ?? '');
      return number != null && number.isFinite && number.abs() <= limit
          ? null
          : 'Enter a value between -$limit and $limit.';
    },
  );

  String? _validateHospitalName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) {
      return 'Hospital name is required.';
    }
    return null;
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) {
      return 'Official email address is required.';
    }
    if (!_emailPattern.hasMatch(email)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  String? _validateContact(String? value) {
    final contact = value?.trim() ?? '';
    if (contact.isEmpty) {
      return 'Contact number is required.';
    }
    if (!_contactAllowed.hasMatch(contact)) {
      return 'Enter a valid contact number.';
    }
    final digitCount = contact.replaceAll(RegExp(r'\D'), '').length;
    if (digitCount < 7 || digitCount > 15) {
      return 'Enter a contact number with 7 to 15 digits.';
    }
    return null;
  }

  String? _validateAddress(String? value) {
    final address = value?.trim() ?? '';
    if (address.isEmpty) {
      return 'Hospital address is required.';
    }
    return null;
  }

  void _goBack() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    // Registration is the initial route inside the sign-in preview shell.
    Navigator.of(context, rootNavigator: true).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final demoRegistration = DevelopmentHospitalRegistration.maybeOf(context);
    final receipt = _receipt;

    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 64,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppTheme.formMaxWidth,
                    ),
                    child: receipt != null
                        ? _SubmissionReceipt(
                            request: receipt,
                            backLabel: widget.backLabel,
                            onSubmitAnother: _prepareAnotherSubmission,
                            onBack: _goBack,
                          )
                        : Form(
                            key: _formKey,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton(
                                    onPressed: _goBack,
                                    style: TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text('‹  ${widget.backLabel}'),
                                  ),
                                ),
                                const SizedBox(height: 24),
                                if (kDebugMode && demoRegistration != null) ...[
                                  const _DemoBanner(),
                                  const SizedBox(height: 12),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton(
                                      onPressed: () {
                                        // Debug aid only: fills controllers.
                                        // Does not submit or create records.
                                        setState(() {
                                          _hospitalNameController.text =
                                              'Example Demo Hospital';
                                          _emailController.text =
                                              'hospital.demo@example.com';
                                          _contactController.text =
                                              '+92 21 5550123';
                                          _addressController.text =
                                              '100 Sample Road, Demo City';
                                          _errorMessage = null;
                                        });
                                      },
                                      style: TextButton.styleFrom(
                                        padding: EdgeInsets.zero,
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const Text(
                                        'Development: Fill sample details',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ] else if (demoRegistration != null) ...[
                                  const _DemoBanner(),
                                  const SizedBox(height: 20),
                                ],
                                const Text(
                                  'Register a hospital',
                                  style: TextStyle(
                                    color: AppColors.navy,
                                    fontSize: 25,
                                    fontWeight: FontWeight.w700,
                                    height: 1.2,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'Submit your details for administrator review.',
                                  style: TextStyle(
                                    color: AppColors.muted,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w400,
                                    height: 1.3,
                                  ),
                                ),
                                const SizedBox(height: 28),
                                const Text(
                                  'Hospital name',
                                  style: TextStyle(
                                    color: AppColors.label,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  controller: _hospitalNameController,
                                  textCapitalization: TextCapitalization.words,
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(
                                    hintText: 'Enter hospital name',
                                  ),
                                  validator: _validateHospitalName,
                                ),
                                const SizedBox(height: 20),
                                const Text(
                                  'Official email address',
                                  style: TextStyle(
                                    color: AppColors.label,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  controller: _emailController,
                                  keyboardType: TextInputType.emailAddress,
                                  textInputAction: TextInputAction.next,
                                  autofillHints: const [AutofillHints.email],
                                  decoration: const InputDecoration(
                                    hintText: 'Enter official email address',
                                  ),
                                  validator: _validateEmail,
                                ),
                                const SizedBox(height: 20),
                                const Text(
                                  'Contact number',
                                  style: TextStyle(
                                    color: AppColors.label,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  controller: _contactController,
                                  keyboardType: TextInputType.phone,
                                  textInputAction: TextInputAction.next,
                                  autofillHints: const [
                                    AutofillHints.telephoneNumber,
                                  ],
                                  decoration: const InputDecoration(
                                    hintText: 'Enter hospital contact number',
                                  ),
                                  validator: _validateContact,
                                ),
                                const SizedBox(height: 20),
                                const Text(
                                  'Hospital address',
                                  style: TextStyle(
                                    color: AppColors.label,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  controller: _addressController,
                                  keyboardType: TextInputType.multiline,
                                  textInputAction: TextInputAction.newline,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  minLines: 3,
                                  maxLines: 5,
                                  decoration: const InputDecoration(
                                    hintText: 'Enter address and city',
                                    alignLabelWithHint: true,
                                  ),
                                  validator: _validateAddress,
                                ),
                                if (widget.submitWithCoordinates != null) ...[
                                  const SizedBox(height: 16),
                                  _coordinateField(
                                    'Latitude',
                                    _latitudeController,
                                    90,
                                  ),
                                  const SizedBox(height: 12),
                                  _coordinateField(
                                    'Longitude',
                                    _longitudeController,
                                    180,
                                  ),
                                ],
                                const SizedBox(height: 20),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppColors.noticeFill,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: AppColors.noticeBorder,
                                    ),
                                  ),
                                  child: const Text(
                                    'Hospital access becomes available only after '
                                    'approval and account setup.',
                                    style: TextStyle(
                                      color: AppColors.noticeText,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w400,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                                if (_errorMessage != null) ...[
                                  const SizedBox(height: 16),
                                  Text(
                                    _errorMessage!,
                                    style: const TextStyle(
                                      color: AppColors.statusDisconnectedTitle,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 24),
                                FilledButton(
                                  onPressed: _submitting ? null : _submit,
                                  child: Text(
                                    _submitting
                                        ? 'Submitting…'
                                        : 'Submit request',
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

class _DemoBanner extends StatelessWidget {
  const _DemoBanner();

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
        'In-memory hospital registration demo. Submissions stay on this device '
        'and are not sent externally. Restarting the app clears them.',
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

class _SubmissionReceipt extends StatelessWidget {
  const _SubmissionReceipt({
    required this.request,
    required this.backLabel,
    required this.onSubmitAnother,
    required this.onBack,
  });

  final HospitalRegistrationRequest request;
  final String backLabel;
  final VoidCallback onSubmitAnother;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: onBack,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text('‹  $backLabel'),
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Request submitted',
          style: TextStyle(
            color: AppColors.navy,
            fontSize: 25,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 12),
        Container(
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
                'Submitted for review — demo only',
                style: TextStyle(
                  color: AppColors.navy,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Request ID: ${request.requestId}',
                style: const TextStyle(
                  color: AppColors.label,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                request.details.hospitalName,
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 15,
                  fontWeight: FontWeight.w400,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'This does not create credentials, activate a hospital '
                'account, send email, or verify the hospital.',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: onSubmitAnother,
          child: const Text('Submit another request'),
        ),
      ],
    );
  }
}
