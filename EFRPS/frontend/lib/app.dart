import 'package:flutter/material.dart';

import 'core/accounts/account_profile_service.dart';
import 'core/accounts/account_session_controller.dart';
import 'core/accounts/account_session_state.dart';
import 'core/auth/auth_session_controller.dart';
import 'core/links/development_link_demo.dart';
import 'core/session/app_session_scope.dart';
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
    this.enableDevelopmentPreviews = false,
  });

  final AuthSessionController authSession;
  final AccountSessionController accountSession;
  final AccountProfileService profileService;

  /// When true, owns one shared [DevelopmentPreviewServices] for debug preview
  /// routes only. Authenticated Ready dashboards stay outside that tree.
  final bool enableDevelopmentPreviews;

  @override
  State<EfrpsApp> createState() => _EfrpsAppState();
}

class _EfrpsAppState extends State<EfrpsApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final RegistrationWorkflowController _registrationWorkflow;
  DevelopmentPreviewServices? _developmentPreview;
  String? _protectedUid;
  int _navigatorEpoch = 0;

  @override
  void initState() {
    super.initState();
    _registrationWorkflow = RegistrationWorkflowController(
      authSession: widget.authSession,
      accountSession: widget.accountSession,
      profileService: widget.profileService,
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
    final nextProtectedUid = state is AccountSessionReady
        ? state.identity.uid
        : null;

    final lostProtection =
        _protectedUid != null &&
        (nextProtectedUid == null || nextProtectedUid != _protectedUid);
    final switchedAccount =
        _protectedUid != null &&
        nextProtectedUid != null &&
        nextProtectedUid != _protectedUid;

    if (lostProtection || switchedAccount) {
      _navigatorEpoch += 1;
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
      if (nextProtectedUid == null) {
        _registrationWorkflow.clearAfterSignOut();
      }
    }
    _protectedUid = nextProtectedUid;
  }

  @override
  void dispose() {
    widget.accountSession.removeListener(_onAccountSessionChanged);
    _registrationWorkflow.removeListener(_onRegistrationWorkflowChanged);
    _registrationWorkflow.dispose();
    _developmentPreview?.dispose();
    // Auth/account controllers and profile service are owned by main()/tests.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppSessionScope(
      authSession: widget.authSession,
      accountSession: widget.accountSession,
      profileService: widget.profileService,
      registrationWorkflow: _registrationWorkflow,
      rootNavigatorKey: _navigatorKey,
      developmentPreview: _developmentPreview,
      child: MaterialApp(
        key: ValueKey<int>(_navigatorEpoch),
        navigatorKey: _navigatorKey,
        title: 'EFRPS',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: const AccountSessionGate(),
      ),
    );
  }
}
