import 'package:flutter/material.dart';

import '../../core/accounts/account_profile_schema.dart';
import '../../core/accounts/account_session_state.dart';
import '../../core/push/proof_of_receipt_enrollment_controller.dart';
import '../../core/theme/app_theme.dart';
import '../auth/presentation/login_screen.dart';
import '../caretaker/presentation/authenticated_enrollment_panel.dart';
import 'authenticated_enrollment_demo_config.dart';
import 'authenticated_enrollment_demo_scope.dart';
import 'authenticated_emergency_panel.dart';
import 'authenticated_device_cleanup_panel.dart';
import 'caretaker_emergency_dashboard.dart';
import 'presentation_profile_page.dart';

/// A controlled shell: existing login form and enrollment, no write workflows.
/// The owner disposes [scope]; this widget only borrows it.
class AuthenticatedEnrollmentDemoApp extends StatefulWidget {
  const AuthenticatedEnrollmentDemoApp({
    required this.scope,
    this.embedded = false,
    this.dashboard = false,
    this.linkedPatients,
    this.onCreateAccount,
    super.key,
  });
  final AuthenticatedEnrollmentDemoScope scope;
  final bool embedded;
  final bool dashboard;
  final Widget? linkedPatients;
  final VoidCallback? onCreateAccount;

  @override
  State<AuthenticatedEnrollmentDemoApp> createState() =>
      _AuthenticatedEnrollmentDemoAppState();
}

class _AuthenticatedEnrollmentDemoAppState
    extends State<AuthenticatedEnrollmentDemoApp>
    with WidgetsBindingObserver {
  AuthenticatedEnrollmentDemoScope get scope => widget.scope;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The presentation shell owns lifecycle handling for its shared scope.
    if (widget.embedded) return;
    scope.emergency?.setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final home = ListenableBuilder(
      listenable: Listenable.merge([
        scope.authSession,
        scope.accountSession,
        scope.enrollment,
        if (scope.emergency != null) scope.emergency!,
      ]),
      builder: (context, _) {
        final state = scope.accountSession.state;
        final header = _Diagnostics(scope: scope);
        if (state is AccountSessionSignedOut) {
          return LoginScreen(
            authSession: scope.authSession,
            allowAccountActions: false,
            allowPasswordReset: scope.auth.allowPasswordReset,
            onCreateAccount: widget.onCreateAccount,
            header: widget.dashboard ? const Text('Caretaker sign-in') : header,
          );
        }
        final ready =
            state is AccountSessionReady &&
            state.profile.role == AccountRole.caretaker;
        final message = switch (state) {
          AccountSessionMissingProfile() =>
            'This existing account has no live profile. No profile will be created here.',
          AccountSessionReady() when !ready =>
            'An existing active caretaker account is required. No role will be changed here.',
          AccountSessionBlocked() =>
            'The live account profile cannot be used for enrollment.',
          AccountSessionFailure() => 'The account could not be checked.',
          _ => 'Checking the real account and live profile…',
        };
        return Scaffold(
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.dashboard && ready) ...[
                    Text(
                      'Caretaker dashboard',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    Text(
                      state.profile.displayName,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (scope.profiles.allowDisplayNameUpdates)
                      TextButton(
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => PresentationProfilePage(
                              accountSession: scope.accountSession,
                              profiles: scope.profiles,
                              account: state,
                            ),
                          ),
                        ),
                        child: const Text('Edit profile'),
                      ),
                    const SizedBox(height: 12),
                    if (scope.emergency != null)
                      CaretakerEmergencyDashboard(
                        controller: scope.emergency!,
                        linkedPatients: widget.linkedPatients,
                      ),
                    ExpansionTile(
                      key: ValueKey(
                        'caretaker-notification-settings-${scope.authSession.currentIdentity?.uid}',
                      ),
                      title: const Text('Notification settings'),
                      subtitle: Text(
                        scope.enrollment.isRegistered
                            ? 'Device registered'
                            : 'Local registration unavailable',
                      ),
                      children: [
                        AuthenticatedEnrollmentPanel(
                          controller: scope.enrollment,
                        ),
                        if (scope.cleanup != null)
                          AuthenticatedDeviceCleanupPanel(
                            controller: scope.cleanup!,
                          ),
                        ExpansionTile(
                          title: const Text('Account and notification details'),
                          children: [header],
                        ),
                      ],
                    ),
                  ] else ...[
                    header,
                    const SizedBox(height: 24),
                    if (ready)
                      AuthenticatedEnrollmentPanel(controller: scope.enrollment)
                    else
                      Text(message),
                    if (ready && scope.emergency != null)
                      AuthenticatedEmergencyPanel(controller: scope.emergency!),
                    if (scope.cleanup != null &&
                        scope.authSession.currentIdentity != null)
                      AuthenticatedDeviceCleanupPanel(
                        controller: scope.cleanup!,
                      ),
                  ],
                  if (!ready && scope.authSession.currentIdentity != null)
                    TextButton(
                      onPressed: scope.accountSession.retryProfileObservation,
                      child: const Text('Retry live profile check'),
                    ),
                  if (scope.authSession.currentIdentity != null ||
                      state is AccountSessionFailure)
                    OutlinedButton(
                      key: const Key('auth-enrollment-sign-out'),
                      onPressed: () async {
                        try {
                          await scope.authSession.signOut();
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Sign-out did not complete. Please try again.',
                                ),
                              ),
                            );
                          }
                        }
                      },
                      child: const Text('Sign out'),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    return widget.embedded
        ? home
        : MaterialApp(
            title: 'Authenticated enrollment test',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            home: home,
          );
  }
}

class _Diagnostics extends StatelessWidget {
  const _Diagnostics({required this.scope});
  final AuthenticatedEnrollmentDemoScope scope;

  @override
  Widget build(BuildContext context) {
    final state = scope.enrollment.state;
    final account = scope.accountSession.state;
    final ready =
        account is AccountSessionReady &&
        account.profile.role == AccountRole.caretaker;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          scope.config.emergencyDemo
              ? kAuthenticatedEmergencyDemoBanner
              : kAuthenticatedEnrollmentDemoBanner,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        Text(
          scope.config.emergencyDemo
              ? kAuthenticatedEmergencyDemoSources
              : kAuthenticatedEnrollmentDemoSources,
        ),
        const SizedBox(height: 12),
        Text(
          'Local enrollment: ${scope.enrollment.isRegistered ? 'Registered' : 'Not registered'}',
        ),
        SelectableText(
          'Signed-in UID: ${scope.authSession.currentIdentity?.uid ?? '(signed out)'}',
        ),
        SelectableText('Request: ${state.enrollmentRequestId ?? '(none)'}'),
        Text(
          'Generation: ${state.registration?.bindingGeneration ?? '(none)'}',
        ),
        Text('Active: ${state.registration?.active ?? '(none)'}'),
        if (state.lastError != null &&
            state.lastError != kEnrollmentCleanupUncertainMessage)
          Text('Last error: ${state.lastError}'),
        if (!ready && state.cleanupUncertain)
          const Text(kEnrollmentCleanupUncertainMessage),
        const SizedBox(height: 12),
        const Text(
          'Keep this app open during enrollment. Restarting drops local '
          'confirmation state and does not prove the emulator binding is inactive.',
        ),
      ],
    );
  }
}
