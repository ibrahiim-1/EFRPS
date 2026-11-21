import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/accounts/account_profile_models.dart';
import '../../../core/accounts/presentation_accounts.dart';
import '../../../core/accounts/account_session_state.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';
import '../../../core/push/io_push_bridge_transport.dart';
import '../../../core/push/push_bridge_transport.dart';
import '../../../main_hospital_emulator_demo.dart';
import '../../auth/presentation/login_screen.dart';
import '../../authenticated_enrollment_demo/demo_account_session.dart';
import 'hospital_case_inbox.dart';

/// Independent role session; server-derived hospital, never an actor picker.
class AuthenticatedHospitalAdminPage extends StatefulWidget {
  const AuthenticatedHospitalAdminPage({
    required this.scope,
    this.active = true,
    this.transport = const IoPushBridgeTransport(),
    this.client,
    this.onCreateAccount,
    super.key,
  });
  final DemoAccountSession scope;
  final bool active;
  final PushBridgeTransport transport;
  final HospitalAccessClient? client;
  final VoidCallback? onCreateAccount;
  @override
  AuthenticatedHospitalAdminPageState createState() =>
      AuthenticatedHospitalAdminPageState();
}

class AuthenticatedHospitalAdminPageState
    extends State<AuthenticatedHospitalAdminPage>
    with WidgetsBindingObserver {
  HospitalAccessContext? _context;
  bool _busy = false, _error = false, _foreground = true;
  int _generation = 0;
  bool _caseDiscovery = false;
  late HospitalAccessClient _client;
  var _navigator = GlobalKey<NavigatorState>();

  Future<bool> maybePop() async =>
      await _navigator.currentState?.maybePop() ?? false;

  AccountSessionReady? get _ready {
    final state = widget.scope.accountSession.state;
    return state is AccountSessionReady &&
            state.profile.status == AccountStatus.active &&
            (state.profile.role == AccountRole.admin ||
                state.profile.role == AccountRole.hospital)
        ? state
        : null;
  }

  @override
  void initState() {
    super.initState();
    _client =
        widget.client ??
        HttpHospitalAccessClient(
          credentials: widget.scope.credentials,
          transport: widget.transport,
        );
    WidgetsBinding.instance.addObserver(this);
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    widget.scope.accountSession.addListener(_accountChanged);
    if (_ready != null) unawaited(_refresh());
  }

  void _clear() {
    _generation++;
    _context = null;
    _busy = false;
    _caseDiscovery = false;
  }

  void _accountChanged() {
    if (!mounted) return;
    setState(() {
      _clear();
      _error = false;
    });
    if (_ready != null && widget.active && _foreground) unawaited(_refresh());
  }

  @override
  void didUpdateWidget(AuthenticatedHospitalAdminPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _accountChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    _accountChanged();
  }

  bool _current(int generation, String uid) =>
      mounted &&
      widget.active &&
      _foreground &&
      _generation == generation &&
      _ready?.identity.uid == uid;

  Future<void> _refresh() async {
    final ready = _ready;
    if (ready == null || !widget.active || !_foreground) return;
    final generation = ++_generation;
    final uid = ready.identity.uid;
    setState(() {
      _context = null;
      _busy = true;
      _error = false;
    });
    try {
      final reply = await _client.request(
        uid: uid,
        body: const {'action': 'session'},
      );
      if (!_current(generation, uid)) return;
      if (reply.context.uid != uid ||
          reply.context.role != ready.profile.role) {
        throw const HospitalAccessFailure(403);
      }
      setState(() {
        _context = reply.context;
        _navigator = GlobalKey<NavigatorState>();
        _caseDiscovery = reply.result['caseDiscovery'] == true;
        _busy = false;
      });
    } catch (_) {
      if (_current(generation, uid)) {
        setState(() {
          _clear();
          _error = true;
        });
      }
    }
  }

  Future<PushBridgeResponse> _send(Map<String, Object?> body) async {
    final context = _context;
    final generation = _generation;
    if (context == null || !_current(generation, context.uid)) {
      throw const HospitalAccessFailure(403);
    }
    try {
      final reply = await _client.request(
        uid: context.uid,
        body: body,
        expected: context,
      );
      if (!_current(generation, context.uid) || _context != context) {
        throw const HospitalAccessFailure(403);
      }
      return PushBridgeResponse(
        statusCode: 200,
        bodyBytes: utf8.encode(jsonEncode(reply.result)),
        redirected: false,
      );
    } on HospitalAccessFailure catch (error) {
      if (_current(generation, context.uid) &&
          (error.status == 401 || error.status == 403)) {
        setState(() {
          _clear();
          _error = true;
        });
      }
      return PushBridgeResponse(
        statusCode: error.status,
        bodyBytes: const [],
        redirected: false,
      );
    }
  }

  @override
  void dispose() {
    _clear();
    widget.scope.accountSession.removeListener(_accountChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.scope.accountSession.state;
    if (state is AccountSessionSignedOut) {
      return LoginScreen(
        authSession: widget.scope.authSession,
        allowAccountActions: false,
        onCreateAccount: widget.onCreateAccount,
        header: Text(
          widget.onCreateAccount == null
              ? 'Hospital / Admin login — existing accounts only'
              : 'Hospital / Admin sign-in',
        ),
      );
    }
    final session = _context;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _ready?.profile.role == AccountRole.admin
                        ? 'Admin dashboard'
                        : 'Hospital dashboard',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  if (_ready != null) Text(_ready!.profile.displayName),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            if (widget.scope.authSession.currentIdentity != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextButton(
                  onPressed: () async {
                    try {
                      await widget.scope.authSession.signOut();
                    } catch (_) {
                      if (mounted) {
                        setState(() {
                          _clear();
                          _error = true;
                        });
                      }
                    }
                  },
                  child: const Text('Sign out of Hospital/Admin'),
                ),
              ),
            if (_ready == null)
              Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  state is AccountSessionBlocked &&
                          state.cause is AccountProfileException
                      ? (state.cause as AccountProfileException).message
                      : 'An existing active Hospital or Admin account is required.',
                ),
              ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Checking Hospital/Admin backend access…'),
              ),
            if (_error)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Hospital access unavailable. Check the authenticated backend, account role and hospital binding.',
                ),
              ),
            if (_ready != null && !_busy && session == null)
              TextButton(
                onPressed: _refresh,
                child: const Text('Check Hospital/Admin access'),
              ),
            if (session != null)
              Expanded(
                child: Navigator(
                  key: _navigator,
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => _caseDiscovery
                        ? HospitalCaseInbox(
                            account: session,
                            send: _send,
                            accounts: widget.onCreateAccount == null
                                ? null
                                : PresentationAccounts(
                                    widget.scope.credentials,
                                    widget.transport,
                                  ),
                          )
                        : HospitalEmulatorDemoPage(
                            hospitalDashboard: true,
                            fixedActor: session.role == AccountRole.admin
                                ? 'admin'
                                : session.hospitalId,
                            accountLabel: session.role == AccountRole.admin
                                ? 'Signed-in role: Admin'
                                : 'Signed-in hospital: ${session.hospitalName}',
                            authenticatedSend: _send,
                            active: widget.active,
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
