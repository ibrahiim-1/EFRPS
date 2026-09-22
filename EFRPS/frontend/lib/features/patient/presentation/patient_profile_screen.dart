import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/links/development_link_demo.dart';
import '../../../core/profile/patient_profile_models.dart';
import '../../../core/theme/app_theme.dart';

/// Patient profile and emergency-contact management (FR-02 / FR-04 demo).
///
/// No dedicated report prototype exists; layout follows existing form and
/// notice conventions. Account email is read-only. Emergency contacts are
/// external recipients only — not caretaker accounts or link relationships.
class PatientProfileScreen extends StatefulWidget {
  const PatientProfileScreen({super.key});

  @override
  State<PatientProfileScreen> createState() => _PatientProfileScreenState();
}

class _PatientProfileScreenState extends State<PatientProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late String _savedName;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = DevelopmentPatientProfile.of(context);
    final profile = scope.profileService.profileFor(scope.patientId);
    if (!_controllersReady) {
      _nameController = TextEditingController(text: profile.displayName);
      _savedName = profile.displayName;
      _controllersReady = true;
      _nameController.addListener(() => setState(() {}));
    }
  }

  bool _controllersReady = false;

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
        builder: (_) => EmergencyContactEditorScreen(existing: existing),
      ),
    );
  }

  Future<void> _confirmRemove(EmergencyContact contact) async {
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

  @override
  Widget build(BuildContext context) {
    final scope = DevelopmentPatientProfile.of(context);
    final profile = scope.profileService.profileFor(scope.patientId);
    final contacts = scope.profileService.contactsFor(scope.patientId);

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
                          const Text(
                            'Update your permitted profile details and manage '
                            'emergency contacts for this demo.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 15,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 16),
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
                          _ReadOnlyField(value: profile.email),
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
                            onPressed: _cancelProfileEdits,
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
  const EmergencyContactEditorScreen({super.key, this.existing});

  final EmergencyContact? existing;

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

  bool get _isEditing => widget.existing != null;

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
  void dispose() {
    _nameController.dispose();
    _numberController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String? _validateFullName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) {
      return 'Contact full name is required.';
    }
    return null;
  }

  static final RegExp _contactAllowed = RegExp(r'^[\d\s+\-()]+$');

  String? _validateContactNumber(String? value) {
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

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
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
                              onPressed: () => Navigator.of(context).pop(),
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
                          const Text(
                            'These details stay in this demo session only. '
                            'No notification is sent and the contact is not '
                            'given monitoring access.',
                            style: TextStyle(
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
                            onPressed: () => Navigator.of(context).pop(),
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
