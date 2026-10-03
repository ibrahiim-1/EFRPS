import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/accounts/account_profile_models.dart';
import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/accounts/account_session_state.dart';
import '../../../core/emergency_contacts/emergency_contact_models.dart';
import '../../../core/emergency_contacts/emergency_contact_schema.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/profile/patient_profile_models.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/session/display_name_update_workflow_controller.dart';
import '../../../core/session/emergency_contact_workflow_controller.dart';
import '../../../core/theme/app_theme.dart';

/// Whether [PatientProfileScreen] uses demo mocks or the signed-in account.
enum PatientProfileMode {
  /// In-memory demo profile under [DevelopmentPatientProfile].
  developmentPreview,

  /// Authenticated `users/{uid}` profile via [AppSessionScope].
  authenticated,
}

/// Patient profile and emergency-contact management (FR-02 / FR-04).
///
/// Demo mode keeps the in-memory contact workflow. Authenticated mode edits
/// the account display name from `users/{uid}` and manages emergency contacts
/// through [EmergencyContactWorkflowController] — never demo data.
class PatientProfileScreen extends StatefulWidget {
  const PatientProfileScreen({
    super.key,
    this.mode = PatientProfileMode.developmentPreview,
  });

  final PatientProfileMode mode;

  @override
  State<PatientProfileScreen> createState() => _PatientProfileScreenState();
}

