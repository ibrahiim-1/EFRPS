import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_models.dart';
import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/auth/auth_models.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/session/registration_workflow_controller.dart';
import '../../../core/theme/app_theme.dart';

class SessionBusyScreen extends StatelessWidget {
  const SessionBusyScreen({
    super.key,
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppTheme.formMaxWidth),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(color: AppColors.teal),
                  const SizedBox(height: 24),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.navy,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 16,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SessionProblemScreen extends StatelessWidget {
  const SessionProblemScreen({
    super.key,
    required this.title,
    required this.message,
    this.identity,
    this.onRetry,
  });

  final String title;
  final String message;
  final AuthenticatedIdentity? identity;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppTheme.formMaxWidth),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'EFRPS',
                    style: TextStyle(
                      color: AppColors.teal,
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    title,
                    style: const TextStyle(
                      color: AppColors.navy,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 16,
                      height: 1.35,
                    ),
                  ),
                  if (identity?.email != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Signed in as ${identity!.email}',
                      style: const TextStyle(
                        color: AppColors.label,
                        fontSize: 15,
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (onRetry != null) ...[
                    FilledButton(
                      onPressed: onRetry,
                      child: const Text('Retry'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  OutlinedButton(
                    onPressed: () => scope.signOut(),
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class UnavailableWorkspaceScreen extends StatelessWidget {
  const UnavailableWorkspaceScreen({
    super.key,
    required this.identity,
    required this.profile,
  });

  final AuthenticatedIdentity identity;
  final AccountProfile profile;

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    final roleLabel = switch (profile.role) {
      AccountRole.hospital => 'Hospital',
      AccountRole.admin => 'Admin',
      AccountRole.patient => 'Patient',
      AccountRole.caretaker => 'Caretaker',
    };
    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppTheme.formMaxWidth),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'EFRPS',
                    style: TextStyle(
                      color: AppColors.teal,
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 28),
                  const Text(
                    'Workspace not available yet',
                    style: TextStyle(
                      color: AppColors.navy,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'This signed-in account has the $roleLabel role. '
                    'Authenticated Hospital and Admin workspaces are not '
                    'available in this release. The app will not open a '
                    'Patient dashboard for this account.',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 16,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    profile.email,
                    style: const TextStyle(
                      color: AppColors.label,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  OutlinedButton(
                    onPressed: () => scope.signOut(),
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ProfileSetupIncompleteScreen extends StatelessWidget {
  const ProfileSetupIncompleteScreen({super.key, required this.workflow});

  final RegistrationWorkflowController workflow;

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    final error = workflow.lastError;
    final detail = error is AccountProfileException
        ? error.message
        : error is AuthException
        ? error.message
        : 'Your sign-in account exists, but the account profile was not saved.';

    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppTheme.formMaxWidth),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Account setup incomplete',
                    style: TextStyle(
                      color: AppColors.navy,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    detail,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 16,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (workflow.pendingEmail != null)
                    Text(
                      'Account: ${workflow.pendingEmail}',
                      style: const TextStyle(color: AppColors.label),
                    ),
                  if (workflow.pendingDisplayName != null)
                    Text(
                      'Name: ${workflow.pendingDisplayName}',
                      style: const TextStyle(color: AppColors.label),
                    ),
                  if (workflow.pendingRole != null)
                    Text(
                      'Role: ${workflow.pendingRole!.name}',
                      style: const TextStyle(color: AppColors.label),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => workflow.retryProfileCreation(),
                    child: const Text('Retry profile setup'),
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
        ),
      ),
    );
  }
}
