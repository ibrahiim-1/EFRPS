import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_models.dart';
import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/accounts/account_session_state.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/session/display_name_update_workflow_controller.dart';
import '../../../core/theme/app_theme.dart';

/// Authenticated Caretaker account profile editor (display name only).
///
/// Reuses [DisplayNameUpdateWorkflowController] and the atomic
/// profile + directory update in [AccountProfileService.updateDisplayName].
/// No emergency-contact controls.
class CaretakerProfileScreen extends StatefulWidget {
  const CaretakerProfileScreen({super.key});

  @override
  State<CaretakerProfileScreen> createState() => _CaretakerProfileScreenState();
}

class _CaretakerProfileScreenState extends State<CaretakerProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late String _savedName;
  late String _accountEmail;
  bool _saving = false;
  bool _controllersReady = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controllersReady) {
      return;
    }
    final scope = AppSessionScope.of(context);
    final state = scope.accountSession.state;
    if (state is! AccountSessionReady ||
        state.profile.role != AccountRole.caretaker) {
      return;
    }
    _nameController = TextEditingController(text: state.profile.displayName);
    _savedName = state.profile.displayName;
    _accountEmail = state.profile.email;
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

    final scope = AppSessionScope.of(context);
    final state = scope.accountSession.state;
    if (state is! AccountSessionReady ||
        state.profile.role != AccountRole.caretaker ||
        state.profile.status != AccountStatus.active) {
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
        ready.profile.role == AccountRole.caretaker &&
        ready.profile.status == AccountStatus.active &&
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

    _showMessage(_describeError(workflow.lastError));
    workflow.acknowledgeResult();
  }

  String _describeError(Object? error) {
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

  @override
  Widget build(BuildContext context) {
    if (!_controllersReady) {
      return const Scaffold(
        backgroundColor: AppColors.white,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final scope = AppSessionScope.of(context);
    return ListenableBuilder(
      listenable: scope.accountSession,
      builder: (context, _) {
        final state = scope.accountSession.state;
        if (state is! AccountSessionReady ||
            state.profile.role != AccountRole.caretaker) {
          return const Scaffold(
            backgroundColor: AppColors.white,
            body: Center(child: CircularProgressIndicator()),
          );
        }

        return Scaffold(
          backgroundColor: AppColors.white,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 24,
                  ),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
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
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Text('‹  Dashboard'),
                                ),
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Edit profile',
                                style: TextStyle(
                                  color: AppColors.navy,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Update your permitted caretaker profile '
                                'details. Your directory listing name stays in '
                                'sync when you save.',
                                style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 15,
                                  height: 1.4,
                                ),
                              ),
                              const SizedBox(height: 16),
                              const _NoticeBanner(
                                text:
                                    'Signed-in caretaker account. Full name is '
                                    'stored on your EFRPS account document and '
                                    'mirrored to the caretaker directory for '
                                    'patient search. Email cannot be changed '
                                    'here.',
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
                                child: Text(
                                  _saving ? 'Saving…' : 'Save profile',
                                ),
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
      },
    );
  }
}

class _ReadOnlyField extends StatelessWidget {
  const _ReadOnlyField({required this.value});

  final String value;

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: const InputDecoration(),
      child: Text(
        value,
        style: const TextStyle(
          color: AppColors.navy,
          fontSize: 16,
          height: 1.35,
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
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.muted,
          fontSize: 14,
          height: 1.35,
        ),
      ),
    );
  }
}
