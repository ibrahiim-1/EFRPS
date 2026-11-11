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
import 'patient_monitoring_session.dart';
import 'patient_emergency_history_page.dart';
import 'patient_family_contact_page.dart';
import 'account_links_page.dart';

/// Uses the Patient session; backend chooses the exact patient/link/run.
class AuthenticatedPatientMonitoringPage extends StatefulWidget {
  const AuthenticatedPatientMonitoringPage({
    super.key,
    required this.scope,
    this.active = true,
    this.transport = const IoPushBridgeTransport(),
    this.client,
  });
  final PatientMonitoringSession scope;
  final bool active;
  final PushBridgeTransport transport;
  final HospitalAccessClient? client;
  @override
  State<AuthenticatedPatientMonitoringPage> createState() =>
      _PatientMonitoringState();
}

class _PatientMonitoringState extends State<AuthenticatedPatientMonitoringPage>
    with WidgetsBindingObserver {
  static const _native = MethodChannel('efrps/demo_patient_location');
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
  bool _canPrepareNext = false;
  String? _preparationMessage;
  String? _connectionMessage, _retryRead, _accessMessage;
  int _retriesLeft = 0;
  late final Timer _preparationTimer;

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
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    widget.scope.accountSession.addListener(_accountChanged);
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
    _canPrepareNext = false;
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

  @override
  void didUpdateWidget(AuthenticatedPatientMonitoringPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _accountChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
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
    final previousRun = _run;
    if (next && (!_canPrepareNext || previousRun == null)) return;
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
          ].contains(data['preparationStatus']) ||
          data['workerReady'] is! bool ||
          !const [null, 'fake', 'live'].contains(data['deliveryMode']) ||
          data['workerReady'] == true && data['preparationStatus'] != 'ready') {
        throw const FormatException('Invalid session preparation');
      }
      setState(() {
        _busy = false;
        _waitingPreparation =
            data['workerReady'] != true &&
            data['preparationStatus'] != 'failed';
        _preparationMessage = data['preparationStatus'] == 'failed'
            ? 'Session preparation was not confirmed. Ask the operator to inspect it; it will not retry automatically.'
            : data['workerReady'] == true
            ? 'Session prepared. Worker connected. Start monitoring to check current location.'
            : 'Session preparation pending. Waiting for the session worker; monitoring is not ready.';
      });
      if (data['workerReady'] == true) await _refresh();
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
              (data['eventSource'] != 'recorded_sisfall' ||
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
        _canPrepareNext =
            data['incident']['monitoringSessionExpired'] == true ||
            data['incident']['dispatchedAt'] != null;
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
    widget.scope.accountSession.removeListener(_accountChanged);
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.scope.accountSession.state is AccountSessionSignedOut) {
      return LoginScreen(
        authSession: widget.scope.authSession,
        allowAccountActions: false,
        header: const Text('Patient login — existing accounts only'),
      );
    }
    final account = _account;
    final historyUid = _ready?.identity.uid;
    final historyGeneration = _generation;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Patient monitoring — real login, local demo incident. Hardware paused.',
              ),
            ),
            if (widget.scope.authSession.currentIdentity != null)
              OutlinedButton(
                onPressed: () async {
                  try {
                    await widget.scope.authSession.signOut();
                  } catch (_) {
                    if (mounted) setState(() => _error = true);
                  }
                },
                child: const Text('Sign out of Patient'),
              ),
            if (_ready == null)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'An existing active Patient account with a verified live profile is required.',
                ),
              ),
            if (_busy) const LinearProgressIndicator(),
            if (_connectionMessage != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_connectionMessage!),
              ),
            if (_preparationMessage != null && account == null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_preparationMessage!),
              ),
            if (_error)
              Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  _accessMessage ??
                      'Patient monitoring unavailable. Check the linked caretaker and prepared monitoring run.',
                ),
              ),
            if (_ready != null && !_historyOpen && !_familyOpen && !_linksOpen)
              Wrap(
                spacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (account == null)
                    OutlinedButton(
                      onPressed: _busy ? null : _prepare,
                      child: const Text('Prepare monitoring session'),
                    ),
                  if (account == null)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _prepare(statusOnly: true),
                      child: const Text('Check session preparation'),
                    ),
                  if (_canPrepareNext)
                    OutlinedButton(
                      onPressed: _busy ? null : () => _prepare(next: true),
                      child: const Text('Prepare next demo session'),
                    ),
                  OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _clear();
                        _error = false;
                        _linksOpen = true;
                      });
                    },
                    child: const Text('My caretaker link'),
                  ),
                  OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _clear();
                        _error = false;
                        _historyOpen = true;
                      });
                    },
                    child: const Text('Recent emergencies'),
                  ),
                  OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _clear();
                        _error = false;
                        _familyOpen = true;
                      });
                    },
                    child: const Text('Family email contact'),
                  ),
                ],
              ),
            if (_ready != null &&
                !_busy &&
                account == null &&
                !_historyOpen &&
                !_familyOpen &&
                !_linksOpen)
              TextButton(
                onPressed: _refresh,
                child: const Text('Check patient monitoring access'),
              ),
            if (_linksOpen && historyUid != null)
              Expanded(
                child: AccountLinksPage(
                  scope: widget.scope,
                  transport: widget.transport,
                  active: widget.active,
                  onClose: () {
                    setState(() => _linksOpen = false);
                    unawaited(_refresh());
                  },
                ),
              )
            else if (_familyOpen && historyUid != null)
              Expanded(
                child: PatientFamilyContactPage(
                  key: ValueKey(
                    'patient-family-$historyUid-$historyGeneration',
                  ),
                  uid: historyUid,
                  client: _client,
                  isCurrent: () => _current(historyGeneration, historyUid),
                  onClose: () {
                    setState(() => _familyOpen = false);
                    unawaited(_refresh());
                  },
                ),
              )
            else if (_historyOpen && historyUid != null)
              Expanded(
                child: PatientEmergencyHistoryPage(
                  key: ValueKey(
                    'patient-history-$historyUid-$historyGeneration',
                  ),
                  uid: historyUid,
                  client: _client,
                  isCurrent: () => _current(historyGeneration, historyUid),
                  onClose: () {
                    setState(() => _historyOpen = false);
                    unawaited(_refresh());
                  },
                ),
              )
            else if (account != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'Patient UID: ${account.uid}\nLinked caretaker: $_caretaker\nCaretaker UID: $_caretakerUid\nLink: $_link',
                ),
              ),
              if (_deliveryMode != null)
                SelectableText(
                  'Session run: $_run\nWorker delivery: $_deliveryMode',
                ),
              if (_eventSource == 'recorded_sisfall')
                const Text(
                  'Recorded SisFall replay. Scripted Call for Help; hardware paused.',
                ),
              Expanded(
                child: Navigator(
                  key: ValueKey('patient-${account.uid}-$_run-$_generation'),
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => HospitalEmulatorDemoPage(
                      fixedActor: 'patient',
                      patientOnly: true,
                      active: widget.active,
                      monitoringOwnerUid: account.uid,
                      accountLabel:
                          'Signed-in patient: ${_ready!.profile.displayName}',
                      authenticatedSend: _send,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
