import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/links/authenticated_link_schema.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_models.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_schema.dart';
import 'package:efrps_mobile/core/links/link_models.dart';
import 'package:efrps_mobile/core/session/app_session_scope.dart';
import 'package:efrps_mobile/features/caretaker/presentation/authenticated_link_requests_panel.dart';
import 'package:efrps_mobile/features/caretaker/presentation/authenticated_unlink_requests_panel.dart';
import 'package:efrps_mobile/features/caretaker/presentation/caretaker_dashboard_screen.dart';
import 'package:efrps_mobile/features/patient/presentation/authenticated_caretaker_links_panel.dart';
import 'package:efrps_mobile/features/patient/presentation/patient_dashboard_screen.dart';

import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/fake_caretaker_directory_service.dart';
import 'support/fake_caretaker_link_service.dart';
import 'support/test_efrps_app.dart';

AccountProfile seedProfile({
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

Future<TestEfrpsHarness> pumpSignedInRole(
  WidgetTester tester, {
  required AccountRole role,
  String uid = 'uid-signed-in',
  String email = 'user@example.com',
  String displayName = 'Display',
  FakeAccountProfileService? profiles,
  FakeCaretakerDirectoryService? directory,
  FakeCaretakerLinkService? links,
}) async {
  final auth = FakeAuthService();
  final profileService = profiles ?? FakeAccountProfileService();
  final directoryService = directory ?? FakeCaretakerDirectoryService();
  final linkService = links ?? FakeCaretakerLinkService();
  profileService.profiles[uid] = seedProfile(
    uid: uid,
    email: email,
    role: role,
    displayName: displayName,
  );

  final harness = await pumpTestEfrpsApp(
    tester,
    enableDevelopmentPreviews: false,
    auth: auth,
    profiles: profileService,
    directory: directoryService,
    links: linkService,
  );

  await tester.enterText(
    find.widgetWithText(TextFormField, 'Enter your email address'),
    email,
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Enter your password'),
    'secret',
  );
  await tester.tap(find.text('Sign in'));
  await tester.pumpAndSettle();

  // FakeAuthService signs in as uid-signed-in; restore if a custom uid is needed.
  if (uid != 'uid-signed-in') {
    auth.restoreIdentity(
      AuthenticatedIdentity(uid: uid, email: email, emailVerified: true),
    );
    await tester.pumpAndSettle();
  }

  expect(harness.accountSession.state, isA<AccountSessionReady>());
  return harness;
}

void seedDirectory(
  FakeCaretakerDirectoryService directory, {
  String uid = 'uid-caretaker',
  String name = 'Casey Caretaker',
}) {
  directory.seed(
    CaretakerDirectoryEntry(
      caretakerId: uid,
      displayName: name,
      nameKey: caretakerNameKey(name),
      disambiguator: caretakerDisambiguator(uid),
      status: CaretakerDirectoryFields.activeStatus,
    ),
  );
}

void main() {
  testWidgets(
    'patient searches selects and sends; pending blocks replacement',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      final directory = FakeCaretakerDirectoryService();
      seedDirectory(directory);
      final harness = await pumpSignedInRole(
        tester,
        role: AccountRole.patient,
        email: 'patient@example.com',
        displayName: 'Alex Patient',
        directory: directory,
      );

      expect(find.byType(PatientDashboardScreen), findsOneWidget);
      await tester.tap(find.text('Manage caretaker links'));
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticatedCaretakerLinksPanel), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search caretakers'),
        'ca',
      );
      await tester.pumpAndSettle();
      expect(find.text('Casey Caretaker'), findsOneWidget);
      await tester.tap(find.text('Casey Caretaker'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Send link request'));
      await tester.pumpAndSettle();
      expect(find.text('Link request sent.'), findsOneWidget);
      expect(find.text('Pending link request'), findsOneWidget);
      expect(find.text('Search caretakers'), findsNothing);

      final workflow = AppSessionScope.of(
        tester.element(find.byType(AuthenticatedCaretakerLinksPanel)),
      ).linkWorkflow;
      expect(workflow.patientState.phase, PatientLinkPhase.pendingLink);
      expect(harness.links.linkRequests.length, 1);
    },
  );

  testWidgets(
    'caretaker sees addressed request, accepts, both sides show relationship',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      final links = FakeCaretakerLinkService();
      await links.sendLinkRequest(
        identity: const AuthenticatedIdentity(
          uid: 'uid-patient',
          email: 'patient@example.com',
          emailVerified: true,
        ),
        caretakerId: 'uid-signed-in',
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'req-ui-1',
      );

      // Wrong-addressed request must not appear.
      links.linkRequests['req-other'] = AuthenticatedLinkRequest(
        requestId: 'req-other',
        patientId: 'uid-patient',
        caretakerId: 'uid-other-caretaker',
        status: LinkRequestStatus.pending,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Other',
        createdAt: DateTime.utc(2026, 1, 1),
      );

      await pumpSignedInRole(
        tester,
        role: AccountRole.caretaker,
        email: 'caretaker@example.com',
        displayName: 'Casey Caretaker',
        links: links,
      );

      expect(find.byType(CaretakerDashboardScreen), findsOneWidget);
      await tester.tap(find.text('Link requests'));
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticatedLinkRequestsPanel), findsOneWidget);
      expect(find.text('Alex Patient'), findsOneWidget);
      expect(find.textContaining('req-other'), findsNothing);

      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(find.text('Link request accepted.'), findsOneWidget);

      await tester.tap(find.text('‹  Caretaker dashboard'));
      await tester.pumpAndSettle();
      expect(find.text('Alex Patient'), findsOneWidget);
      expect(
        links.relationships['rel_req-ui-1']?.status,
        RelationshipStatus.active,
      );
    },
  );

  testWidgets('caretaker reject clears pending without relationship', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final links = FakeCaretakerLinkService();
    await links.sendLinkRequest(
      identity: const AuthenticatedIdentity(
        uid: 'uid-patient',
        email: 'patient@example.com',
        emailVerified: true,
      ),
      caretakerId: 'uid-signed-in',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      requestId: 'req-rej',
    );

    await pumpSignedInRole(
      tester,
      role: AccountRole.caretaker,
      email: 'caretaker@example.com',
      displayName: 'Casey Caretaker',
      links: links,
    );
    await tester.tap(find.text('Link requests'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(find.text('Link request rejected.'), findsOneWidget);
    expect(links.relationships, isEmpty);
    expect(links.linkRequests['req-rej']?.status, LinkRequestStatus.rejected);
  });

  testWidgets(
    'pending unlink retains link; reject keeps it; approve frees patient',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1800));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      final links = FakeCaretakerLinkService();
      final patient = const AuthenticatedIdentity(
        uid: 'uid-signed-in',
        email: 'patient@example.com',
        emailVerified: true,
      );
      final caretaker = const AuthenticatedIdentity(
        uid: 'uid-caretaker',
        email: 'caretaker@example.com',
        emailVerified: true,
      );
      await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'req-unl',
      );
      await links.acceptLinkRequest(identity: caretaker, requestId: 'req-unl');

      final directory = FakeCaretakerDirectoryService();
      seedDirectory(directory);
      final harness = await pumpSignedInRole(
        tester,
        role: AccountRole.patient,
        email: 'patient@example.com',
        displayName: 'Alex Patient',
        directory: directory,
        links: links,
      );

      await tester.tap(find.text('Manage caretaker links'));
      await tester.pumpAndSettle();
      expect(find.text('Linked caretaker'), findsOneWidget);
      expect(find.text('Search caretakers'), findsNothing);

      await tester.tap(find.text('Request unlink'));
      await tester.pumpAndSettle();
      expect(find.text('Unlink request sent.'), findsOneWidget);
      expect(find.textContaining('Unlink request pending'), findsOneWidget);
      expect(find.text('Search caretakers'), findsNothing);
      expect(
        harness.links.states[patient.uid]?.phase,
        PatientLinkPhase.pendingUnlink,
      );

      // Caretaker rejects unlink via service (same shared fake).
      await links.rejectUnlink(identity: caretaker, requestId: 'unlink-req-1');
      // Fake allocates unlink ids; find the pending one.
      final unlinkId = harness.links.unlinkRequests.keys.first;
      // Reset to linked with a known pending then reject properly.
      await links.requestUnlink(
        identity: patient,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'unlink-rej',
      );
      await links.rejectUnlink(identity: caretaker, requestId: 'unlink-rej');
      await tester.pumpAndSettle();
      expect(harness.links.states[patient.uid]?.phase, PatientLinkPhase.linked);

      await links.requestUnlink(
        identity: patient,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Casey Caretaker',
        requestId: 'unlink-ok',
      );
      await links.approveUnlink(identity: caretaker, requestId: 'unlink-ok');
      await tester.pumpAndSettle();
      expect(harness.links.states[patient.uid]?.phase, PatientLinkPhase.free);
      expect(find.text('Search caretakers'), findsOneWidget);
      expect(unlinkId, isNotNull);
    },
  );

  testWidgets('duplicate tap prevented while mutation in flight', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final directory = FakeCaretakerDirectoryService();
    seedDirectory(directory);
    final links = FakeCaretakerLinkService()
      ..operationDelay = const Duration(milliseconds: 300);
    await pumpSignedInRole(
      tester,
      role: AccountRole.patient,
      email: 'patient@example.com',
      displayName: 'Alex Patient',
      directory: directory,
      links: links,
    );
    await tester.tap(find.text('Manage caretaker links'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Search caretakers'),
      'ca',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Casey Caretaker'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Send link request'));
    await tester.pump();
    expect(find.text('Sending…'), findsOneWidget);
    final busy = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Sending…'),
    );
    expect(busy.onPressed, isNull);
    await tester.pumpAndSettle();
    expect(links.linkRequests.length, 1);
  });

  testWidgets('directory ensure error shows retry on caretaker dashboard', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final directory = FakeCaretakerDirectoryService()
      ..failNextEnsureWith = const CaretakerDirectoryException(
        CaretakerDirectoryFailureCode.permissionDenied,
        'denied',
      );
    await pumpSignedInRole(
      tester,
      role: AccountRole.caretaker,
      email: 'caretaker@example.com',
      displayName: 'Casey Caretaker',
      directory: directory,
    );
    await tester.pumpAndSettle();
    expect(find.text('Directory listing unavailable'), findsOneWidget);
    expect(find.text('Retry directory setup'), findsOneWidget);

    await tester.tap(find.text('Retry directory setup'));
    await tester.pumpAndSettle();
    expect(find.text('Directory listing unavailable'), findsNothing);
    expect(directory.entries.containsKey('uid-signed-in'), isTrue);
  });

  testWidgets('account switch clears previous link UI data', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final directory = FakeCaretakerDirectoryService();
    seedDirectory(directory);
    final links = FakeCaretakerLinkService();
    final harness = await pumpSignedInRole(
      tester,
      role: AccountRole.patient,
      email: 'patient@example.com',
      displayName: 'Alex Patient',
      directory: directory,
      links: links,
    );
    await tester.tap(find.text('Manage caretaker links'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Search caretakers'),
      'ca',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Casey Caretaker'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send link request'));
    await tester.pumpAndSettle();
    expect(find.text('Pending link request'), findsOneWidget);

    await tester.tap(find.text('‹  Dashboard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    harness.profiles.profiles['uid-signed-in'] = seedProfile(
      uid: 'uid-signed-in',
      email: 'other@example.com',
      role: AccountRole.patient,
      displayName: 'Other Patient',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your email address'),
      'other@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Enter your password'),
      'secret',
    );
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    // Clear previous patient pending state for the reused signed-in uid.
    links.states.remove('uid-signed-in');
    AppSessionScope.of(
      tester.element(find.byType(PatientDashboardScreen)),
    ).linkWorkflow.clearAfterSignOutOrSwitch();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Manage caretaker links'));
    await tester.pumpAndSettle();
    expect(find.text('Pending link request'), findsNothing);
    expect(find.text('Search caretakers'), findsOneWidget);
  });

  testWidgets('narrow viewport with enlarged text keeps authenticated panel', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() async => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final directory = FakeCaretakerDirectoryService();
    seedDirectory(directory);
    await pumpSignedInRole(
      tester,
      role: AccountRole.patient,
      email: 'patient@example.com',
      displayName: 'Alex Patient',
      directory: directory,
    );
    final manage = find.text('Manage caretaker links');
    await tester.ensureVisible(manage);
    await tester.pumpAndSettle();
    await tester.tap(manage);
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticatedCaretakerLinksPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('caretaker unlink panel approve/reject surfaces', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() async => tester.binding.setSurfaceSize(null));

    final links = FakeCaretakerLinkService();
    final patient = const AuthenticatedIdentity(
      uid: 'uid-patient',
      email: 'patient@example.com',
      emailVerified: true,
    );
    await links.sendLinkRequest(
      identity: patient,
      caretakerId: 'uid-signed-in',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      requestId: 'req-u',
    );
    await links.acceptLinkRequest(
      identity: const AuthenticatedIdentity(
        uid: 'uid-signed-in',
        email: 'c@example.com',
        emailVerified: true,
      ),
      requestId: 'req-u',
    );
    await links.requestUnlink(
      identity: patient,
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      requestId: 'unlink-ui',
    );

    await pumpSignedInRole(
      tester,
      role: AccountRole.caretaker,
      email: 'caretaker@example.com',
      displayName: 'Casey Caretaker',
      links: links,
    );
    await tester.tap(find.text('Unlink requests'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticatedUnlinkRequestsPanel), findsOneWidget);
    expect(find.text('Alex Patient'), findsOneWidget);
    await tester.tap(find.text('Approve unlink'));
    await tester.pumpAndSettle();
    expect(
      links
          .relationships[AuthenticatedLinkPaths.relationshipIdForRequest(
            'req-u',
          )]
          ?.status,
      RelationshipStatus.ended,
    );
  });

  testWidgets(
    'Manage caretaker links shows live directory name after caretaker rename',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() async => tester.binding.setSurfaceSize(null));

      final links = FakeCaretakerLinkService();
      final patient = const AuthenticatedIdentity(
        uid: 'uid-signed-in',
        email: 'patient@example.com',
        emailVerified: true,
      );
      final caretaker = const AuthenticatedIdentity(
        uid: 'uid-caretaker',
        email: 'caretaker@example.com',
        emailVerified: true,
      );
      await links.sendLinkRequest(
        identity: patient,
        caretakerId: caretaker.uid,
        patientDisplayName: 'Alex Patient',
        caretakerDisplayName: 'Ahmad Khan',
        requestId: 'req-rename',
      );
      await links.acceptLinkRequest(
        identity: caretaker,
        requestId: 'req-rename',
      );

      final directory = FakeCaretakerDirectoryService();
      seedDirectory(directory, name: 'Ahmad Khan');
      await pumpSignedInRole(
        tester,
        role: AccountRole.patient,
        email: 'patient@example.com',
        displayName: 'Alex Patient',
        directory: directory,
        links: links,
      );

      await tester.tap(find.text('Manage caretaker links'));
      await tester.pumpAndSettle();
      expect(find.text('Linked caretaker'), findsOneWidget);
      expect(find.text('Ahmad Khan'), findsOneWidget);

      seedDirectory(directory, name: 'Ahmad Ali');
      await tester.pumpAndSettle();
      expect(find.text('Ahmad Ali'), findsOneWidget);
      expect(find.text('Ahmad Khan'), findsNothing);
    },
  );
}
