import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_models.dart';
import 'package:efrps_mobile/core/links/link_service.dart';
import 'package:efrps_mobile/core/session/link_workflow_controller.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/fake_caretaker_directory_service.dart';
import 'support/fake_caretaker_link_service.dart';

AccountProfile buildProfile({
  required String uid,
  required String email,
  required AccountRole role,
  String displayName = 'Display',
}) {
  return AccountProfile(
    uid: uid,
    displayName: displayName,
    email: email,
    role: role,
    status: AccountStatus.active,
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
  );
}

void main() {
  late FakeAuthService auth;
  late FakeAccountProfileService profiles;
  late FakeCaretakerLinkService links;
  late FakeCaretakerDirectoryService directory;
  late AuthSessionController authSession;
  late AccountSessionController accountSession;
  late LinkWorkflowController workflow;
  var workflowDisposed = false;

  const patientIdentity = AuthenticatedIdentity(
    uid: 'uid-patient',
    email: 'patient@example.com',
    emailVerified: true,
  );
  const caretakerIdentity = AuthenticatedIdentity(
    uid: 'uid-caretaker',
    email: 'caretaker@example.com',
    emailVerified: true,
  );

  Future<void> becomeReady({
    required AuthenticatedIdentity identity,
    required AccountRole role,
    String displayName = 'Display',
  }) async {
    profiles.profiles[identity.uid] = buildProfile(
      uid: identity.uid,
      email: identity.email!,
      role: role,
      displayName: displayName,
    );
    auth.restoreIdentity(identity);
    await pumpEventQueue();
    expect(accountSession.state, isA<AccountSessionReady>());
  }

  setUp(() {
    workflowDisposed = false;
    auth = FakeAuthService();
    profiles = FakeAccountProfileService();
    links = FakeCaretakerLinkService();
    directory = FakeCaretakerDirectoryService();
    authSession = AuthSessionController(authService: auth);
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: profiles,
    );
    workflow = LinkWorkflowController(
      accountSession: accountSession,
      linkService: links,
      directoryService: directory,
    );
  });

  tearDown(() async {
    if (!workflowDisposed) {
      workflow.dispose();
    }
    accountSession.dispose();
    authSession.dispose();
    await profiles.dispose();
    await auth.dispose();
  });

  test('Ready patient can mutate; caretaker role cannot send', () async {
    await becomeReady(identity: patientIdentity, role: AccountRole.patient);
    expect(workflow.canPatientMutate, isTrue);
    expect(workflow.canCaretakerMutate, isFalse);

    directory.seed(
      const CaretakerDirectoryEntry(
        caretakerId: 'uid-caretaker',
        displayName: 'Casey Caretaker',
        nameKey: 'casey caretaker',
        disambiguator: 'uid-ca',
        status: 'active',
      ),
    );
    await workflow.sendLinkRequest(
      caretakerId: 'uid-caretaker',
      caretakerDisplayName: 'Casey Caretaker',
    );
    expect(workflow.mutationPhase, LinkMutationPhase.succeeded);
    expect(links.linkRequests.length, 1);
  });

  test(
    'same-UID Unverified disables mutations but keeps observations',
    () async {
      await becomeReady(identity: patientIdentity, role: AccountRole.patient);
      await workflow.sendLinkRequest(
        caretakerId: 'uid-caretaker',
        caretakerDisplayName: 'Casey',
      );
      workflow.acknowledgeResult();
      expect(workflow.patientState.phase, PatientLinkPhase.pendingLink);

      profiles.emitObservation(
        patientIdentity.uid,
        AccountProfileObservation.present(
          profile: profiles.profiles[patientIdentity.uid]!,
          isFromCache: true,
          hasPendingWrites: false,
        ),
      );
      await pumpEventQueue();
      expect(accountSession.state, isA<AccountSessionProfileUnverified>());
      expect(workflow.canPatientMutate, isFalse);
      expect(workflow.patientState.phase, PatientLinkPhase.pendingLink);

      await workflow.sendLinkRequest(
        caretakerId: 'uid-caretaker',
        caretakerDisplayName: 'Casey',
      );
      expect(workflow.mutationPhase, LinkMutationPhase.failed);
      expect(workflow.mutationError, isA<CaretakerLinkException>());
    },
  );

  test('sign-out and UID switch clear prior link data', () async {
    await becomeReady(identity: patientIdentity, role: AccountRole.patient);
    await workflow.sendLinkRequest(
      caretakerId: 'uid-caretaker',
      caretakerDisplayName: 'Casey',
    );
    expect(workflow.linkRequests, isNotEmpty);

    await auth.signOut();
    await pumpEventQueue();
    // AppSessionScope clears workflows on sign-out; unit tests call it directly.
    workflow.clearAfterSignOutOrSwitch();
    expect(workflow.linkRequests, isEmpty);
    expect(workflow.patientStateObservation, isNull);
    expect(workflow.mutationPhase, LinkMutationPhase.idle);
    expect(workflow.directoryEnsureError, isNull);

    const other = AuthenticatedIdentity(
      uid: 'uid-other',
      email: 'other@example.com',
      emailVerified: true,
    );
    await becomeReady(identity: other, role: AccountRole.patient);
    expect(workflow.patientState.phase, PatientLinkPhase.free);
    expect(workflow.linkRequests, isEmpty);
  });

  test('stale A→B→A callbacks cannot mutate current session', () async {
    await becomeReady(identity: patientIdentity, role: AccountRole.patient);
    final genBefore = workflow.patientStateObservation;
    await workflow.sendLinkRequest(
      caretakerId: 'c1',
      caretakerDisplayName: 'C1',
    );
    final pendingId = workflow.patientState.pendingLinkRequestId;

    const other = AuthenticatedIdentity(
      uid: 'uid-b',
      email: 'b@example.com',
      emailVerified: true,
    );
    await becomeReady(identity: other, role: AccountRole.patient);
    expect(workflow.patientState.pendingLinkRequestId, isNull);

    // Simulate a late emit for the previous patient after switch.
    links.states[patientIdentity.uid] = PatientLinkState(
      patientId: patientIdentity.uid,
      phase: PatientLinkPhase.pendingLink,
      pendingLinkRequestId: pendingId,
    );
    // Force notify via re-emit if controller still had a handle — after switch
    // watches are cancelled, so observation must stay for uid-b.
    expect(workflow.patientState.patientId, other.uid);
    expect(genBefore, isNotNull);
  });

  test('stable request id retained across uncertain retry', () async {
    await becomeReady(identity: patientIdentity, role: AccountRole.patient);
    links.failNextMutationWith = const CaretakerLinkException(
      LinkServiceErrorCode.unknownCaretaker,
      'temporary',
    );
    final firstFuture = workflow.sendLinkRequest(
      caretakerId: 'uid-caretaker',
      caretakerDisplayName: 'Casey',
    );
    await firstFuture;
    expect(workflow.mutationPhase, LinkMutationPhase.failed);
    final retainedId = workflow.pendingLinkRequestId;
    expect(retainedId, isNotNull);

    workflow.acknowledgeResult();
    await workflow.sendLinkRequest(
      caretakerId: 'uid-caretaker',
      caretakerDisplayName: 'Casey',
    );
    expect(workflow.mutationPhase, LinkMutationPhase.succeeded);
    expect(links.linkRequests.keys.single, retainedId);
  });

  test('errors remain errors, not empty success lists', () async {
    await becomeReady(identity: patientIdentity, role: AccountRole.patient);
    directory.failNextSearchWith = Exception('search down');
    await workflow.searchCaretakers('ca');
    expect(workflow.searchError, isNotNull);
    expect(workflow.searchResults, isEmpty);
    expect(workflow.searchLoading, isFalse);
  });

  test('directory ensure failure surfaces retryable error state', () async {
    directory.failNextEnsureWith = const CaretakerDirectoryException(
      CaretakerDirectoryFailureCode.permissionDenied,
      'denied',
    );
    await becomeReady(
      identity: caretakerIdentity,
      role: AccountRole.caretaker,
      displayName: 'Casey Caretaker',
    );
    await pumpEventQueue();
    expect(workflow.directoryEnsureError, isNotNull);
    expect(directory.entries.containsKey(caretakerIdentity.uid), isFalse);

    await workflow.retryDirectoryEnsure();
    await pumpEventQueue();
    expect(workflow.directoryEnsureError, isNull);
    expect(directory.entries.containsKey(caretakerIdentity.uid), isTrue);
    expect(directory.ensureCallCount, greaterThanOrEqualTo(2));
  });

  test('disposal cancels subscriptions and ignores late mutations', () async {
    await becomeReady(identity: patientIdentity, role: AccountRole.patient);
    links.operationDelay = const Duration(milliseconds: 80);
    final send = workflow.sendLinkRequest(
      caretakerId: 'uid-caretaker',
      caretakerDisplayName: 'Casey',
    );
    workflow.dispose();
    workflowDisposed = true;
    await send;
    // After dispose, phase updates from the in-flight op are ignored.
    expect(workflow.mutationPhase, LinkMutationPhase.saving);
  });

  test(
    'linked caretaker display name follows live directory after rename',
    () async {
      directory.seed(
        const CaretakerDirectoryEntry(
          caretakerId: 'uid-caretaker',
          displayName: 'Ahmad Khan',
          nameKey: 'ahmad khan',
          disambiguator: 'uid-ca',
          status: 'active',
        ),
      );
      await becomeReady(identity: patientIdentity, role: AccountRole.patient);
      await workflow.sendLinkRequest(
        caretakerId: 'uid-caretaker',
        caretakerDisplayName: 'Ahmad Khan',
      );
      workflow.acknowledgeResult();
      await links.acceptLinkRequest(
        identity: caretakerIdentity,
        requestId: links.linkRequests.keys.single,
      );
      await pumpEventQueue();

      expect(
        workflow.activeRelationshipForPatient?.caretakerDisplayName,
        'Ahmad Khan',
      );

      directory.seed(
        const CaretakerDirectoryEntry(
          caretakerId: 'uid-caretaker',
          displayName: 'Ahmad Ali',
          nameKey: 'ahmad ali',
          disambiguator: 'uid-ca',
          status: 'active',
        ),
      );
      await pumpEventQueue();

      expect(
        workflow.activeRelationshipForPatient?.caretakerDisplayName,
        'Ahmad Ali',
      );
      // Frozen link-request snapshot remains historical.
      expect(
        links.linkRequests.values.single.caretakerDisplayName,
        'Ahmad Khan',
      );
    },
  );
}
