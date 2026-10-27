import 'package:flutter/material.dart';

import 'core/accounts/account_profile_service.dart';
import 'core/accounts/account_profile_schema.dart';
import 'core/accounts/account_session_controller.dart';
import 'core/accounts/account_session_state.dart';
import 'core/auth/auth_session_controller.dart';
import 'core/emergency_alerts/emergency_alert_service.dart';
import 'core/emergency_contacts/emergency_contact_service.dart';
import 'core/push/emergency_alert_push_controller.dart';
import 'core/push/authenticated_enrollment_controller.dart';
import 'features/caretaker/presentation/emergency_alert_push_host.dart';
import 'core/links/caretaker_directory_service.dart';
import 'core/links/caretaker_link_service.dart';
import 'core/links/development_link_demo.dart';
import 'core/fall_response/fall_response_service.dart';
import 'core/patient_records/patient_record_service.dart';
import 'core/patient_records/records_access_controller.dart';
import 'core/session/app_session_scope.dart';
import 'core/session/display_name_update_workflow_controller.dart';
import 'core/session/emergency_contact_workflow_controller.dart';
import 'core/session/link_workflow_controller.dart';
import 'core/session/registration_workflow_controller.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/account_session_gate.dart';

/// Root application widget.
///
/// Requires injected session dependencies so widget tests never touch Firebase.
/// [enableDevelopmentPreviews] must be explicit — missing Firebase/services
/// never silently select demo mocks.
class EfrpsApp extends StatefulWidget {
  const EfrpsApp({
    super.key,
    required this.authSession,
    required this.accountSession,
    required this.profileService,
    required this.emergencyContactService,
    required this.caretakerDirectoryService,
    required this.caretakerLinkService,
    required this.patientRecordService,
    this.fallResponseService,
    this.emergencyAlertService,
    this.emergencyAlertPushController,
    this.caretakerEnrollmentController,
    this.enableDevelopmentPreviews = false,
    this.showLocalTestEnvironmentBanner = false,
  });

  final AuthSessionController authSession;
  final AccountSessionController accountSession;
  final AccountProfileService profileService;
  final EmergencyContactService emergencyContactService;
  final CaretakerDirectoryService caretakerDirectoryService;
  final CaretakerLinkService caretakerLinkService;
  final PatientRecordService patientRecordService;
  final FallResponseService? fallResponseService;
  final EmergencyAlertService? emergencyAlertService;
  final EmergencyAlertPushController? emergencyAlertPushController;

  /// Optional, externally owned enrollment using this same account session.
  final AuthenticatedEnrollmentController? caretakerEnrollmentController;

  /// When true, owns one shared [DevelopmentPreviewServices] for debug preview
  /// routes only. Authenticated Ready dashboards stay outside that tree.
  final bool enableDevelopmentPreviews;

  /// When true, shows a small non-clinical local-test banner (emulator entry).
  final bool showLocalTestEnvironmentBanner;

  @override
  State<EfrpsApp> createState() => _EfrpsAppState();
}

