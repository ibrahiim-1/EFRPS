import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/auth/auth_models.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/theme/app_theme.dart';

/// Completes a confirmed missing `users/{uid}` profile for the current UID.
///
/// Patient/Caretaker only. Does not create Auth accounts or change roles on
/// existing profiles.
class ProfileCompletionScreen extends StatefulWidget {
  const ProfileCompletionScreen({super.key, required this.identity});

  final AuthenticatedIdentity identity;

  @override
  State<ProfileCompletionScreen> createState() =>
      _ProfileCompletionScreenState();
}

class _ProfileCompletionScreenState extends State<ProfileCompletionScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  AccountRole _role = AccountRole.patient;
  bool _submitting = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() => _submitting = true);
    final scope = AppSessionScope.of(context);
    try {
      await scope.registrationWorkflow.beginMissingProfileCompletion(
        identity: widget.identity,
        displayName: _nameController.text,
        role: _role,
      );
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 48,
                  maxWidth: AppTheme.formMaxWidth,
                ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Finish account setup',
                        style: TextStyle(
                          color: AppColors.navy,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Your sign-in account exists, but no account profile '
                        'was found. Complete Patient or Caretaker setup for '
                        'this account only. Existing profiles are never '
                        'overwritten.',
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: 16,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        widget.identity.email ?? widget.identity.uid,
                        style: const TextStyle(
                          color: AppColors.label,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 24),
                      const Text(
                        'I am registering as',
                        style: TextStyle(
                          color: AppColors.label,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Text('Patient'),
                              selected: _role == AccountRole.patient,
                              onSelected: (_) {
                                setState(() => _role = AccountRole.patient);
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ChoiceChip(
                              label: const Text('Caretaker'),
                              selected: _role == AccountRole.caretaker,
                              onSelected: (_) {
                                setState(() => _role = AccountRole.caretaker);
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Full name',
                          hintText: 'Enter your full name',
                        ),
                        validator: (value) {
                          if ((value?.trim() ?? '').isEmpty) {
                            return 'Full name is required.';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 28),
                      FilledButton(
                        onPressed: _submitting ? null : _submit,
                        child: _submitting
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Save account profile'),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: () => scope.signOut(),
                        child: const Text('Sign out'),
                      ),
                    ],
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
