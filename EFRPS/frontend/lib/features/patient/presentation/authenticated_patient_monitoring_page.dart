import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/accounts/account_session_state.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';
import '../../../core/push/io_push_bridge_transport.dart';
import '../../../core/push/push_bridge_transport.dart';
import '../../../main_hospital_emulator_demo.dart';
import '../../auth/presentation/login_screen.dart';
import '../../authenticated_enrollment_demo/presentation_profile_page.dart';
import 'patient_monitoring_session.dart';
import 'patient_emergency_history_page.dart';
import 'patient_family_contact_page.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/summary_panel.dart';
import 'patient_sensor_risk_card.dart';
import 'account_links_page.dart';

/// Uses the Patient session; backend chooses the exact patient/link/run.
class AuthenticatedPatientMonitoringPage extends StatefulWidget {
  const AuthenticatedPatientMonitoringPage({
    super.key,
    required this.scope,
    this.active = true,
    this.transport = const IoPushBridgeTransport(),
    this.client,
    this.onCreateAccount,
  });
  final PatientMonitoringSession scope;
  final VoidCallback? onCreateAccount;
  final bool active;
  final PushBridgeTransport transport;
  final HospitalAccessClient? client;
  @override
  AuthenticatedPatientMonitoringPageState createState() =>
      AuthenticatedPatientMonitoringPageState();
}

