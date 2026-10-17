import 'package:flutter/material.dart';

import '../../core/accounts/account_profile_models.dart';
import '../../core/accounts/account_session_state.dart';
import '../../core/auth/auth_models.dart';
import '../../core/push/emergency_alert_push_controller.dart';
import '../../core/push/emergency_alert_push_state.dart';
import '../../core/push/push_registration_failure.dart';
import '../../core/session/app_session_scope.dart';
import '../../core/session/registration_workflow_controller.dart';
import '../auth/presentation/login_screen.dart';
import '../auth/presentation/profile_completion_screen.dart';
import '../auth/presentation/session_status_screens.dart';
import 'push_registration_android_demo_constants.dart';

/// Session gate for the registration-only Android demo (no notification UX).
class PushRegistrationAndroidDemoGate extends StatelessWidget {
  const PushRegistrationAndroidDemoGate({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        scope.accountSession,
        scope.registrationWorkflow,
      ]),
      builder: (context, _) {
        final workflow = scope.registrationWorkflow;
        if (workflow.isProvisioning) {
          return SessionBusyScreen(
            title: 'Setting up your account',
            message: workflow.phase == RegistrationWorkflowPhase.creatingAuth
                ? 'Creating your sign-in credentials…'
                : workflow.phase == RegistrationWorkflowPhase.creatingProfile
                ? 'Saving your account profile…'
                : 'Confirming your account with the server…',
          );
        }
        if (workflow.needsProfileRetry) {
          return ProfileSetupIncompleteScreen(workflow: workflow);
        }

        final state = scope.accountSession.state;
        return switch (state) {
          AccountSessionWaitingForAuth() ||
          AccountSessionProfileUnverified() => const SessionBusyScreen(
            title: 'Connecting',
            message: 'Checking your account session…',
          ),
          AccountSessionSignedOut() => const LoginScreen(),
          AccountSessionMissingProfile(:final identity) =>
            ProfileCompletionScreen(identity: identity),
          AccountSessionReady(:final identity, :final profile) =>
            PushRegistrationAndroidDemoHome(
              identity: identity,
              profile: profile,
            ),
          AccountSessionBlocked(:final identity, :final cause) =>
            SessionProblemScreen(
              title: 'Account profile unavailable',
              message: _describeCause(cause),
              identity: identity,
              onRetry: () => scope.accountSession.retryProfileObservation(),
            ),
          AccountSessionFailure(:final error, :final identity) =>
            SessionProblemScreen(
              title: 'Account connection problem',
              message: _describeCause(error),
              identity: identity,
              onRetry: identity == null
                  ? null
                  : () => scope.accountSession.retryProfileObservation(),
            ),
        };
      },
    );
  }

  String _describeCause(Object cause) {
    if (cause is AuthException) {
      return cause.message;
    }
    if (cause is AccountProfileException) {
      return cause.message;
    }
    return 'Something went wrong while loading your account. You can retry or '
        'sign out.';
  }
}

class PushRegistrationAndroidDemoHome extends StatelessWidget {
  const PushRegistrationAndroidDemoHome({
    super.key,
    required this.identity,
    required this.profile,
  });

  final AuthenticatedIdentity identity;
  final AccountProfile profile;

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    final push = scope.emergencyAlertPushController;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Push registration demo'),
        actions: [
          TextButton(
            onPressed: () => scope.signOut(),
            child: const Text('Sign out'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          MaterialBanner(
            content: const Text(kPushRegistrationAndroidDemoBanner),
            backgroundColor: const Color(0xFFFFF3CD),
            actions: const [SizedBox.shrink()],
          ),
          const SizedBox(height: 16),
          Text(
            'Server-confirmed Ready',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text('Email: ${profile.email}'),
          Text('Role: ${profile.role.name}'),
          Text('Status: ${profile.status.name}'),
          Text('UID length: ${identity.uid.length} (value not printed)'),
          const SizedBox(height: 20),
          Text(
            'Synthetic registration',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'Uses FirebaseAuth ID tokens through '
            'FirebaseAuthPushSession / SessionPushCredentialProvider and '
            'HttpPushRegistrationBackend. Token source is synthetic — '
            'not FCM. No notification permission UI and no delivery claims.',
          ),
          const SizedBox(height: 8),
          Text(
            'Installation id: $kPushRegistrationAndroidDemoInstallationId',
          ),
          const Text(
            'Synthetic token: (stable demo value — not shown in full)',
          ),
          const SizedBox(height: 16),
          if (push == null)
            const Text('Push controller missing — registration unavailable.')
          else
            ListenableBuilder(
              listenable: push,
              builder: (context, _) => _RegistrationStatusPanel(push: push),
            ),
        ],
      ),
    );
  }
}

class _RegistrationStatusPanel extends StatelessWidget {
  const _RegistrationStatusPanel({required this.push});

  final EmergencyAlertPushController push;

  @override
  Widget build(BuildContext context) {
    final state = push.state;
    final canRegister =
        state.phase == EmergencyAlertPushPhase.idle ||
        state.phase == EmergencyAlertPushPhase.failed ||
        state.phase == EmergencyAlertPushPhase.permissionDenied ||
        state.phase == EmergencyAlertPushPhase.backendUnavailable;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Phase: ${state.phase.name}'),
        if (state.installationId != null)
          Text('Bound installation: ${state.installationId}'),
        if (state.registration != null) ...[
          Text('registrationDocId: ${state.registration!.registrationDocId}'),
          Text('bindingGeneration: ${state.registration!.bindingGeneration}'),
          Text('active: ${state.registration!.active}'),
          Text('ownerUid length: ${state.registration!.ownerUid.length}'),
        ],
        if (state.lastError != null) ...[
          const SizedBox(height: 8),
          Text(
            'Last error: ${_sanitizeError(state.lastError!)}',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: canRegister
              ? () async {
                  await push.enableNotifications();
                }
              : null,
          child: Text(
            state.phase == EmergencyAlertPushPhase.enabling
                ? 'Registering…'
                : state.phase == EmergencyAlertPushPhase.registered
                ? 'Registered (synthetic)'
                : 'Register with synthetic token',
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Sign-out clears local registration state and attempts '
          'exact-generation backend deactivation (bounded). Already-accepted '
          'server writes are not recalled by a client timeout.',
          style: TextStyle(fontSize: 13, color: Colors.black54),
        ),
      ],
    );
  }

  String _sanitizeError(String raw) {
    // Controller may wrap PushRegistrationFailure; keep code-only surface.
    final match = RegExp(
      r'PushRegistrationFailure\(([a-zA-Z]+)\)',
    ).firstMatch(raw);
    if (match != null) {
      return 'PushRegistrationFailure(${match.group(1)})';
    }
    for (final code in PushRegistrationFailureCode.values) {
      if (raw.contains(code.name)) {
        return 'PushRegistrationFailure(${code.name})';
      }
    }
    if (raw.contains('Ready active Caretaker')) {
      return 'Ready active Caretaker required.';
    }
    if (raw.contains('backend is unavailable') ||
        raw.contains('Notifications cannot be enabled')) {
      return 'Registration backend unavailable.';
    }
    // Never echo potential token-like substrings.
    if (raw.length > 160) {
      return 'Registration failed (details omitted).';
    }
    return raw;
  }
}