class _EfrpsAppState extends State<EfrpsApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final RegistrationWorkflowController _registrationWorkflow;
  late final DisplayNameUpdateWorkflowController _displayNameUpdateWorkflow;
  late final EmergencyContactWorkflowController _emergencyContactWorkflow;
  late final LinkWorkflowController _linkWorkflow;
  late final RecordsAccessController _recordsAccess;
  DevelopmentPreviewServices? _developmentPreview;
  String? _protectedUid;
  AccountRole? _protectedRole;
  int _navigatorEpoch = 0;

  @override
  void initState() {
    super.initState();
    _registrationWorkflow = RegistrationWorkflowController(
      authSession: widget.authSession,
      accountSession: widget.accountSession,
      profileService: widget.profileService,
    );
    _displayNameUpdateWorkflow = DisplayNameUpdateWorkflowController(
      accountSession: widget.accountSession,
      profileService: widget.profileService,
    );
    _emergencyContactWorkflow = EmergencyContactWorkflowController(
      accountSession: widget.accountSession,
      contactService: widget.emergencyContactService,
    );
    _linkWorkflow = LinkWorkflowController(
      accountSession: widget.accountSession,
      linkService: widget.caretakerLinkService,
      directoryService: widget.caretakerDirectoryService,
    );
    _recordsAccess = RecordsAccessController(
      accountSession: widget.accountSession,
      linkWorkflow: _linkWorkflow,
      linkService: widget.caretakerLinkService,
    );
    if (widget.enableDevelopmentPreviews) {
      _developmentPreview = DevelopmentPreviewServices();
    }
    widget.accountSession.addListener(_onAccountSessionChanged);
    _registrationWorkflow.addListener(_onRegistrationWorkflowChanged);
    _syncProtectedNavigation();
  }

  @override
  void didUpdateWidget(covariant EfrpsApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountSession != widget.accountSession) {
      oldWidget.accountSession.removeListener(_onAccountSessionChanged);
      widget.accountSession.addListener(_onAccountSessionChanged);
      _syncProtectedNavigation();
    }
  }

  void _onAccountSessionChanged() {
    _syncProtectedNavigation();
    if (mounted) {
      setState(() {});
    }
  }

  void _onRegistrationWorkflowChanged() {
    final phase = _registrationWorkflow.phase;
    // Do NOT pop on creatingAuth — Auth may still fail and the registration
    // form must remain mounted to show the error. Only leave the form after
    // Auth has produced a UID (profile provisioning / recovery / Ready).
    final authSucceeded =
        phase == RegistrationWorkflowPhase.creatingProfile ||
        phase == RegistrationWorkflowPhase.waitingForReady ||
        phase == RegistrationWorkflowPhase.complete ||
        _registrationWorkflow.needsProfileRetry;
    if (authSucceeded) {
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _syncProtectedNavigation() {
    final state = widget.accountSession.state;
    // Ready grants/renews protection. Same-UID ProfileUnverified only *holds*
    // an already-granted protection so an open Profile form survives a pending
    // display-name write — it must not grant protection on its own (e.g. during
    // registration before the first Ready). Confirmed MissingProfile / Blocked /
    // Failure / SignedOut drop protection. Save success still requires Ready.
    final readyUid = state is AccountSessionReady ? state.identity.uid : null;
    final unverifiedUid = state is AccountSessionProfileUnverified
        ? state.identity.uid
        : null;
    final nextProtectedUid =
        readyUid ??
        (unverifiedUid != null && unverifiedUid == _protectedUid
            ? _protectedUid
            : null);
    final nextProtectedRole = state is AccountSessionReady
        ? state.profile.role
        : null;

    final lostProtection =
        _protectedUid != null &&
        (nextProtectedUid == null || nextProtectedUid != _protectedUid);
    final switchedAccount =
        _protectedUid != null &&
        nextProtectedUid != null &&
        nextProtectedUid != _protectedUid;
    // Same UID with a confirmed role change (e.g. Patient → Caretaker) must
    // clear Patient Profile routes; Unverified does not carry a role so the
    // last Ready role is retained until the next Ready or loss of protection.
    final confirmedRoleChanged =
        _protectedRole != null &&
        nextProtectedRole != null &&
        nextProtectedRole != _protectedRole;

    if (lostProtection || switchedAccount || confirmedRoleChanged) {
      _navigatorEpoch += 1;
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
      _displayNameUpdateWorkflow.clearAfterSignOutOrSwitch();
      _emergencyContactWorkflow.clearAfterSignOutOrSwitch();
      _linkWorkflow.clearAfterSignOutOrSwitch();
      _recordsAccess.clearAfterSignOutOrSwitch();
      widget.emergencyAlertPushController?.clearPendingNavigation();
      if (nextProtectedUid == null) {
        _registrationWorkflow.clearAfterSignOut();
      }
    }
    _protectedUid = nextProtectedUid;
    if (nextProtectedRole != null) {
      _protectedRole = nextProtectedRole;
    } else if (nextProtectedUid == null) {
      _protectedRole = null;
    }
  }

  @override
  void dispose() {
    widget.accountSession.removeListener(_onAccountSessionChanged);
    _registrationWorkflow.removeListener(_onRegistrationWorkflowChanged);
    _registrationWorkflow.dispose();
    _displayNameUpdateWorkflow.dispose();
    _emergencyContactWorkflow.dispose();
    _linkWorkflow.dispose();
    _recordsAccess.dispose();
    _developmentPreview?.dispose();
    // Auth/account controllers and services are owned by main()/tests.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppSessionScope(
      authSession: widget.authSession,
      accountSession: widget.accountSession,
      profileService: widget.profileService,
      emergencyContactService: widget.emergencyContactService,
      caretakerDirectoryService: widget.caretakerDirectoryService,
      caretakerLinkService: widget.caretakerLinkService,
      patientRecordService: widget.patientRecordService,
      fallResponseService: widget.fallResponseService,
      emergencyAlertService: widget.emergencyAlertService,
      emergencyAlertPushController: widget.emergencyAlertPushController,
      caretakerEnrollmentController: widget.caretakerEnrollmentController,
      registrationWorkflow: _registrationWorkflow,
      displayNameUpdateWorkflow: _displayNameUpdateWorkflow,
      emergencyContactWorkflow: _emergencyContactWorkflow,
      linkWorkflow: _linkWorkflow,
      recordsAccess: _recordsAccess,
      rootNavigatorKey: _navigatorKey,
      developmentPreview: _developmentPreview,
      child: MaterialApp(
        key: ValueKey<int>(_navigatorEpoch),
        navigatorKey: _navigatorKey,
        title: widget.showLocalTestEnvironmentBanner
            ? 'EFRPS (local test)'
            : 'EFRPS',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        builder: widget.showLocalTestEnvironmentBanner
            ? (context, child) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Material(
                      color: const Color(0xFF1B4F72),
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Text(
                            'Local test environment — synthetic data',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: Colors.white,
                                  decoration: TextDecoration.none,
                                ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: child ?? const SizedBox.shrink()),
                  ],
                );
              }
            : null,
        home: widget.emergencyAlertPushController == null
            ? const AccountSessionGate()
            : const EmergencyAlertPushHost(child: AccountSessionGate()),
      ),
    );
  }
}
