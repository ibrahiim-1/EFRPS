import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/accounts/account_session_state.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';
import 'package:efrps_mobile/core/links/authenticated_link_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_models.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_observation.dart';
import 'package:efrps_mobile/core/patient_records/records_access_controller.dart';
import 'package:efrps_mobile/core/session/app_session_scope.dart';
import 'package:efrps_mobile/core/session/link_workflow_controller.dart';
import 'package:efrps_mobile/features/patient/presentation/authenticated_incident_log_screen.dart';

import 'authenticated_records_widget_test.dart'
    show pumpSignedIn, seedActiveLink, seedProfile, useTallSurface;
import 'support/fake_account_profile_service.dart';
import 'support/fake_auth_service.dart';
import 'support/fake_caretaker_directory_service.dart';
import 'support/fake_caretaker_link_service.dart';
import 'support/fake_patient_record_service.dart';

void main() {
  group('1. server confirmation for populated lists', () {
    for (final role in [AccountRole.patient, AccountRole.caretaker]) {
      testWidgets('$role activity list hides populated cache-only first page', (
        tester,
      ) async {
        await useTallSurface(tester);
        final links = FakeCaretakerLinkService();
        if (role == AccountRole.caretaker) {
          seedActiveLink(links);
        }
        final records = FakePatientRecordService();
        records.emitWindows(
          'patient-1',
          PatientRecordListObservation(
            items: [fakeWindowSummary(patientId: 'patient-1', segmentCount: 2)],
            isFromCache: true,
            hasPendingWrites: false,
          ),
        );
        final harness = await pumpSignedIn(
          tester: tester,
          role: role,
          uid: role == AccountRole.patient ? 'patient-1' : 'caretaker-1',
          email: role == AccountRole.patient
              ? 'patient@example.com'
              : 'caretaker@example.com',
          links: links,
          records: records,
        );

        if (role == AccountRole.caretaker) {
          await tester.tap(find.text('Pat Patient'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Activity history'));
        await tester.pumpAndSettle();

        expect(find.textContaining('segments'), findsNothing);
        expect(find.textContaining('2026-03-15T10:00:00'), findsNothing);
        expect(find.byIcon(Icons.chevron_right), findsNothing);
        expect(
          find.textContaining('still confirming from the server'),
          findsOneWidget,
        );
        expect(harness.records.windowsWatchCount, greaterThan(0));
      });

      testWidgets('$role incident list hides populated cache-only first page', (
        tester,
      ) async {
        await useTallSurface(tester);
        final links = FakeCaretakerLinkService();
        if (role == AccountRole.caretaker) {
          seedActiveLink(links);
        }
        final records = FakePatientRecordService();
        records.emitFalls(
          'patient-1',
          PatientRecordListObservation(
            items: [
              fakeFall(
                patientId: 'patient-1',
                documentId: 'doc_cached',
                namespace: 'ns:1',
                startedAt: '2026-03-15T12:00:00',
              ),
            ],
            isFromCache: true,
            hasPendingWrites: false,
          ),
        );
        await pumpSignedIn(
          tester: tester,
          role: role,
          uid: role == AccountRole.patient ? 'patient-1' : 'caretaker-1',
          email: role == AccountRole.patient
              ? 'patient@example.com'
              : 'caretaker@example.com',
          links: links,
          records: records,
        );

        if (role == AccountRole.caretaker) {
          await tester.tap(find.text('Pat Patient'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Emergency Incident Log'));
        await tester.pumpAndSettle();

        expect(find.text('2026-03-15T12:00:00'), findsNothing);
        expect(find.text('View details'), findsNothing);
        expect(
          find.textContaining('still confirming from the server'),
          findsOneWidget,
        );
      });
    }

    testWidgets(
      'confirmed activity list hides content when observation becomes cache-only',
      (tester) async {
        await useTallSurface(tester);
        final records = FakePatientRecordService();
        final window = fakeWindowSummary(
          patientId: 'patient-1',
          segmentCount: 1,
        );
        records.emitWindows(
          'patient-1',
          PatientRecordListObservation(
            items: [window],
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );

        await pumpSignedIn(
          tester: tester,
          role: AccountRole.patient,
          uid: 'patient-1',
          email: 'patient@example.com',
          records: records,
        );
        await tester.tap(find.text('Activity history'));
        await tester.pumpAndSettle();
        expect(find.textContaining('1 segments'), findsOneWidget);

        records.emitWindows(
          'patient-1',
          PatientRecordListObservation(
            items: [window],
            isFromCache: true,
            hasPendingWrites: false,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('1 segments'), findsNothing);
        expect(find.byIcon(Icons.chevron_right), findsNothing);
        expect(
          find.textContaining('still confirming from the server'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'confirmed incident list hides content when observation becomes pending-write',
      (tester) async {
        await useTallSurface(tester);
        final records = FakePatientRecordService();
        final event = fakeFall(
          patientId: 'patient-1',
          documentId: 'doc_1',
          namespace: 'ns:1',
          startedAt: '2026-03-15T12:30:00',
        );
        records.emitFalls(
          'patient-1',
          PatientRecordListObservation(
            items: [event],
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );

        await pumpSignedIn(
          tester: tester,
          role: AccountRole.patient,
          uid: 'patient-1',
          email: 'patient@example.com',
          records: records,
        );
        await tester.tap(find.text('Emergency Incident Log'));
        await tester.pumpAndSettle();
        expect(find.text('2026-03-15T12:30:00'), findsOneWidget);

        records.emitFalls(
          'patient-1',
          PatientRecordListObservation(
            items: [event],
            isFromCache: false,
            hasPendingWrites: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2026-03-15T12:30:00'), findsNothing);
        expect(find.text('View details'), findsNothing);
        expect(
          find.textContaining('still confirming from the server'),
          findsOneWidget,
        );
      },
    );
  });

  group('2. selected-patient watch recovery after unverified session', () {
    test(
      'Ready recovery rebinds selected-patient watch without reselection',
      () async {
        final auth = FakeAuthService();
        final profiles = FakeAccountProfileService();
        final links = FakeCaretakerLinkService();
        final directory = FakeCaretakerDirectoryService();
        final authSession = AuthSessionController(authService: auth);
        final accountSession = AccountSessionController(
          authSession: authSession,
          profileService: profiles,
        );
        final linkWorkflow = LinkWorkflowController(
          accountSession: accountSession,
          linkService: links,
          directoryService: directory,
        );
        final recordsAccess = RecordsAccessController(
          accountSession: accountSession,
          linkWorkflow: linkWorkflow,
          linkService: links,
        );
        addTearDown(() async {
          recordsAccess.dispose();
          linkWorkflow.dispose();
          accountSession.dispose();
          authSession.dispose();
          await profiles.dispose();
          await auth.dispose();
        });

        const caretaker = AuthenticatedIdentity(
          uid: 'caretaker-1',
          email: 'caretaker@example.com',
          emailVerified: true,
        );
        profiles.profiles[caretaker.uid] = seedProfile(
          uid: caretaker.uid,
          email: caretaker.email!,
          role: AccountRole.caretaker,
          displayName: 'Care',
        );
        links.relationships['rel_1'] = const AuthenticatedRelationship(
          linkId: 'rel_1',
          patientId: 'patient-1',
          caretakerId: 'caretaker-1',
          sourceLinkRequestId: 'lr_1',
          status: RelationshipStatus.active,
          patientDisplayName: 'Pat Patient',
          caretakerDisplayName: 'Care',
        );
        links.states['patient-1'] = const PatientLinkState(
          patientId: 'patient-1',
          phase: PatientLinkPhase.linked,
          activeLinkId: 'rel_1',
          activeCaretakerId: 'caretaker-1',
        );

        auth.restoreIdentity(caretaker);
        await pumpEventQueue();
        recordsAccess.selectLinkedPatient(
          patientId: 'patient-1',
          patientDisplayName: 'Pat Patient',
        );
        await pumpEventQueue();
        expect(recordsAccess.isAuthorized, isTrue);
        final genAuthorized = recordsAccess.generation;
        expect(recordsAccess.selectedPatientId, 'patient-1');

        profiles.emitObservation(
          caretaker.uid,
          AccountProfileObservation.present(
            profile: profiles.profiles[caretaker.uid]!,
            isFromCache: true,
            hasPendingWrites: false,
          ),
        );
        await pumpEventQueue();
        expect(accountSession.state, isA<AccountSessionProfileUnverified>());
        expect(recordsAccess.isAuthorized, isFalse);
        expect(recordsAccess.selectedPatientId, 'patient-1');
        final genUnverified = recordsAccess.generation;
        expect(genUnverified, greaterThan(genAuthorized));

        // Restore Ready without clearing/reselecting the Patient.
        profiles.emitObservation(
          caretaker.uid,
          AccountProfileObservation.present(
            profile: profiles.profiles[caretaker.uid]!,
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );
        await pumpEventQueue();
        expect(accountSession.state, isA<AccountSessionReady>());

        // Fresh confirmations after recovery.
        links.emitRelationshipsNow(caretaker.uid);
        links.emitStateNow('patient-1');
        await pumpEventQueue();

        expect(recordsAccess.selectedPatientId, 'patient-1');
        expect(recordsAccess.isAuthorized, isTrue);
        expect(recordsAccess.generation, greaterThan(genUnverified));
      },
    );

    testWidgets(
      'open incident route recovers after same-UID unverified → Ready',
      (tester) async {
        await useTallSurface(tester);
        final links = FakeCaretakerLinkService();
        seedActiveLink(links);
        final records = FakePatientRecordService();
        records.emitFalls(
          'patient-1',
          PatientRecordListObservation(
            items: [
              fakeFall(
                patientId: 'patient-1',
                documentId: 'doc_1',
                namespace: 'ns:1',
                startedAt: '2026-03-15T13:00:00',
              ),
            ],
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );

        final harness = await pumpSignedIn(
          tester: tester,
          role: AccountRole.caretaker,
          uid: 'caretaker-1',
          email: 'caretaker@example.com',
          links: links,
          records: records,
        );

        await tester.tap(find.text('Pat Patient'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Emergency Incident Log'));
        await tester.pumpAndSettle();
        expect(find.text('2026-03-15T13:00:00'), findsOneWidget);

        harness.profiles.emitObservation(
          'caretaker-1',
          AccountProfileObservation.present(
            profile: harness.profiles.profiles['caretaker-1']!,
            isFromCache: true,
            hasPendingWrites: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('2026-03-15T13:00:00'), findsNothing);
        expect(find.textContaining('session is not ready'), findsWidgets);

        harness.profiles.emitObservation(
          'caretaker-1',
          AccountProfileObservation.present(
            profile: harness.profiles.profiles['caretaker-1']!,
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );
        links.emitRelationshipsNow('caretaker-1');
        links.emitStateNow('patient-1');
        await tester.pumpAndSettle();

        // Same open route + same selected Patient; no navigation/reselect.
        expect(find.byType(AuthenticatedIncidentLogScreen), findsOneWidget);
        expect(
          AppSessionScope.of(
            tester.element(find.byType(AuthenticatedIncidentLogScreen)),
          ).recordsAccess.selectedPatientId,
          'patient-1',
        );
        expect(find.text('2026-03-15T13:00:00'), findsOneWidget);
      },
    );
  });

  group('3. pagination refresh policy', () {
    testWidgets(
      'first-page refresh resets loaded range instead of losing displaced rows silently',
      (tester) async {
        await useTallSurface(tester);
        final records = FakePatientRecordService();
        final a = fakeFall(
          patientId: 'patient-1',
          documentId: 'A',
          namespace: 'ns:1',
          startedAt: '2026-03-15T10:04:00',
        );
        final b = fakeFall(
          patientId: 'patient-1',
          documentId: 'B',
          namespace: 'ns:1',
          startedAt: '2026-03-15T10:03:00',
        );
        final c = fakeFall(
          patientId: 'patient-1',
          documentId: 'C',
          namespace: 'ns:1',
          startedAt: '2026-03-15T10:02:00',
        );
        final d = fakeFall(
          patientId: 'patient-1',
          documentId: 'D',
          namespace: 'ns:1',
          startedAt: '2026-03-15T10:01:00',
        );
        final n = fakeFall(
          patientId: 'patient-1',
          documentId: 'N',
          namespace: 'ns:1',
          startedAt: '2026-03-15T10:05:00',
        );

        records.emitFalls(
          'patient-1',
          PatientRecordListObservation(
            items: [a, b],
            isFromCache: false,
            hasPendingWrites: false,
            nextCursor: const PatientRecordPageCursor(
              patientId: 'patient-1',
              scope: 'fallEvents',
              documentId: 'B',
              orderValue: '2026-03-15T10:03:00',
            ),
          ),
        );
        records.emitFalls(
          'patient-1',
          PatientRecordListObservation(
            items: [c, d],
            isFromCache: false,
            hasPendingWrites: false,
            nextCursor: const PatientRecordPageCursor(
              patientId: 'patient-1',
              scope: 'fallEvents',
              documentId: 'D',
              orderValue: '2026-03-15T10:01:00',
            ),
          ),
          afterDocumentId: 'B',
        );

        await pumpSignedIn(
          tester: tester,
          role: AccountRole.patient,
          uid: 'patient-1',
          email: 'patient@example.com',
          records: records,
        );
        await tester.tap(find.text('Emergency Incident Log'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Load more'));
        await tester.pumpAndSettle();

        expect(find.text('2026-03-15T10:04:00'), findsOneWidget); // A
        expect(find.text('2026-03-15T10:03:00'), findsOneWidget); // B
        expect(find.text('2026-03-15T10:02:00'), findsOneWidget); // C
        expect(find.text('2026-03-15T10:01:00'), findsOneWidget); // D

        // First page becomes [N,A]; refresh must not leave [N,A]+[C,D]
        // (disconnected) or silently drop B while keeping C/D.
        records.emitFalls(
          'patient-1',
          PatientRecordListObservation(
            items: [n, a],
            isFromCache: false,
            hasPendingWrites: false,
            nextCursor: const PatientRecordPageCursor(
              patientId: 'patient-1',
              scope: 'fallEvents',
              documentId: 'A',
              orderValue: '2026-03-15T10:04:00',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2026-03-15T10:05:00'), findsOneWidget); // N
        expect(find.text('2026-03-15T10:04:00'), findsOneWidget); // A
        // Reset policy: previously appended C/D are cleared until Load more.
        expect(find.text('2026-03-15T10:02:00'), findsNothing); // C
        expect(find.text('2026-03-15T10:01:00'), findsNothing); // D
        expect(find.text('2026-03-15T10:03:00'), findsNothing); // B
        expect(find.textContaining('Refreshing'), findsWidgets);
        expect(find.text('Load more'), findsOneWidget);

        // Subsequent pagination continues from the refreshed first-page cursor.
        records.emitFalls(
          'patient-1',
          PatientRecordListObservation(
            items: [b, c],
            isFromCache: false,
            hasPendingWrites: false,
          ),
          afterDocumentId: 'A',
        );
        await tester.tap(find.text('Load more'));
        await tester.pumpAndSettle();
        expect(find.text('2026-03-15T10:03:00'), findsOneWidget); // B
        expect(find.text('2026-03-15T10:02:00'), findsOneWidget); // C
        expect(find.text('2026-03-15T10:05:00'), findsOneWidget); // N still
        expect(records.fallCursorRequests, contains('A'));
      },
    );

    testWidgets('outstanding Load more is ignored after first-page refresh', (
      tester,
    ) async {
      await useTallSurface(tester);
      final records = FakePatientRecordService();
      final a = fakeFall(
        patientId: 'patient-1',
        documentId: 'A',
        namespace: 'ns:1',
        startedAt: '2026-03-15T10:04:00',
      );
      final b = fakeFall(
        patientId: 'patient-1',
        documentId: 'B',
        namespace: 'ns:1',
        startedAt: '2026-03-15T10:03:00',
      );
      final stale = fakeFall(
        patientId: 'patient-1',
        documentId: 'STALE',
        namespace: 'ns:1',
        startedAt: '2026-03-15T09:00:00',
      );
      final n = fakeFall(
        patientId: 'patient-1',
        documentId: 'N',
        namespace: 'ns:1',
        startedAt: '2026-03-15T10:05:00',
      );

      records.emitFalls(
        'patient-1',
        PatientRecordListObservation(
          items: [a, b],
          isFromCache: false,
          hasPendingWrites: false,
          nextCursor: const PatientRecordPageCursor(
            patientId: 'patient-1',
            scope: 'fallEvents',
            documentId: 'B',
            orderValue: '2026-03-15T10:03:00',
          ),
        ),
      );
      records.emitFallsSequence('patient-1', 'B', [
        PatientRecordListObservation(
          items: [stale],
          isFromCache: true,
          hasPendingWrites: false,
        ),
        PatientRecordListObservation(
          items: [stale],
          isFromCache: false,
          hasPendingWrites: false,
        ),
      ]);

      await pumpSignedIn(
        tester: tester,
        role: AccountRole.patient,
        uid: 'patient-1',
        email: 'patient@example.com',
        records: records,
      );
      await tester.tap(find.text('Emergency Incident Log'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load more'));
      await tester.pump(const Duration(milliseconds: 5));

      records.emitFalls(
        'patient-1',
        PatientRecordListObservation(
          items: [n, a],
          isFromCache: false,
          hasPendingWrites: false,
          nextCursor: const PatientRecordPageCursor(
            patientId: 'patient-1',
            scope: 'fallEvents',
            documentId: 'A',
            orderValue: '2026-03-15T10:04:00',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pumpAndSettle();

      expect(find.text('2026-03-15T09:00:00'), findsNothing); // stale ignored
      expect(find.text('2026-03-15T10:05:00'), findsOneWidget); // N
      expect(find.text('2026-03-15T10:04:00'), findsOneWidget); // A
    });

    testWidgets('activity windows first-page refresh resets appended pages', (
      tester,
    ) async {
      await useTallSurface(tester);
      final records = FakePatientRecordService();
      final w1 = fakeWindowSummary(patientId: 'patient-1', windowId: 'w1');
      final w2 = fakeWindowSummary(patientId: 'patient-1', windowId: 'w2');
      final w3 = fakeWindowSummary(patientId: 'patient-1', windowId: 'w3');
      final wN = fakeWindowSummary(patientId: 'patient-1', windowId: 'wN');

      records.emitWindows(
        'patient-1',
        PatientRecordListObservation(
          items: [w1, w2],
          isFromCache: false,
          hasPendingWrites: false,
          nextCursor: const PatientRecordPageCursor(
            patientId: 'patient-1',
            scope: 'activityWindows',
            documentId: 'w2',
            orderValue: '2026-03-15T10:00:00',
          ),
        ),
      );
      records.emitWindows(
        'patient-1',
        PatientRecordListObservation(
          items: [w3],
          isFromCache: false,
          hasPendingWrites: false,
        ),
        afterDocumentId: 'w2',
      );

      await pumpSignedIn(
        tester: tester,
        role: AccountRole.patient,
        uid: 'patient-1',
        email: 'patient@example.com',
        records: records,
      );
      await tester.tap(find.text('Activity history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.textContaining('w3'), findsNothing); // UI uses timestamps
      expect(find.text('Load more'), findsNothing);

      // Force timestamps distinct via interval text already same — count cards.
      expect(find.byIcon(Icons.chevron_right), findsNWidgets(3));

      records.emitWindows(
        'patient-1',
        PatientRecordListObservation(
          items: [wN, w1],
          isFromCache: false,
          hasPendingWrites: false,
          nextCursor: const PatientRecordPageCursor(
            patientId: 'patient-1',
            scope: 'activityWindows',
            documentId: 'w1',
            orderValue: '2026-03-15T10:00:00',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));
      expect(find.text('Load more'), findsOneWidget);
      expect(find.textContaining('Refreshing'), findsWidgets);
    });
  });
}
