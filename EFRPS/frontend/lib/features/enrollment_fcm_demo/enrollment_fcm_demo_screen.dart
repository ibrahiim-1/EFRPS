import 'package:flutter/material.dart';

import '../../core/accounts/account_session_state.dart';
import '../../core/push/proof_of_receipt_enrollment_controller.dart';

import 'enrollment_fcm_demo_controller.dart';
import 'enrollment_fcm_demo_identity.dart';
import 'enrollment_fcm_demo_scope.dart';

class EnrollmentFcmDemoScreen extends StatelessWidget {
  const EnrollmentFcmDemoScreen({required this.scope, super.key});

  final EnrollmentFcmDemoScope scope;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([
            scope.demo,
            scope.enrollment,
            scope.accountSession,
          ]),
          builder: (context, _) {
            final state = scope.enrollment.state;
            final ready =
                scope.accountSession.state is AccountSessionReady &&
                scope.accountSession.currentIdentity?.uid ==
                    kEnrollmentFcmDemoOwnerUid;
            final generation = state.registration?.bindingGeneration;
            final active = state.registration?.active;
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                Text(
                  kEnrollmentFcmDemoBanner,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                const Text(kEnrollmentFcmDemoEmulatorExplanation),
                const SizedBox(height: 12),
                Text(
                  ready
                      ? 'Test caretaker $kEnrollmentFcmDemoOwnerUid is injected. '
                            'It is not a production Auth login.'
                      : 'Test identity is not ready yet.',
                ),
                const SizedBox(height: 16),
                Text(
                  enrollmentFcmDemoOutcomeLabel(state),
                  key: const Key('enrollment-outcome'),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text('Phase: ${state.phase.name}'),
                Text('Request: ${state.enrollmentRequestId ?? '(none)'}'),
                Text('Generation: ${generation ?? '(none)'}'),
                Text('Active: ${active ?? '(none)'}'),
                if (state.lastError != null &&
                    state.lastError != kEnrollmentCleanupUncertainMessage)
                  Text('Last error: ${state.lastError}'),
                if (state.cleanupUncertain)
                  const Text(kEnrollmentCleanupUncertainMessage),
                const SizedBox(height: 12),
                Text(scope.demo.statusMessage),
                const SizedBox(height: 12),
                const Text(
                  'Restarting this app drops the in-memory challenge and the '
                  'initiating credential. It does not delete or recreate an '
                  'emulator registration that already committed. A later press '
                  'starts a new request and does not retry the previous proof. '
                  'FCM acceptance, a timeout, or an unmatched challenge is not '
                  'a registration.',
                ),
                const SizedBox(height: 20),
                FilledButton(
                  key: const Key('start-enrollment'),
                  onPressed: scope.demo.busy
                      ? null
                      : () {
                          scope.demo.startEnrollment();
                        },
                  child: const Text('Start enrollment'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const Key('sign-out-test-identity'),
                  onPressed: () {
                    scope.signOut();
                  },
                  child: const Text('Sign out test identity'),
                ),
              ],
              ),
            );
          },
        ),
      ),
    );
  }
}