class _PatientProfileScreenState extends State<PatientProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late String _savedName;
  late String _accountEmail;
  bool _saving = false;
  bool _controllersReady = false;

  bool get _isAuthenticated => widget.mode == PatientProfileMode.authenticated;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controllersReady) {
      return;
    }
    if (_isAuthenticated) {
      final scope = AppSessionScope.of(context);
      final state = scope.accountSession.state;
      if (state is! AccountSessionReady ||
          state.profile.role != AccountRole.patient) {
        return;
      }
      _nameController = TextEditingController(text: state.profile.displayName);
      _savedName = state.profile.displayName;
      _accountEmail = state.profile.email;
    } else {
      final scope = DevelopmentPatientProfile.of(context);
      final profile = scope.profileService.profileFor(scope.patientId);
      _nameController = TextEditingController(text: profile.displayName);
      _savedName = profile.displayName;
      _accountEmail = profile.email;
    }
    _controllersReady = true;
    _nameController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    if (_controllersReady) {
      _nameController.dispose();
    }
    super.dispose();
  }

  bool get _nameDirty =>
      _controllersReady && _nameController.text.trim() != _savedName;

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String? _validateFullName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) {
      return 'Full name is required.';
    }
    return null;
  }

  Future<void> _saveProfile() async {
    if (_saving) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    if (_isAuthenticated) {
      await _saveAuthenticatedProfile();
      return;
    }

    final scope = DevelopmentPatientProfile.of(context);
    setState(() => _saving = true);
    try {
      final updated = scope.profileService.updateDisplayName(
        actorPatientId: scope.patientId,
        displayName: _nameController.text,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _savedName = updated.displayName;
        _nameController.text = updated.displayName;
        _saving = false;
      });
      _showMessage('Saved for this demo session.');
    } on PatientProfileException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _saving = false);
      _showMessage(error.message);
    }
  }

  Future<void> _saveAuthenticatedProfile() async {
    final scope = AppSessionScope.of(context);
    final state = scope.accountSession.state;
    if (state is! AccountSessionReady ||
        state.profile.role != AccountRole.patient) {
      _showMessage('Sign in again to update your profile.');
      return;
    }
    if (scope.displayNameUpdateWorkflow.isInFlight) {
      return;
    }

    setState(() => _saving = true);
    final identity = state.identity;
    final expected = prepareDisplayName(_nameController.text);
    await scope.displayNameUpdateWorkflow.save(
      identity: identity,
      displayName: _nameController.text,
    );
    if (!mounted) {
      return;
    }

    final workflow = scope.displayNameUpdateWorkflow;
    final ready = scope.accountSession.state;
    setState(() => _saving = false);

    if (ready is AccountSessionReady &&
        ready.identity.uid == identity.uid &&
        ready.profile.displayName == expected) {
      setState(() {
        _savedName = ready.profile.displayName;
        _nameController.text = ready.profile.displayName;
      });
      if (workflow.hasSuccessResult ||
          workflow.phase == DisplayNameUpdatePhase.succeeded) {
        _showMessage('Profile saved.');
      }
      workflow.acknowledgeResult();
      return;
    }

    _showMessage(_describeAuthenticatedError(workflow.lastError));
    workflow.acknowledgeResult();
  }

  String _describeAuthenticatedError(Object? error) {
    if (error is AccountProfileException) {
      return error.message;
    }
    return 'Could not save your profile. Please try again.';
  }

  void _cancelProfileEdits() {
    if (!_nameDirty) {
      _showMessage('No profile edits to discard.');
      return;
    }
    setState(() {
      _nameController.text = _savedName;
    });
    _showMessage('Profile edits discarded.');
  }

  Future<void> _openContactEditor({EmergencyContact? existing}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            EmergencyContactEditorScreen(existing: existing, mode: widget.mode),
      ),
    );
  }

  Future<void> _confirmRemove(EmergencyContact contact) async {
    if (_isAuthenticated) {
      await _confirmRemoveAuthenticated(contact);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Remove emergency contact?'),
          content: Text(
            'Remove ${contact.fullName} (${contact.contactNumber}) from this '
            'demo session? This does not delete any account.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      if (confirmed == false && mounted) {
        _showMessage('Contact left unchanged.');
      }
      return;
    }

    final scope = DevelopmentPatientProfile.of(context);
    try {
      scope.profileService.removeContact(
        actorPatientId: scope.patientId,
        contactId: contact.contactId,
      );
      if (!mounted) {
        return;
      }
      _showMessage('Saved for this demo session.');
    } on PatientProfileException catch (error) {
      if (!mounted) {
        return;
      }
      _showMessage(error.message);
    }
  }

  Future<void> _confirmRemoveAuthenticated(EmergencyContact contact) async {
    final scope = AppSessionScope.of(context);
    final workflow = scope.emergencyContactWorkflow;
    if (!workflow.canMutate || workflow.isMutationInFlight) {
      _showMessage(
        workflow.isMutationInFlight
            ? 'A contact change is already in progress.'
            : 'Confirm your account connection before changing contacts.',
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Remove emergency contact?'),
          content: Text(
            'Remove ${contact.fullName} (${contact.contactNumber})? '
            'This does not delete any app account.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      if (confirmed == false && mounted) {
        _showMessage('Contact left unchanged.');
      }
      return;
    }

    final state = scope.accountSession.state;
    if (state is! AccountSessionReady ||
        state.profile.role != AccountRole.patient ||
        !workflow.canMutate) {
      _showMessage('Confirm your account connection before changing contacts.');
      return;
    }

    await workflow.removeContact(
      identity: state.identity,
      contactId: contact.contactId,
    );
    if (!mounted) {
      return;
    }
    if (workflow.hasMutationSuccess) {
      _showMessage('Emergency contact removed.');
      workflow.acknowledgeMutationResult();
      return;
    }
    _showMessage(_describeContactError(workflow.mutationError));
    workflow.acknowledgeMutationResult();
  }

  String _describeContactError(Object? error) {
    if (error is EmergencyContactException) {
      return error.message;
    }
    if (error is EmergencyContactValidationException) {
      return error.message;
    }
    return 'Could not update emergency contacts. Please try again.';
  }

  @override
  Widget build(BuildContext context) {
    if (!_controllersReady) {
      return const Scaffold(
        backgroundColor: AppColors.white,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_isAuthenticated) {
      final scope = AppSessionScope.of(context);
      final workflow = scope.emergencyContactWorkflow;
      return ListenableBuilder(
        listenable: Listenable.merge([workflow, scope.accountSession]),
        builder: (context, _) => _buildScaffold(
          contacts: workflow.contacts,
          authenticatedContactsBody: _AuthenticatedContactsSection(
            workflow: workflow,
            onAdd: workflow.canMutate && !workflow.isMutationInFlight
                ? () => _openContactEditor()
                : null,
            onEdit: (contact) {
              if (!workflow.canMutate || workflow.isMutationInFlight) {
                _showMessage(
                  workflow.isMutationInFlight
                      ? 'A contact change is already in progress.'
                      : 'Confirm your account connection before changing contacts.',
                );
                return;
              }
              _openContactEditor(existing: contact);
            },
            onRemove: _confirmRemove,
            onRetry: () => workflow.retryListObservation(),
          ),
        ),
      );
    }

    final scope = DevelopmentPatientProfile.of(context);
    final contacts = scope.profileService.contactsFor(scope.patientId);
    return _buildScaffold(contacts: contacts);
  }

  Widget _buildScaffold({
    required List<EmergencyContact> contacts,
    Widget? authenticatedContactsBody,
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
                      maxWidth: AppTheme.formMaxWidth,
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
                              child: const Text('‹  Dashboard'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Profile',
                            style: TextStyle(
                              color: AppColors.navy,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _isAuthenticated
                                ? 'Update your permitted profile details and '
                                      'manage your emergency contacts.'
                                : 'Update your permitted profile details and '
                                      'manage emergency contacts for this demo.',
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 15,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (_isAuthenticated)
                            const _NoticeBanner(
                              text:
                                  'Signed-in account profile. Full name is '
                                  'stored on your EFRPS account document. '
                                  'Emergency contacts are stored separately '
                                  'and do not change your account role or email.',
                            )
                          else
                            const _NoticeBanner(
                              text:
                                  'Development preview — in-memory profile for '
                                  'Bilal Ahmed (demo-patient-bilal). Restarting '
                                  'the app resets this state. Not an '
                                  'authenticated session.',
                            ),
                          const SizedBox(height: 24),
                          const Text(
                            'Account',
                            style: TextStyle(
                              color: AppColors.navy,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Full name',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _nameController,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.name],
                            decoration: const InputDecoration(
                              hintText: 'Enter your full name',
                            ),
                            validator: _validateFullName,
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Email address',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _ReadOnlyField(value: _accountEmail),
                          const SizedBox(height: 8),
                          const Text(
                            'Account email cannot be changed here.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 13,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _saving || !_nameDirty
                                ? null
                                : _saveProfile,
                            child: Text(_saving ? 'Saving…' : 'Save profile'),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: _saving ? null : _cancelProfileEdits,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.teal,
                              minimumSize: const Size.fromHeight(52),
                              side: const BorderSide(color: AppColors.teal),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: const Text('Cancel profile edits'),
                          ),
                          const SizedBox(height: 32),
                          const Text(
                            'Emergency contacts',
                            style: TextStyle(
                              color: AppColors.navy,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (authenticatedContactsBody != null)
                            authenticatedContactsBody
                          else ...[
                            const Text(
                              'External recipients only. Adding a contact does '
                              'not create an app account or caretaker link, and '
                              'does not send notifications.',
                              style: TextStyle(
                                color: AppColors.muted,
                                fontSize: 14,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 16),
                            if (contacts.isEmpty)
                              const _EmptyContactsCard()
                            else
                              for (final contact in contacts) ...[
                                _ContactCard(
                                  contact: contact,
                                  onEdit: () =>
                                      _openContactEditor(existing: contact),
                                  onRemove: () => _confirmRemove(contact),
                                ),
                                const SizedBox(height: 12),
                              ],
                            FilledButton(
                              onPressed: () => _openContactEditor(),
                              child: const Text('Add emergency contact'),
                            ),
                            const SizedBox(height: 12),
                            const _NoticeBanner(
                              text:
                                  'Demo fields: full name and contact number. '
                                  'The report does not lock additional contact '
                                  'attributes for this screen.',
                            ),
                          ],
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

/// Add or edit a single emergency contact. Cancel / back does not write.
class EmergencyContactEditorScreen extends StatefulWidget {
  const EmergencyContactEditorScreen({
    super.key,
    this.existing,
    this.mode = PatientProfileMode.developmentPreview,
  });

  final EmergencyContact? existing;
  final PatientProfileMode mode;

  @override
  State<EmergencyContactEditorScreen> createState() =>
      _EmergencyContactEditorScreenState();
}

class _EmergencyContactEditorScreenState
    extends State<EmergencyContactEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _numberController;
  bool _saving = false;
  bool _saveSucceeded = false;
  bool _createIdReserved = false;
  EmergencyContactWorkflowController? _workflow;

  bool get _isEditing => widget.existing != null;
  bool get _isAuthenticated => widget.mode == PatientProfileMode.authenticated;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.existing?.fullName ?? '',
    );
    _numberController = TextEditingController(
      text: widget.existing?.contactNumber ?? '',
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isAuthenticated) {
      return;
    }
    _workflow = AppSessionScope.of(context).emergencyContactWorkflow;
    if (_isEditing || _createIdReserved) {
      return;
    }
    final state = AppSessionScope.of(context).accountSession.state;
    if (state is AccountSessionReady &&
        state.profile.role == AccountRole.patient) {
      _workflow!.ensurePendingCreateContactId(state.identity);
      _createIdReserved = true;
    }
  }

  @override
  void dispose() {
    if (_isAuthenticated &&
        !_isEditing &&
        !_saveSucceeded &&
        _createIdReserved) {
      _workflow?.discardPendingCreateContactId();
    }
    _nameController.dispose();
    _numberController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String? _validateFullName(String? value) {
    try {
      requireEmergencyContactName(value ?? '');
      return null;
    } on EmergencyContactValidationException catch (error) {
      return error.message;
    }
  }

  String? _validateContactNumber(String? value) {
    try {
      requireEmergencyContactNumber(value ?? '');
      return null;
    } on EmergencyContactValidationException catch (error) {
      return error.message;
    }
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    if (_isAuthenticated) {
      await _saveAuthenticated();
      return;
    }

    final scope = DevelopmentPatientProfile.of(context);
    setState(() => _saving = true);
    try {
      if (_isEditing) {
        scope.profileService.updateContact(
          actorPatientId: scope.patientId,
          contactId: widget.existing!.contactId,
          fullName: _nameController.text,
          contactNumber: _numberController.text,
        );
      } else {
        scope.profileService.addContact(
          actorPatientId: scope.patientId,
          fullName: _nameController.text,
          contactNumber: _numberController.text,
        );
      }
      if (!mounted) {
        return;
      }
      _showMessage('Saved for this demo session.');
      Navigator.of(context).pop();
    } on PatientProfileException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _saving = false);
      _showMessage(error.message);
    }
  }

  Future<void> _saveAuthenticated() async {
    final scope = AppSessionScope.of(context);
    final workflow = scope.emergencyContactWorkflow;
    final state = scope.accountSession.state;
    if (state is! AccountSessionReady ||
        state.profile.role != AccountRole.patient ||
        !workflow.canMutate) {
      _showMessage('Confirm your account connection before changing contacts.');
      return;
    }
    if (workflow.isMutationInFlight) {
      return;
    }

    setState(() => _saving = true);
    if (_isEditing) {
      await workflow.updateContact(
        identity: state.identity,
        contactId: widget.existing!.contactId,
        fullName: _nameController.text,
        contactNumber: _numberController.text,
      );
    } else {
      await workflow.createContact(
        identity: state.identity,
        fullName: _nameController.text,
        contactNumber: _numberController.text,
      );
    }
    if (!mounted) {
      return;
    }
    setState(() => _saving = false);

    if (workflow.hasMutationSuccess) {
      _saveSucceeded = true;
      _showMessage(
        _isEditing ? 'Emergency contact updated.' : 'Emergency contact saved.',
      );
      workflow.acknowledgeMutationResult();
      Navigator.of(context).pop();
      return;
    }

    final error = workflow.mutationError;
    _showMessage(
      error is EmergencyContactException
          ? error.message
          : 'Could not save this emergency contact. Please try again.',
    );
    workflow.acknowledgeMutationResult();
  }

  void _onCancel() {
    if (_saving) {
      return;
    }
    Navigator.of(context).pop();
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
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 48,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppTheme.formMaxWidth,
                    ),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: _saving ? null : _onCancel,
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('‹  Profile'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _isEditing
                                ? 'Edit emergency contact'
                                : 'Add emergency contact',
                            style: const TextStyle(
                              color: AppColors.navy,
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _isAuthenticated
                                ? 'External recipients only. Adding a contact '
                                      'does not create an app account or '
                                      'caretaker link, and does not send '
                                      'notifications.'
                                : 'These details stay in this demo session only. '
                                      'No notification is sent and the contact is '
                                      'not given monitoring access.',
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 14,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 20),
                          const Text(
                            'Full name',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _nameController,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              hintText: 'Enter contact full name',
                            ),
                            validator: _validateFullName,
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Contact number',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _numberController,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.done,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[\d\s+\-()]'),
                              ),
                            ],
                            decoration: const InputDecoration(
                              hintText: 'Enter contact number',
                            ),
                            validator: _validateContactNumber,
                          ),
                          const SizedBox(height: 24),
                          FilledButton(
                            onPressed: _saving ? null : _save,
                            child: Text(_saving ? 'Saving…' : 'Save contact'),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: _saving ? null : _onCancel,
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

class _AuthenticatedContactsSection extends StatelessWidget {
  const _AuthenticatedContactsSection({
    required this.workflow,
    required this.onAdd,
    required this.onEdit,
    required this.onRemove,
    required this.onRetry,
  });

  final EmergencyContactWorkflowController workflow;
  final VoidCallback? onAdd;
  final ValueChanged<EmergencyContact> onEdit;
  final ValueChanged<EmergencyContact> onRemove;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'External recipients only. Adding a contact does not create an app '
          'account or caretaker link, and does not send notifications.',
          style: TextStyle(color: AppColors.muted, fontSize: 14, height: 1.4),
        ),
        const SizedBox(height: 12),
        if (!workflow.canMutate)
          const _NoticeBanner(
            text:
                'Contact changes are paused until your account connection is '
                'confirmed again. Existing contacts stay visible when available.',
          ),
        if (workflow.isObservationPendingOrCached) ...[
          const SizedBox(height: 8),
          const _NoticeBanner(
            text:
                'Contact list is still syncing. A cached or pending empty '
                'result is not treated as a confirmed empty list.',
          ),
        ],
        const SizedBox(height: 12),
        if (workflow.isListLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (workflow.listError != null || workflow.hasListParseError) ...[
          _NoticeBanner(
            text: workflow.listError is EmergencyContactException
                ? (workflow.listError! as EmergencyContactException).message
                : 'Could not load emergency contacts.',
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: onRetry,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.teal,
              minimumSize: const Size.fromHeight(52),
              side: const BorderSide(color: AppColors.teal),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Text('Retry contacts'),
          ),
        ] else if (workflow.isConfirmedEmpty)
          const _EmptyContactsCard()
        else if (workflow.contacts.isEmpty &&
            workflow.isObservationPendingOrCached)
          const _NoticeBanner(
            text:
                'Waiting for a server-confirmed contact list. No contacts are '
                'shown as confirmed empty yet.',
          )
        else
          for (final contact in workflow.contacts) ...[
            _ContactCard(
              contact: contact,
              onEdit: () => onEdit(contact),
              onRemove: () => onRemove(contact),
            ),
            const SizedBox(height: 12),
          ],
        if (!workflow.isListLoading &&
            workflow.listError == null &&
            !workflow.hasListParseError) ...[
          const SizedBox(height: 8),
          FilledButton(
            onPressed: onAdd,
            child: Text(
              workflow.isMutationInFlight
                  ? 'Saving contact…'
                  : 'Add emergency contact',
            ),
          ),
        ],
      ],
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 14,
          height: 1.4,
        ),
      ),
    );
  }
}

class _ReadOnlyField extends StatelessWidget {
  const _ReadOnlyField({required this.value});

  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Text(
        value,
        style: const TextStyle(
          color: AppColors.navy,
          fontSize: 16,
          height: 1.3,
        ),
      ),
    );
  }
}

class _EmptyContactsCard extends StatelessWidget {
  const _EmptyContactsCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: const Text(
        'No emergency contacts yet.',
        style: TextStyle(color: AppColors.muted, fontSize: 15, height: 1.4),
      ),
    );
  }
}

class _ContactCard extends StatelessWidget {
  const _ContactCard({
    required this.contact,
    required this.onEdit,
    required this.onRemove,
  });

  final EmergencyContact contact;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            contact.fullName,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            contact.contactNumber,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton(
                onPressed: onEdit,
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Edit'),
              ),
              const SizedBox(width: 16),
              TextButton(
                onPressed: onRemove,
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
