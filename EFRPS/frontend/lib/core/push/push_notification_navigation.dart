import 'dart:async';

import 'package:flutter/material.dart';

import '../accounts/account_profile_schema.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import '../emergency_alerts/emergency_alert_models.dart';
import '../emergency_alerts/emergency_alert_service.dart';
import '../patient_records/records_access_controller.dart';
import '../patient_records/records_access_models.dart';
import '../../features/patient/presentation/authenticated_incident_log_screen.dart';
import 'emergency_alert_push_controller.dart';
import 'push_notification_payload.dart';

/// Outcome of an authorized notification open attempt.
enum PushNavigationOutcome {
  opened,
  waitingForSession,
  denied,
  malformed,
  duplicate,
  cleared,
}

/// Opens incident details only after verified session + exact relationship access.
///
/// Payload IDs alone never authorize. A valid alert may be outside the latest-20
/// inbox page — authorization uses a direct alert fetch, not list membership.
class PushNotificationNavigator {
  PushNotificationNavigator({
    required this.accountSession,
    required this.recordsAccess,
    required this.alertService,
    required this.pushController,
    required this.navigatorKey,
    this.accessTimeout = const Duration(seconds: 12),
  });

  final AccountSessionController accountSession;
  final RecordsAccessController recordsAccess;
  final EmergencyAlertService alertService;
  final EmergencyAlertPushController pushController;
  final GlobalKey<NavigatorState> navigatorKey;
  final Duration accessTimeout;

  Future<PushNavigationOutcome> openAuthorized(
    EmergencyAlertPushPayload payload,
  ) async {
    // Deduplicate repeated tap callbacks.
    if (pushController.state.pendingNavigation?.dedupeKey != payload.dedupeKey &&
        pushController.state.foregroundBanner?.dedupeKey != payload.dedupeKey) {
      // Allow explicit opens from either pending or banner.
    }

    final session = accountSession.state;
    if (session is AccountSessionWaitingForAuth ||
        session is AccountSessionProfileUnverified) {
      return PushNavigationOutcome.waitingForSession;
    }
    if (session is! AccountSessionReady ||
        session.profile.role != AccountRole.caretaker ||
        session.profile.status != AccountStatus.active) {
      pushController.markNavigationHandled(payload);
      return PushNavigationOutcome.denied;
    }

    final identity = session.identity;
    final EmergencyAlert alert;
    try {
      final fetched = await alertService.fetchAlertForCaretaker(
        identity: identity,
        linkId: payload.linkId,
        fallDocumentId: payload.fallDocumentId,
      );
      if (fetched == null) {
        pushController.markNavigationHandled(payload);
        return PushNavigationOutcome.denied;
      }
      if (fetched.isFromCache || fetched.hasPendingWrites) {
        return PushNavigationOutcome.waitingForSession;
      }
      alert = fetched.alert;
    } catch (_) {
      pushController.markNavigationHandled(payload);
      return PushNavigationOutcome.denied;
    }

    if (alert.caretakerId != identity.uid ||
        alert.linkId != payload.linkId ||
        alert.fallDocumentId != payload.fallDocumentId) {
      pushController.markNavigationHandled(payload);
      return PushNavigationOutcome.denied;
    }

    // Ensure caretaker record access is for this exact relationship.
    // Restore the prior selection when the grant is not confirmed so a denied
    // tap cannot leave the caretaker viewing a different patient.
    final previousPatientId = recordsAccess.selectedPatientId;
    final previousDisplayName =
        recordsAccess.authorizedGrant?.patientDisplayName ?? previousPatientId;
    recordsAccess.selectLinkedPatient(
      patientId: alert.patientId,
      patientDisplayName: alert.patientId,
    );

    final grant = await _waitForAuthorizedGrant(
      caretakerUid: identity.uid,
      patientId: alert.patientId,
      linkId: alert.linkId,
    );
    if (grant == null) {
      _restoreSelection(
        previousPatientId: previousPatientId,
        previousDisplayName: previousDisplayName,
      );
      pushController.markNavigationHandled(payload);
      return PushNavigationOutcome.denied;
    }

    final nav = navigatorKey.currentState;
    if (nav == null) {
      return PushNavigationOutcome.waitingForSession;
    }

    pushController.markNavigationHandled(payload);
    pushController.dismissForegroundBanner();

    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => AuthenticatedIncidentDetailScreen(
          documentId: alert.fallDocumentId,
          backLabel: '‹  Emergency alert',
          requiredLinkId: alert.linkId,
          requiredPatientId: alert.patientId,
        ),
      ),
    );
    return PushNavigationOutcome.opened;
  }

  Future<RecordsAccessGrant?> _waitForAuthorizedGrant({
    required String caretakerUid,
    required String patientId,
    required String linkId,
  }) async {
    final deadline = DateTime.now().add(accessTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final state = recordsAccess.state;
      if (state is RecordsAccessAuthorized) {
        final grant = state.grant;
        if (grant.identity.uid == caretakerUid &&
            grant.isCaretakerView &&
            grant.patientId == patientId &&
            grant.relationship?.linkId == linkId) {
          return grant;
        }
      }
      if (state is RecordsAccessDenied) {
        // Cache-only access is "still confirming", not a finished denial.
        if (state.reason == RecordsAccessDenialReason.accessUnverified) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          continue;
        }
        return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final state = recordsAccess.state;
    if (state is RecordsAccessAuthorized &&
        state.grant.identity.uid == caretakerUid &&
        state.grant.isCaretakerView &&
        state.grant.patientId == patientId &&
        state.grant.relationship?.linkId == linkId) {
      return state.grant;
    }
    return null;
  }

  void _restoreSelection({
    required String? previousPatientId,
    required String? previousDisplayName,
  }) {
    if (previousPatientId == null || previousPatientId.isEmpty) {
      recordsAccess.clearSelection();
      return;
    }
    recordsAccess.selectLinkedPatient(
      patientId: previousPatientId,
      patientDisplayName: previousDisplayName ?? previousPatientId,
    );
  }
}