class AuthenticatedPatientMonitoringPageState
    extends State<AuthenticatedPatientMonitoringPage>
    with WidgetsBindingObserver {
  static const _native = MethodChannel('efrps/demo_patient_location');
  final _historyPage = GlobalKey<PatientEmergencyHistoryPageState>();
  late final HospitalAccessClient _client;
  HospitalAccessContext? _account;
  String? _run, _caretaker, _caretakerUid, _link, _owner;
  String? _deliveryMode;
  String? _eventSource;
  bool _busy = false, _error = false, _foreground = true;
  int _generation = 0;
  bool _historyOpen = false;
  bool _familyOpen = false;
  bool _linksOpen = false;
  bool _waitingPreparation = false;
  String? _inactivePreparationRun;
  String? _preparationMessage;
  String? _connectionMessage, _retryRead, _accessMessage;
  int _retriesLeft = 0;
  late final Timer _preparationTimer;
  AccountSessionReady? _lastReady;

  AccountSessionReady? get _ready {
    final state = widget.scope.accountSession.state;
    return state is AccountSessionReady &&
            state.profile.role == AccountRole.patient &&
            state.profile.status == AccountStatus.active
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
          patientMonitoring: true,
        );
    WidgetsBinding.instance.addObserver(this);
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    _lastReady = _ready;
    widget.scope.accountSession.addListener(_profileChanged);
    if (_ready != null) unawaited(_refresh());
    _preparationTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_busy || !widget.active || !_foreground || _ready == null) return;
      if (_waitingPreparation) {
        unawaited(_prepare(statusOnly: true));
      } else if (_retryRead != null && _retriesLeft > 0) {
        final action = _retryRead;
        _retryRead = null;
        final remaining = _retriesLeft - 1;
        unawaited(
          action == 'preparation_status'
              ? _prepare(statusOnly: true, retriesLeft: remaining)
              : _refresh(retriesLeft: remaining),
        );
      }
    });
  }

  Future<void> _stop([String? requestedOwner]) async {
    final owner = requestedOwner ?? _owner;
    if (owner == null) return;
    try {
      await _native.invokeMethod<void>('stopMonitoring', {'ownerUid': owner});
    } catch (_) {
      /* No native service in mocked tests. */
    }
  }

  void _clear() {
    _generation++;
    _account = null;
    _run = _caretaker = _caretakerUid = _link = null;
    _deliveryMode = null;
    _eventSource = null;
    _busy = false;
    _historyOpen = false;
    _familyOpen = false;
    _linksOpen = false;
    _waitingPreparation = false;
    _inactivePreparationRun = null;
    _preparationMessage = null;
    _connectionMessage = _retryRead = _accessMessage = null;
    _retriesLeft = 0;
  }

  void _accountChanged() {
    if (!mounted) return;
    if (_owner != null && _ready?.identity.uid != _owner) {
      final owner = _owner;
      _owner = null;
      unawaited(_stop(owner));
    }
    setState(() {
      _clear();
      _error = false;
    });
    if (_ready != null && widget.active && _foreground) unawaited(_refresh());
  }

  void _profileChanged() {
    final previous = _lastReady;
    final current = _lastReady = _ready;
    if (previous != null &&
        current != null &&
        previous.identity == current.identity &&
        previous.profile.email == current.profile.email &&
        previous.profile.displayName != current.profile.displayName) {
      if (mounted) setState(() {});
      return;
    }
    _accountChanged();
  }

  @override
  void didUpdateWidget(AuthenticatedPatientMonitoringPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _accountChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android can lose window focus while the notification shade is open.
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
      generation == _generation &&
      _ready?.identity.uid == uid;

  bool _serviceUnavailable(Object error) =>
      error is HospitalAccessFailure && error.status >= 500;

  void _reconnect(String readAction, int retriesLeft) {
    _retryRead = readAction;
    _retriesLeft = retriesLeft;
    _connectionMessage =
        'Monitoring service unavailable. Check the phone connection and that the monitoring backend is running. '
        '${retriesLeft > 0 ? 'Checking saved status again shortly.' : 'Use a status check after restoring the connection.'}';
  }

  Future<void> _prepare({
    bool statusOnly = false,
    bool next = false,
    int retriesLeft = 3,
  }) async {
    final ready = _ready;
    if (ready == null || !widget.active || !_foreground || _busy) return;
    final uid = ready.identity.uid;
    final previousRun = _run ?? _inactivePreparationRun;
    if (next && previousRun == null) return;
    setState(() {
      _clear();
      _busy = true;
      _error = false;
    });
    final generation = _generation;
    if (!statusOnly) unawaited(_stop());
    try {
      final reply = await _client.request(
        uid: uid,
        body: next
            ? {'action': 'prepare_next_session', 'runId': previousRun}
            : {'action': statusOnly ? 'preparation_status' : 'prepare_session'},
        expected: HospitalAccessContext(uid: uid, role: AccountRole.patient),
      );
      if (!_current(generation, uid)) return;
      final data = reply.result;
      bool safeId(Object? value) =>
          value is String && RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value);
      if (reply.context.uid != uid ||
          reply.context.role != AccountRole.patient ||
          reply.context.hospitalId != null ||
          data.length != 7 ||
          data['patientId'] != uid ||
          !safeId(data['caretakerUid']) ||
          data['caretakerUid'] == uid ||
          !safeId(data['linkId']) ||
          data['runId'] is! String ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(data['runId'] as String) ||
          !const [
            'queued',
            'preparing',
            'ready',
            'failed',
            'stopped',
          ].contains(data['preparationStatus']) ||
          data['workerReady'] is! bool ||
          !const [null, 'fake', 'live'].contains(data['deliveryMode']) ||
          data['workerReady'] == true && data['preparationStatus'] != 'ready') {
        throw const FormatException('Invalid session preparation');
      }
      final stopped = data['preparationStatus'] == 'stopped';
      setState(() {
        _busy = false;
        _inactivePreparationRun =
            data['preparationStatus'] == 'ready' && data['workerReady'] == false
            ? data['runId'] as String
            : null;
        _waitingPreparation =
            _inactivePreparationRun == null &&
            data['workerReady'] != true &&
            data['preparationStatus'] != 'failed' &&
            !stopped;
        _preparationMessage = _inactivePreparationRun != null
            ? 'The previous session worker is inactive. If that session has ended, prepare the next demo session. The backend checks eligibility.'
            : data['preparationStatus'] == 'failed'
            ? 'Session preparation was not confirmed. Ask the operator to inspect it; it will not retry automatically.'
            : data['workerReady'] == true
            ? 'Session prepared. Worker connected. Start monitoring to check current location.'
            : 'Session preparation pending. Waiting for the session worker; monitoring is not ready.';
      });
      if (data['workerReady'] == true || stopped) await _refresh();
    } catch (error) {
      if (!_current(generation, uid)) return;
      setState(() {
        _busy = false;
        _waitingPreparation = false;
        _preparationMessage =
            'Preparation unavailable or not confirmed. Check your approved Caretaker link and session worker, then check session preparation.';
        if (_serviceUnavailable(error)) {
          _preparationMessage = null;
          _reconnect('preparation_status', retriesLeft);
        }
      });
    }
  }

  Future<void> _refresh({int retriesLeft = 3}) async {
    final ready = _ready;
    if (ready == null || !widget.active || !_foreground) return;
    final generation = ++_generation;
    final uid = ready.identity.uid;
    setState(() {
      _account = null;
      _busy = true;
      _error = false;
      _retryRead = null;
    });
    try {
      final reply = await _client.request(
        uid: uid,
        body: const {'action': 'session'},
      );
      if (!_current(generation, uid)) return;
      final data = reply.result;
      bool safeId(Object? value) =>
          value is String && RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value);
      if (reply.context.uid != uid ||
          reply.context.role != AccountRole.patient ||
          (data.length != 6 && data.length != 7 && data.length != 8) ||
          (data.length >= 7 &&
              !const ['fake', 'live'].contains(data['workerDelivery'])) ||
          (data.length == 8 &&
              (!const [
                    'recorded_sisfall',
                    'usb_sensor',
                    'ble_sensor',
                  ].contains(data['eventSource']) ||
                  data['workerDelivery'] != 'fake')) ||
          data['patientId'] != uid ||
          !safeId(data['caretakerUid']) ||
          data['caretakerUid'] == uid ||
          !safeId(data['linkId']) ||
          data['caretakerName'] is! String ||
          (data['caretakerName'] as String).trim().isEmpty ||
          (data['caretakerName'] as String).length > 100 ||
          data['runId'] is! String ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(data['runId'] as String) ||
          data['incident'] is! Map ||
          data['incident']['runId'] != data['runId']) {
        throw const HospitalAccessFailure(403);
      }
      setState(() {
        _account = reply.context;
        _owner = uid;
        _run = data['runId'] as String;
        _caretaker = data['caretakerName'] as String;
        _caretakerUid = data['caretakerUid'] as String;
        _link = data['linkId'] as String;
        _deliveryMode = data['workerDelivery'] as String?;
        _eventSource = data['eventSource'] as String?;
        _busy = false;
        _connectionMessage = _accessMessage = null;
        _waitingPreparation = false;
        _retriesLeft = 0;
      });
    } catch (error) {
      if (_current(generation, uid)) {
        unawaited(_stop());
        setState(() {
          _clear();
          if (_serviceUnavailable(error)) {
            _error = false;
            _reconnect('session', retriesLeft);
          } else {
            _error = true;
            _accessMessage =
                error is HospitalAccessFailure && error.status == 409
                ? 'Monitoring session is not ready. Check session preparation and the session worker.'
                : error is HospitalAccessFailure && error.status == 401
                ? 'Patient sign-in could not be verified. Check your sign-in before trying again.'
                : null;
          }
        });
      }
    }
  }

  Future<PushBridgeResponse> _send(Map<String, Object?> body) async {
    final account = _account;
    final run = _run;
    final generation = _generation;
    if (account == null || run == null || !_current(generation, account.uid)) {
      throw const HospitalAccessFailure(403);
    }
    try {
      if (body['runId'] != null && body['runId'] != run) {
        throw const HospitalAccessFailure(409);
      }
      final reply = await _client.request(
        uid: account.uid,
        body: {...body, 'runId': run},
        expected: account,
      );
      if (!_current(generation, account.uid) ||
          _account != account ||
          reply.result['runId'] != run) {
        throw const HospitalAccessFailure(403);
      }
      return PushBridgeResponse(
        statusCode: 200,
        bodyBytes: utf8.encode(jsonEncode(reply.result)),
        redirected: false,
      );
    } on HospitalAccessFailure catch (error) {
      if (_current(generation, account.uid) &&
          !(const [
                'respond_to_fall',
                'monitoring_stop',
              ].contains(body['action']) &&
              error.status == 409) &&
          (error.status == 401 || error.status == 403 || error.status == 409)) {
        unawaited(_stop());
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
    _preparationTimer.cancel();
    widget.scope.accountSession.removeListener(_profileChanged);
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    super.dispose();
  }

  Widget _header(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              'Patient dashboard',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (_ready case final account?
                when widget.scope.profiles.allowDisplayNameUpdates)
              TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => PresentationProfilePage(
                      accountSession: widget.scope.accountSession,
                      profiles: widget.scope.profiles,
                      account: account,
                    ),
                  ),
                ),
                child: const Text('Edit profile'),
              ),
            TextButton(
              onPressed: () async {
                try {
                  await widget.scope.authSession.signOut();
                } catch (_) {
                  if (mounted) setState(() => _error = true);
                }
              },
              child: const Text('Sign out of Patient'),
            ),
          ],
        ),
        if (_ready != null)
          Text(
            _ready!.profile.displayName,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        if (_caretaker != null)
          Text(
            'Linked caretaker: $_caretaker',
            style: const TextStyle(color: AppColors.muted),
          ),
        if (_deliveryMode != null) Text('Worker delivery: $_deliveryMode'),
        if (_eventSource == 'ble_sensor') const Text('Source: BLE sensor'),
        if (_eventSource == 'usb_sensor') const Text('Source: USB sensor'),
        if (_eventSource == 'recorded_sisfall')
          const Text(
            'Recorded SisFall replay. Scripted Call for Help; hardware paused.',
          ),
      ],
    ),
  );

  void _openSection(String section) => setState(() {
    _clear();
    _error = false;
    _linksOpen = section == 'links';
    _familyOpen = section == 'family';
    _historyOpen = section == 'history';
  });

  bool maybePop() {
    if (_historyPage.currentState?.maybePop() == true) return true;
    if (!_linksOpen && !_familyOpen && !_historyOpen) return false;
    _closeSection();
    return true;
  }

  void _closeSection() {
    setState(() {
      _linksOpen = _familyOpen = _historyOpen = false;
    });
    unawaited(_refresh());
  }

  Widget _actions({bool monitoringActive = false}) {
    final uid = _ready?.identity.uid;
    final generation = _generation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (uid != null && _current(generation, uid))
          PatientSensorRiskCard(
            key: ValueKey('patient-sensor-risk-$uid-$generation'),
            uid: uid,
            monitoringActive: monitoringActive,
            client: _client,
            isCurrent: () => _current(generation, uid),
          ),
        _actionButtons(),
      ],
    );
  }

  Widget _actionButtons() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_ready != null)
        for (final (section, label, icon) in const [
          ('history', 'Recent emergencies', Icons.history),
          ('links', 'My caretaker link', Icons.people_outline),
          ('family', 'Family email contact', Icons.email_outlined),
        ])
          Card(
            child: ListTile(
              leading: Icon(icon, color: AppColors.teal),
              trailing: const Icon(Icons.chevron_right),
              title: Text(label),
              onTap: () => _openSection(section),
            ),
          ),
      if (_account != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh dashboard'),
          ),
        ),
    ],
  );

  Widget _sessionDetails() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SelectableText('Patient UID: ${_account!.uid}'),
      SelectableText('Caretaker UID: $_caretakerUid'),
      SelectableText('Link: $_link'),
      SelectableText('Session run: $_run'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (widget.scope.accountSession.state is AccountSessionSignedOut) {
      return LoginScreen(
        authSession: widget.scope.authSession,
        allowAccountActions: false,
        allowPasswordReset: widget.scope.profiles.allowDisplayNameUpdates,
        onCreateAccount: widget.onCreateAccount,
        header: Text(
          widget.onCreateAccount == null
              ? 'Patient login — existing accounts only'
              : 'Patient sign-in',
        ),
      );
    }
    final account = _account;
    final historyUid = _ready?.identity.uid;
    final historyGeneration = _generation;
    Widget? section;
    if (_linksOpen && historyUid != null) {
      section = AccountLinksPage(
        scope: widget.scope,
        transport: widget.transport,
        active: widget.active,
        onClose: _closeSection,
      );
    } else if (_familyOpen && historyUid != null) {
      section = PatientFamilyContactPage(
        key: ValueKey('patient-family-$historyUid-$historyGeneration'),
        uid: historyUid,
        client: _client,
        isCurrent: () => _current(historyGeneration, historyUid),
        onClose: _closeSection,
      );
    } else if (_historyOpen && historyUid != null) {
      section = PatientEmergencyHistoryPage(
        key: _historyPage,
        uid: historyUid,
        client: _client,
        isCurrent: () => _current(historyGeneration, historyUid),
        onClose: _closeSection,
      );
    }
    if (section != null) return section;
    if (account != null) {
      return Scaffold(
        body: SafeArea(
          child: HospitalEmulatorDemoPage(
            key: ValueKey('patient-${account.uid}-$_run-$_generation'),
            fixedActor: 'patient',
            patientOnly: true,
            patientDashboard: true,
            active: widget.active,
            monitoringOwnerUid: account.uid,
            authenticatedSend: _send,
            dashboardHeader: _header(context),
            dashboardActions: (_, active) => _actions(monitoringActive: active),
            dashboardDetails: _sessionDetails(),
            onPrepareNextSession: () => _prepare(next: true),
          ),
        ),
      );
    }
    final status = _connectionMessage != null
        ? 'Connection unavailable'
        : _inactivePreparationRun != null
        ? 'Previous session worker inactive'
        : _waitingPreparation
        ? 'Waiting for session worker'
        : _busy
        ? 'Checking monitoring'
        : _error
        ? 'Monitoring not ready'
        : 'Prepare monitoring';
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _header(context),
            SummaryPanel(
              title: status,
              icon: Icons.sensors_off_outlined,
              tone: _error || _inactivePreparationRun != null
                  ? SummaryTone.urgent
                  : SummaryTone.neutral,
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_ready == null)
                  const Text(
                    'An existing active Patient account with a verified live profile is required.',
                  ),
                if (_connectionMessage != null) Text(_connectionMessage!),
                if (_preparationMessage != null) Text(_preparationMessage!),
                if (_error)
                  Text(
                    _accessMessage ??
                        'Patient monitoring unavailable. Check the linked caretaker and prepared monitoring run.',
                  ),
                if (_ready != null) ...[
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : _inactivePreparationRun != null
                        ? () => _prepare(next: true)
                        : _prepare,
                    child: Text(
                      _inactivePreparationRun == null
                          ? 'Prepare monitoring session'
                          : 'Prepare next demo session',
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _prepare(statusOnly: true),
                        child: const Text('Check session preparation'),
                      ),
                      TextButton(
                        onPressed: _busy ? null : _refresh,
                        child: const Text('Check patient monitoring access'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
            if (_ready != null) _actions(),
          ],
        ),
      ),
    );
  }
}
