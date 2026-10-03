import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_models.dart';
import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/accounts/account_session_state.dart';
import '../../../core/auth/auth_models.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/session/display_name_update_workflow_controller.dart';
import '../../../core/session/registration_workflow_controller.dart';
import '../../caretaker/presentation/caretaker_dashboard_screen.dart';
import '../../patient/presentation/patient_dashboard_screen.dart';
import 'login_screen.dart';
import 'profile_completion_screen.dart';
import 'session_status_screens.dart';

/// Drives application entry from [AccountSessionController].
///
/// A successful Auth `signIn` future alone never opens a dashboard — only
/// [AccountSessionReady] with Patient/Caretaker does.
class AccountSessionGate extends StatelessWidget {
  const AccountSessionGate({super.key});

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
          AccountSessionReady(:final identity, :final profile) => _readyHome(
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

  Widget _readyHome({
    required AuthenticatedIdentity identity,
    required AccountProfile profile,
  }) {
    return switch (profile.role) {
      AccountRole.patient => AuthenticatedPatientHome(
        identity: identity,
        profile: profile,
      ),
      AccountRole.caretaker => AuthenticatedCaretakerHome(
        identity: identity,
        profile: profile,
      ),
      AccountRole.hospital || AccountRole.admin => UnavailableWorkspaceScreen(
        identity: identity,
        profile: profile,
      ),
    };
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

class AuthenticatedPatientHome extends StatefulWidget {
  const AuthenticatedPatientHome({
    super.key,
    required this.identity,
    required this.profile,
  });

  final AuthenticatedIdentity identity;
  final AccountProfile profile;

  @override
  State<AuthenticatedPatientHome> createState() =>
      _AuthenticatedPatientHomeState();
}

class _AuthenticatedPatientHomeState extends State<AuthenticatedPatientHome> {
  DisplayNameUpdateWorkflowController? _workflow;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final workflow = AppSessionScope.of(context).displayNameUpdateWorkflow;
    if (!identical(_workflow, workflow)) {
      _workflow?.removeListener(_onDisplayNameWorkflowChanged);
      _workflow = workflow;
      _workflow?.addListener(_onDisplayNameWorkflowChanged);
    }
  }

  @override
  void dispose() {
    _workflow?.removeListener(_onDisplayNameWorkflowChanged);
    super.dispose();
  }

  void _onDisplayNameWorkflowChanged() {
    final workflow = _workflow;
    if (workflow == null || !mounted || !workflow.hasSuccessResult) {
      return;
    }
    // If a profile (or other) route is still open, that screen owns the result.
    final navigator = AppSessionScope.of(context).rootNavigatorKey.currentState;
    if (navigator != null && navigator.canPop()) {
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Profile saved.')));
    workflow.acknowledgeResult();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    return ListenableBuilder(
      listenable: scope.accountSession,
      builder: (context, _) {
        final state = scope.accountSession.state;
        // Never authorize dashboard actions from a previously confirmed
        // snapshot while the session is unverified or otherwise not Ready.
        if (state is! AccountSessionReady) {
          return const SessionBusyScreen(
            title: 'Connecting',
            message: 'Checking your account session…',
          );
        }
        return PatientDashboardScreen(
          isDevelopmentPreview: false,
          accountIdentity: state.identity,
          accountProfile: state.profile,
          onSignOut: () => scope.signOut(),
        );
      },
    );
  }
}

class AuthenticatedCaretakerHome extends StatefulWidget {
  const AuthenticatedCaretakerHome({
    super.key,
    required this.identity,
    required this.profile,
  });

  final AuthenticatedIdentity identity;
  final AccountProfile profile;

  @override
  State<AuthenticatedCaretakerHome> createState() =>
      _AuthenticatedCaretakerHomeState();
}

class _AuthenticatedCaretakerHomeState
    extends State<AuthenticatedCaretakerHome> {
  DisplayNameUpdateWorkflowController? _workflow;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final workflow = AppSessionScope.of(context).displayNameUpdateWorkflow;
    if (!identical(_workflow, workflow)) {
      _workflow?.removeListener(_onDisplayNameWorkflowChanged);
      _workflow = workflow;
      _workflow?.addListener(_onDisplayNameWorkflowChanged);
    }
  }

  @override
  void dispose() {
    _workflow?.removeListener(_onDisplayNameWorkflowChanged);
    super.dispose();
  }

  void _onDisplayNameWorkflowChanged() {
    final workflow = _workflow;
    if (workflow == null || !mounted || !workflow.hasSuccessResult) {
      return;
    }
    // If Edit profile (or another) route is still open, that screen owns
    // the result snackbar.
    final navigator = AppSessionScope.of(context).rootNavigatorKey.currentState;
    if (navigator != null && navigator.canPop()) {
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Profile saved.')));
    workflow.acknowledgeResult();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    return ListenableBuilder(
      listenable: scope.accountSession,
      builder: (context, _) {
        final state = scope.accountSession.state;
        if (state is! AccountSessionReady ||
            state.profile.role != AccountRole.caretaker) {
          return const SessionBusyScreen(
            title: 'Connecting',
            message: 'Checking your account session…',
          );
        }
        return CaretakerDashboardScreen(
          isDevelopmentPreview: false,
          accountIdentity: state.identity,
          accountProfile: state.profile,
          onSignOut: () => scope.signOut(),
        );
      },
    );
  }
}
