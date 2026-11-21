import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/push/io_push_bridge_transport.dart';
import 'core/push/push_bridge_transport.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/summary_panel.dart';
import 'features/admin/presentation/hospital_emulator_directory_page.dart';
import 'features/hospital/data/hospital_response_status.dart';

const _actors = {
  'admin': 'Admin',
  'patient': 'Patient',
  'city': 'City Demo Hospital',
  'riverside': 'Riverside Care Hospital',
};

void main() {
  runApp(
    kDebugMode
        ? const HospitalEmulatorDemoApp()
        : const MaterialApp(
            home: Scaffold(
              body: Center(child: Text('This demo requires a debug build.')),
            ),
          ),
  );
}

class HospitalEmulatorDemoApp extends StatelessWidget {
  const HospitalEmulatorDemoApp({
    super.key,
    this.transport = const IoPushBridgeTransport(),
  });

  final PushBridgeTransport transport;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Hospital / Admin emulator demo',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    home: HospitalEmulatorDemoPage(transport: transport),
  );
}

class HospitalEmulatorDemoPage extends StatefulWidget {
  const HospitalEmulatorDemoPage({
    super.key,
    this.transport = const IoPushBridgeTransport(),
    this.initialActor = 'admin',
    this.active = true,
    this.patientOnly = false,
    this.fixedActor,
    this.authenticatedSend,
    this.accountLabel,
    this.monitoringOwnerUid,
    this.patientDashboard = false,
    this.hospitalDashboard = false,
    this.dashboardHeader,
    this.dashboardActions,
    this.dashboardDetails,
    this.onPrepareNextSession,
  }) : assert(initialActor == 'admin' || initialActor == 'patient'),
       assert(
         !patientDashboard ||
             patientOnly &&
                 fixedActor == 'patient' &&
                 authenticatedSend != null,
       ),
       assert(
         !hospitalDashboard ||
             (!patientDashboard &&
                 fixedActor != null &&
                 fixedActor != 'patient' &&
                 authenticatedSend != null),
       );
  final PushBridgeTransport transport;
  final String initialActor;
  final bool active;
  final bool patientOnly;
  final String? fixedActor;
  final String? accountLabel;
  final String? monitoringOwnerUid;
  final bool patientDashboard;
  final bool hospitalDashboard;
  final Widget? dashboardHeader, dashboardDetails;
  final Widget Function(BuildContext context, bool monitoringActive)?
  dashboardActions;
  final VoidCallback? onPrepareNextSession;
  final Future<PushBridgeResponse> Function(Map<String, Object?>)?
  authenticatedSend;

  @override
  State<HospitalEmulatorDemoPage> createState() => _WorkflowPageState();
}

class _WorkflowPageState extends State<HospitalEmulatorDemoPage>
    with WidgetsBindingObserver {
  static final _endpoint = Uri.parse('http://127.0.0.1:18274/v1/hospital-demo');
  static const _locationChannel = MethodChannel('efrps/demo_patient_location');

  String _actor = 'admin';
  String? _message;
  _Incident? _incident;
  bool _busy = false;
  bool _refreshing = false;
  bool _handoffRecorded = false;
  bool _showPatient = false;
  bool _startingMonitoring = false;
  String? _monitoringMessage;
  Map<String, String> _hospitalNames = const {
    'city': 'City Demo Hospital',
    'riverside': 'Riverside Care Hospital',
  };
  Set<String> _eligibleHospitals = const {'city', 'riverside'};
  final _locationResults = <(String, String), Map<String, Object?>>{};
  int _requestVersion = 0;
  late final Timer _refresh;
  Timer? _fallCountdown;
  final Stopwatch _fallClock = Stopwatch();
  int _fallDeadlineMs = 0;
  String? _confirmationId;

  int get _fallSeconds =>
      ((_fallDeadlineMs - _fallClock.elapsedMilliseconds).clamp(0, 20000) /
              1000)
          .ceil();

  void _updateFallCountdown(_FallPrompt? prompt, Duration requestElapsed) {
    _fallCountdown?.cancel();
    if (prompt == null) {
      _confirmationId = null;
      _fallClock.stop();
      return;
    }
    final remaining = (prompt.remainingMs - requestElapsed.inMilliseconds)
        .clamp(0, 20000);
    if (_confirmationId != prompt.id) {
      _confirmationId = prompt.id;
      _fallClock
        ..reset()
        ..start();
      _fallDeadlineMs = remaining;
    } else if (_fallClock.elapsedMilliseconds + remaining < _fallDeadlineMs) {
      _fallDeadlineMs = _fallClock.elapsedMilliseconds + remaining;
    }
    _fallCountdown = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      if (!mounted || _incident?.fallPrompt == null) {
        timer.cancel();
        return;
      }
      setState(() {});
      if (_fallSeconds == 0) timer.cancel();
    });
  }

  @override
  void initState() {
    super.initState();
    _actor = widget.fixedActor ?? widget.initialActor;
    WidgetsBinding.instance.addObserver(this);
    _request();
    _refresh = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _request(quiet: true),
    );
  }

  @override
  void dispose() {
    _refresh.cancel();
    _fallCountdown?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(HospitalEmulatorDemoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) unawaited(_request());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _requestPendingLocation();
  }

  bool get _canRequestLocation =>
      _actor == 'patient' &&
      widget.active &&
      !_busy &&
      _incident?.locationStatus != null &&
      _incident?.locationStatus != 'captured' &&
      _incident?.monitoringStatus == null &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void _requestPendingLocation() {
    final incident = _incident;
    if (_canRequestLocation &&
        incident != null &&
        incident.locationStatus == 'pending' &&
        !_locationResults.containsKey((incident.runId, incident.id))) {
      unawaited(_request(action: 'location'));
    }
  }

  Future<void> _setMonitoring(String runId, {required bool start}) async {
    final incident = _incident;
    final continuousBle = incident?.continuousBleAvailable == true;
    final durableStop =
        !start && continuousBle && incident?.monitoringStatus != 'triggered';
    setState(() {
      _startingMonitoring = true;
      _monitoringMessage = null;
    });
    String? message;
    _Incident? stoppedIncident;
    try {
      if (durableStop) {
        final response = await _post({
          'action': 'monitoring_stop',
          'runId': runId,
        });
        if (response.redirected || response.statusCode != 200) {
          throw const FormatException('Stop was not confirmed');
        }
        final stopped = _Incident.decode(response.bodyBytes);
        if (stopped.runId != runId ||
            stopped.id != incident?.id ||
            stopped.monitoringStatus != 'stopped') {
          throw const FormatException('Stop was not confirmed');
        }
        if (!mounted) return;
        _requestVersion++;
        stoppedIncident = stopped;
      }
      await _locationChannel
          .invokeMethod<void>(start ? 'startMonitoring' : 'stopMonitoring', {
            'runId': runId,
            if (start && continuousBle) 'continuousBle': true,
            if (widget.monitoringOwnerUid != null)
              'ownerUid': widget.monitoringOwnerUid,
          });
      message = start ? null : 'Monitoring stopped on this phone.';
    } on PlatformException catch (error) {
      message = error.message ?? 'Android could not change monitoring.';
    } on MissingPluginException {
      message = 'Monitoring is available in the Android demo APK.';
    } catch (_) {
      message =
          'Could not confirm Stop. Check monitoring status and try again.';
    }
    if (!mounted) return;
    setState(() {
      _startingMonitoring = false;
      _monitoringMessage = message;
      if (stoppedIncident != null) {
        _incident = stoppedIncident;
        _updateFallCountdown(null, Duration.zero);
      }
    });
  }

  Future<PushBridgeResponse> _post(Map<String, Object?> body) {
    if (widget.authenticatedSend case final send?) {
      return send(Map<String, Object?>.from(body)..remove('actor'));
    }
    return widget.transport.send(
      PushBridgeRequest(
        url: _endpoint,
        headers: const {'Content-Type': 'application/json'},
        body: utf8.encode(jsonEncode(body)),
        timeout: const Duration(seconds: 5),
        maxResponseBytes: 65536,
      ),
    );
  }

  Future<void> _openDirectory(String runId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => HospitalEmulatorDirectoryPage(
          readable: widget.hospitalDashboard,
          send: (body) async {
            final response = await _post({...body, 'runId': runId});
            if (response.redirected || response.statusCode != 200) {
              throw StateError('Directory request refused');
            }
            return jsonDecode(utf8.decode(response.bodyBytes))
                as Map<String, dynamic>;
          },
        ),
      ),
    );
    if (mounted) await _request();
  }

  Future<void> _request({
    String? actor,
    String action = 'view',
    String? fallDecision,
    bool quiet = false,
  }) async {
    if (!widget.active || _busy || (quiet && _refreshing)) return;
    if (quiet && _handoffRecorded) return;
    final incident = _incident;
    final runId = incident?.runId;
    final prompt = incident?.fallPrompt;
    if (fallDecision != null && (prompt == null || _fallSeconds == 0)) return;
    if (action != 'view' && runId == null) return;
    if (action == 'location' && !_canRequestLocation) return;
    if (quiet) {
      _refreshing = true;
    } else {
      _requestVersion++;
      setState(() {
        _actor = actor ?? _actor;
        _incident = null;
        _message = null;
        _busy = true;
        _handoffRecorded = false;
      });
    }
    final version = _requestVersion;
    final requestedActor = _actor;
    _Incident? result;
    String? error;
    bool handedOff = false;
    final started = Stopwatch()..start();
    try {
      Map<String, Object?>? location;
      if (action == 'location' && incident != null) {
        final key = (incident.runId, incident.id);
        location = _locationResults[key];
        if (location == null) {
          try {
            location = await _locationChannel.invokeMapMethod<String, Object?>(
              'currentLocation',
            );
          } on PlatformException {
            location = null;
          } on MissingPluginException {
            location = null;
          }
          location ??= {'status': 'unavailable'};
          if (!mounted) return;
          _locationResults[key] = location;
        }
      }
      final response = await _post({
        'action': action,
        'actor': requestedActor,
        if (action != 'view') 'runId': runId,
        'location': ?location,
        if (fallDecision != null) ...{
          'decision': fallDecision,
          'confirmationId': prompt!.id,
        },
      });
      if (!response.redirected && response.statusCode == 200) {
        result = _Incident.decode(response.bodyBytes);
        if (action != 'view' &&
            (result.runId != runId || result.id != incident?.id)) {
          throw const FormatException('Run changed');
        }
        if (action == 'unable_to_respond') {
          final recorded = result.recordedResponse;
          if (recorded?.hospitalId != requestedActor ||
              recorded?.status != 'unable_to_respond') {
            throw const FormatException('Missing hospital response');
          }
          error = widget.authenticatedSend != null
              ? 'Unable to Respond recorded. Access to this incident is now closed; routing continues automatically.'
              : result.assignedHospital == null
              ? 'Unable to Respond recorded. No eligible hospital has accepted the incident.'
              : 'Unable to Respond recorded. The incident was offered to the next eligible hospital.';
          handedOff = true;
          result = null;
        } else if (requestedActor != 'admin' &&
            requestedActor != 'patient' &&
            result.assignedHospital != requestedActor) {
          throw const FormatException('Unexpected hospital');
        }
      } else {
        error = switch (response.statusCode) {
          403 => 'Access denied for this demo hospital.',
          409 => 'The demo state changed. Reload and check the incident.',
          _ => 'Demo unavailable. Check the local backend and reload.',
        };
      }
    } catch (_) {
      result = null;
      error = 'Demo unavailable. Check the local backend and reload.';
    }
    if (quiet) _refreshing = false;
    if (!mounted || version != _requestVersion) return;
    setState(() {
      _incident = result;
      _updateFallCountdown(result?.fallPrompt, started.elapsed);
      if (result?.locationStatus != null) _showPatient = true;
      if (result != null) {
        final options = result.hospitalOptions;
        _hospitalNames = options == null
            ? {'city': _actors['city']!, 'riverside': _actors['riverside']!}
            : {
                for (final option in options)
                  option['id'] as String: option['name'] as String,
              };
        _eligibleHospitals = options == null
            ? {'city', 'riverside'}
            : {
                for (final option in options)
                  if (option['eligible'] == true) option['id'] as String,
              };
      }
      _message = error;
      _handoffRecorded = handedOff;
      _busy = false;
    });
    if (fallDecision == 'IM_OK' && result != null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Response recorded. The fall alert was dismissed.'),
        ),
      );
    }
    _requestPendingLocation();
  }

  Future<void> _openPatientMap(Map<String, dynamic> location) async {
    try {
      await _locationChannel.invokeMethod<void>('openIncidentLocation', {
        'latitude': location['latitude'],
        'longitude': location['longitude'],
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _message = error.message ?? 'Could not open Maps.');
      }
    } on MissingPluginException {
      if (mounted) {
        setState(() => _message = 'Maps opening is available on Android.');
      }
    }
  }

  String _dashboardTime(BuildContext context, String value) {
    final parsed = DateTime.tryParse(value)?.toLocal();
    if (parsed == null) return 'Time unavailable';
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatCompactDate(parsed)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(parsed), alwaysUse24HourFormat: true)}';
  }

  Widget _dashboardPanel(
    BuildContext context, {
    required String title,
    required IconData icon,
    required List<Widget> children,
    bool attention = false,
    SummaryTone tone = SummaryTone.neutral,
  }) {
    return SummaryPanel(
      title: title,
      icon: icon,
      tone: attention ? SummaryTone.urgent : tone,
      children: children,
    );
  }

  Widget _fallConfirmation(BuildContext context) => ListView(
    key: const ValueKey('patient-fall-confirmation'),
    padding: const EdgeInsets.all(20),
    children: [
      const SizedBox(height: 12),
      SummaryPanel(
        title: 'Possible fall detected',
        tone: SummaryTone.urgent,
        icon: Icons.warning_amber_rounded,
        children: [
          Text(
            'Are you okay?',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            _fallSeconds > 0
                ? 'Respond in $_fallSeconds seconds.'
                : 'Time is up. Checking the emergency status…',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ],
      ),
      OutlinedButton(
        onPressed: _busy || _fallSeconds == 0
            ? null
            : () => _request(action: 'respond_to_fall', fallDecision: 'IM_OK'),
        child: const Text('I am okay'),
      ),
      const SizedBox(height: 8),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.statusDisconnectedTitle,
        ),
        onPressed: _busy || _fallSeconds == 0
            ? null
            : () => _request(
                action: 'respond_to_fall',
                fallDecision: 'CALL_FOR_HELP',
              ),
        child: const Text('Call for emergency'),
      ),
      const SizedBox(height: 16),
      const SummaryPanel(
        title: 'If the timer runs out',
        tone: SummaryTone.caution,
        children: [Text('EFRPS will record a no-response emergency.')],
      ),
    ],
  );

  Widget _patientDashboard(BuildContext context, _Incident? incident) {
    if (incident?.fallPrompt != null) return _fallConfirmation(context);
    final emergency =
        incident != null &&
        (incident.monitoringStatus == 'triggered' ||
            incident.monitoringStatus == null);
    final ended = incident?.monitoringSessionExpired == true && !emergency;
    final unlocated =
        incident != null &&
        const [
          'unavailable',
          'permission_denied',
        ].contains(incident.locationStatus) &&
        const [
          'timeout',
          'locked_phone',
          'foreground_phone',
        ].contains(incident.monitoringLocationSource);
    final unanswered =
        emergency &&
        incident.monitoringSessionExpired &&
        (incident.noHospitalAccepted || unlocated) &&
        incident.assignedHospital == null &&
        incident.acknowledgedAt == null &&
        incident.preparingAt == null &&
        incident.dispatchedAt == null;
    final sessionStopped = incident?.monitoringStatus == 'stopped';
    final stopped =
        sessionStopped ||
        _monitoringMessage == 'Monitoring stopped on this phone.' && !emergency;
    final locationReady = incident?.monitoringLocationStatus == 'available';
    final monitoringActive =
        !emergency &&
        !ended &&
        !stopped &&
        incident?.monitoringStatus == 'ready';
    final title = incident == null
        ? (_busy ? 'Checking monitoring' : 'Monitoring unavailable')
        : unanswered
        ? (unlocated
              ? 'Session ended without incident location'
              : 'Session ended without Hospital acceptance')
        : emergency
        ? 'Emergency response active'
        : ended
        ? 'Session ended'
        : stopped
        ? 'Monitoring stopped'
        : incident.monitoringStatus == 'waiting'
        ? 'Ready to start'
        : locationReady
        ? 'Monitoring ready'
        : 'Location unavailable';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.dashboardHeader != null) widget.dashboardHeader!,
        if (_busy) const LinearProgressIndicator(),
        _dashboardPanel(
          context,
          title: title,
          tone: monitoringActive && locationReady
              ? SummaryTone.positive
              : SummaryTone.neutral,
          icon: emergency
              ? Icons.notification_important_outlined
              : Icons.health_and_safety_outlined,
          attention:
              emergency ||
              (incident == null
                  ? !_busy
                  : !locationReady && incident.monitoringStatus == 'ready'),
          children: [
            Text(
              incident == null
                  ? (_message ?? 'Checking current monitoring status.')
                  : unanswered
                  ? (unlocated
                        ? 'Current incident location was unavailable. You can prepare a new session; this incident stays in history.'
                        : 'No Hospital accepted this demo incident. You can prepare a new session; this incident stays in history.')
                  : emergency
                  ? 'Your emergency is being tracked below.'
                  : ended
                  ? 'Prepare a new session when you are ready to monitor again.'
                  : stopped
                  ? 'Stopped on this phone. Start monitoring to check location again.'
                  : incident.monitoringStatus == 'waiting'
                  ? 'Start monitoring to check your current location.'
                  : locationReady
                  ? 'Monitoring is active. Keep location enabled.'
                  : 'Monitoring is active. Hospitals wait for a current location; Caretaker and family alerts remain enabled.',
            ),
            if (_monitoringMessage != null && !stopped)
              Text(_monitoringMessage!),
          ],
        ),
        if (emergency)
          _dashboardPanel(
            context,
            title: 'Active emergency',
            icon: Icons.emergency_outlined,
            attention: true,
            children: [
              Text(
                incident.reason,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Assigned hospital: ${_hospitalNames[incident.assignedHospital] ?? (incident.assignedHospital == null ? 'Unassigned' : 'Assigned hospital')}',
              ),
              Text(
                incident.dispatchedAt != null
                    ? 'Hospital reported: Ambulance Dispatched'
                    : incident.preparingAt != null
                    ? 'Hospital reported: Preparing Response'
                    : incident.acknowledgedAt != null
                    ? 'Hospital reported: Acknowledged'
                    : 'Waiting for hospital response',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (incident.dispatchedAt != null) ...[
                Text(
                  'Reported dispatch: ${_dashboardTime(context, incident.dispatchedAt!)}',
                ),
                const Text(
                  'This hospital report does not confirm vehicle arrival.',
                ),
              ] else if (incident.preparingAt != null)
                Text(
                  'Updated: ${_dashboardTime(context, incident.preparingAt!)}',
                )
              else if (incident.acknowledgedAt != null)
                Text(
                  'Updated: ${_dashboardTime(context, incident.acknowledgedAt!)}',
                ),
              if (incident.noHospitalAccepted)
                const Text(
                  'No hospital has accepted this incident. Hospital response is unconfirmed.',
                ),
              for (final hospital in incident.noResponseHospitals)
                Text(
                  '${_hospitalNames[hospital] ?? 'Previous hospital'}: No response',
                ),
              if (incident.responseDeadline != null)
                Text(
                  'Hospital response due: ${_dashboardTime(context, incident.responseDeadline!)}',
                ),
              const SizedBox(height: 8),
              Text(
                incident.locationStatus == 'captured'
                    ? 'Incident location received.'
                    : incident.locationStatus == 'permission_denied'
                    ? 'Location permission denied. Hospital notification is paused.'
                    : 'Location unavailable. Hospital notification waits for a current location.',
              ),
              if (incident.patientLocation case final location?)
                OutlinedButton.icon(
                  onPressed: () => _openPatientMap(location),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Open patient location in Maps'),
                ),
            ],
          ),
        if (incident != null && incident.monitoringStatus != null) ...[
          if (!emergency &&
              !ended &&
              !sessionStopped &&
              (!monitoringActive || !locationReady))
            FilledButton.icon(
              onPressed: _startingMonitoring
                  ? null
                  : () => _setMonitoring(incident.runId, start: true),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start monitoring'),
            ),
          if (monitoringActive ||
              (emergency && incident.locationStatus != 'captured'))
            OutlinedButton(
              onPressed: _startingMonitoring
                  ? null
                  : () => _setMonitoring(incident.runId, start: false),
              child: const Text('Stop monitoring'),
            ),
          if ((sessionStopped ||
                  ended ||
                  unanswered ||
                  incident.dispatchedAt != null) &&
              widget.onPrepareNextSession != null)
            FilledButton(
              onPressed: _busy || _startingMonitoring
                  ? null
                  : widget.onPrepareNextSession,
              child: const Text('Prepare next demo session'),
            ),
          if (!emergency && !locationReady && !stopped)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                'Location is required before monitoring can start. If location is lost later, hospital notification pauses while Caretaker and family alerts remain enabled.',
              ),
            ),
        ],
        if (widget.dashboardActions case final actions?) ...[
          const SizedBox(height: 8),
          actions(context, monitoringActive),
        ],
        if (incident != null)
          Card(
            child: ExpansionTile(
              key: ValueKey(
                'patient-details-${widget.monitoringOwnerUid}-${incident.runId}-${incident.id}',
              ),
              title: const Text('Details'),
              subtitle: const Text(
                'Account, session and saved incident information',
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.dashboardDetails != null) widget.dashboardDetails!,
                SelectableText('Incident: ${incident.id}'),
                Text(
                  '${emergency ? 'Emergency' : 'Prepared demo outcome'}: ${incident.reason}',
                ),
                if (incident.assignedHospital != null)
                  SelectableText('Hospital ID: ${incident.assignedHospital}'),
                if (incident.acknowledgedAt != null)
                  SelectableText('Acknowledged at ${incident.acknowledgedAt}'),
                if (incident.preparingAt != null)
                  SelectableText(
                    'Preparing Response saved at ${incident.preparingAt}',
                  ),
                if (incident.dispatchedAt != null)
                  SelectableText(
                    'Hospital-reported Ambulance Dispatched at ${incident.dispatchedAt}',
                  ),
                for (final response in incident.responseHistory)
                  SelectableText(
                    '${response.hospitalId}: ${response.label} — ${response.recordedAt} (hospital-reported)',
                  ),
                if (incident.patientLocation case final location?) ...[
                  SelectableText(
                    'Patient location: ${location['latitude']}, ${location['longitude']}',
                  ),
                  Text('Location accuracy: ${location['accuracyM']} m'),
                ],
                if (incident.locationReceivedAt != null)
                  Text(
                    'Location received (UTC): ${incident.locationReceivedAt}',
                  ),
              ],
            ),
          ),
        if (widget.dashboardActions == null)
          OutlinedButton(
            onPressed: _busy ? null : () => _request(),
            child: const Text('Refresh monitoring status'),
          ),
      ],
    );
  }

  Widget _hospitalDashboard(BuildContext context, _Incident? incident) {
    final admin = _actor == 'admin';
    final emergency =
        incident != null &&
        (incident.monitoringStatus == null ||
            incident.monitoringStatus == 'triggered');
    final canRespond = emergency && _actor == incident.assignedHospital;
    return Scaffold(
      appBar: AppBar(
        title: Text(admin ? 'Emergency overview' : 'Emergency details'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.accountLabel != null) Text(widget.accountLabel!),
          if (_busy) const LinearProgressIndicator(),
          if (_message != null) Text(_message!),
          if (incident == null && _busy)
            const Text('Checking emergency access…'),
          if (incident != null) ...[
            if (admin && incident.hospitalOptions != null)
              FilledButton.icon(
                onPressed: () => _openDirectory(incident.runId),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Manage hospital registrations'),
              ),
            _dashboardPanel(
              context,
              title: emergency ? incident.reason : 'Prepared demo case',
              icon: Icons.emergency_outlined,
              tone: emergency ? SummaryTone.urgent : SummaryTone.neutral,
              children: [
                Text(
                  'Assigned hospital: ${_hospitalNames[incident.assignedHospital] ?? (incident.assignedHospital == null ? 'Unassigned' : 'Assigned hospital')}',
                ),
              ],
            ),
            _dashboardPanel(
              context,
              title: 'Hospital response',
              icon: Icons.local_hospital_outlined,
              tone: incident.acknowledgedAt == null
                  ? SummaryTone.neutral
                  : SummaryTone.positive,
              children: [
                Text(
                  incident.dispatchedAt != null
                      ? 'Ambulance Dispatched'
                      : incident.preparingAt != null
                      ? 'Preparing Response'
                      : incident.acknowledgedAt != null
                      ? 'Acknowledged'
                      : emergency
                      ? 'Awaiting response'
                      : 'Monitoring has not triggered an emergency.',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (incident.dispatchedAt != null) ...[
                  Text(
                    'Dispatch reported: ${_dashboardTime(context, incident.dispatchedAt!)}',
                  ),
                  const Text(
                    'This hospital report does not confirm vehicle arrival.',
                  ),
                ] else if (incident.preparingAt != null)
                  Text(
                    'Response saved: ${_dashboardTime(context, incident.preparingAt!)}',
                  )
                else if (incident.acknowledgedAt != null)
                  Text(
                    'Acknowledged: ${_dashboardTime(context, incident.acknowledgedAt!)}',
                  ),
                if (incident.responseDeadline != null)
                  Text(
                    'Response due: ${_dashboardTime(context, incident.responseDeadline!)}',
                  ),
                if (incident.noHospitalAccepted)
                  const Text(
                    'No hospital has accepted this incident. Hospital response is unconfirmed.',
                  ),
                for (final hospital in incident.noResponseHospitals)
                  Text(
                    '${_hospitalNames[hospital] ?? 'Previous hospital'}: No response',
                  ),
              ],
            ),
            if (canRespond && incident.dispatchedAt == null)
              _dashboardPanel(
                context,
                title: incident.acknowledgedAt == null
                    ? 'Acknowledge emergency'
                    : 'Record response update',
                icon: Icons.local_hospital_outlined,
                children: [
                  if (incident.acknowledgedAt == null)
                    const Text(
                      'Acknowledge that your hospital has received the case for review.',
                    ),
                  const SizedBox(height: 8),
                  if (incident.acknowledgedAt == null)
                    FilledButton(
                      onPressed: () => _request(action: 'acknowledge'),
                      child: const Text('Acknowledge incident'),
                    ),
                  if (incident.acknowledgedAt != null &&
                      incident.preparingAt == null)
                    FilledButton(
                      onPressed: () => _request(action: 'prepare'),
                      child: const Text('Save Preparing Response'),
                    ),
                  if (incident.acknowledgedAt != null)
                    FilledButton(
                      onPressed: () => _request(action: 'ambulance_dispatched'),
                      child: const Text('Record Ambulance Dispatched'),
                    ),
                  OutlinedButton(
                    onPressed: () => _request(action: 'unable_to_respond'),
                    child: const Text('Unable to Respond'),
                  ),
                ],
              ),
            if (admin)
              const Text(
                'Response actions are available only to the assigned Hospital. Routing is automatic.',
              ),
            _dashboardPanel(
              context,
              title: 'Patient location',
              icon: Icons.location_on_outlined,
              children: [
                if (incident.patientLocation case final location?) ...[
                  const Text('Incident location received.'),
                  Text('Location accuracy: ${location['accuracyM']} m'),
                  FilledButton.icon(
                    onPressed: () => _openPatientMap(location),
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Open patient location in Maps'),
                  ),
                ] else
                  const Text('Waiting for the patient’s current location.'),
              ],
            ),
            Card(
              child: ExpansionTile(
                key: ValueKey(
                  'hospital-case-details-$_actor-${incident.runId}-${incident.id}',
                ),
                title: const Text('Case details'),
                subtitle: const Text(
                  'References and exact saved response times',
                ),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  SelectableText('Incident: ${incident.id}'),
                  SelectableText('Session run: ${incident.runId}'),
                  if (incident.assignedHospital != null)
                    SelectableText('Hospital ID: ${incident.assignedHospital}'),
                  if (incident.acknowledgedAt != null)
                    SelectableText(
                      'Acknowledged at ${incident.acknowledgedAt}',
                    ),
                  if (incident.preparingAt != null)
                    SelectableText(
                      'Preparing Response saved at ${incident.preparingAt}',
                    ),
                  if (incident.dispatchedAt != null)
                    SelectableText(
                      'Hospital-reported Ambulance Dispatched at ${incident.dispatchedAt}',
                    ),
                  for (final response in incident.responseHistory)
                    Text(
                      '${_hospitalNames[response.hospitalId] ?? response.hospitalId}: ${response.label} — ${response.recordedAt} (hospital-reported)',
                    ),
                  if (incident.patientLocation case final location?)
                    SelectableText(
                      'Patient location: ${location['latitude']}, ${location['longitude']}',
                    ),
                  if (incident.locationReceivedAt != null)
                    Text(
                      'Location received (UTC): ${incident.locationReceivedAt}',
                    ),
                ],
              ),
            ),
          ],
          OutlinedButton(
            onPressed: _busy ? null : () => _request(),
            child: const Text('Reload emergency'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final incident = _incident;
    if (widget.patientDashboard) return _patientDashboard(context, incident);
    if (widget.hospitalDashboard) return _hospitalDashboard(context, incident);
    final actors = {
      'admin': _actors['admin']!,
      if (_showPatient) 'patient': _actors['patient']!,
      for (final hospital in _hospitalNames.entries)
        if (_eligibleHospitals.contains(hospital.key) ||
            hospital.key == incident?.assignedHospital ||
            hospital.key == _actor)
          hospital.key: hospital.value,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.authenticatedSend == null
              ? 'Hospital / Admin emulator demo'
              : widget.patientOnly
              ? 'Patient monitoring'
              : 'Hospital / Admin account',
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              widget.authenticatedSend == null
                  ? 'Fictional roles and a simulated fall. Updates are saved in the local Firestore emulator.'
                  : widget.patientOnly
                  ? 'Real Patient login; monitoring and caretaker link use local demo data.'
                  : 'Real Firebase login; roles, hospital bindings and synthetic incidents use the local emulator.',
            ),
            if (widget.accountLabel != null) Text(widget.accountLabel!),
            const SizedBox(height: 16),
            if (widget.authenticatedSend == null)
              Wrap(
                spacing: 8,
                children: [
                  for (final actor in actors.entries.where(
                    (actor) => !widget.patientOnly || actor.key == 'patient',
                  ))
                    ChoiceChip(
                      label: Text(actor.value),
                      selected: _actor == actor.key,
                      onSelected: _busy
                          ? null
                          : (selected) {
                              if (selected) _request(actor: actor.key);
                            },
                    ),
                ],
              ),
            const SizedBox(height: 16),
            if (_busy) const LinearProgressIndicator(),
            if (_message case final message?) Text(message),
            if (incident != null) ...[
              if (_actor == 'admin' && incident.hospitalOptions != null)
                OutlinedButton(
                  onPressed: () => _openDirectory(incident.runId),
                  child: const Text('Manage hospital registrations'),
                ),
              SelectableText('Incident: ${incident.id}'),
              if (incident.monitoringStatus == null ||
                  incident.monitoringStatus == 'triggered')
                Text('Emergency: ${incident.reason}'),
              if (incident.monitoringStatus case final status?)
                Text(
                  incident.monitoringSessionExpired
                      ? 'Monitoring session ended. Prepare a fresh demo run.'
                      : switch (status) {
                          'waiting' => 'Waiting for monitoring to start.',
                          'ready' =>
                            incident.monitoringLocationStatus == 'available'
                                ? 'Monitoring ready. Lock the phone, then trigger the demo fall.'
                                : 'Monitoring active with location unavailable.',
                          _ => 'Demo fall triggered.',
                        },
                ),
              if (_actor == 'patient' && incident.monitoringStatus != null) ...[
                if (_monitoringMessage case final message?) Text(message),
                if (incident.locationStatus != 'captured' &&
                    incident.monitoringLocationStatus != 'available')
                  const Text(
                    'Location unavailable. Hospitals cannot be notified until a current '
                    'location is received. Caretaker and family alerts remain enabled.',
                  ),
                if (incident.monitoringStatus != 'triggered')
                  FilledButton(
                    onPressed:
                        _startingMonitoring || incident.monitoringSessionExpired
                        ? null
                        : () => _setMonitoring(incident.runId, start: true),
                    child: const Text('Start monitoring'),
                  ),
                if (incident.locationStatus != 'captured')
                  OutlinedButton(
                    onPressed: _startingMonitoring
                        ? null
                        : () => _setMonitoring(incident.runId, start: false),
                    child: const Text('Stop monitoring'),
                  ),
              ],
              if (incident.monitoringLocationSource case final source?)
                Text(
                  source == 'locked_phone'
                      ? 'Location result received from the locked phone.'
                      : 'No location result received before the timeout.',
                ),
              if (incident.locationStatus case final status?)
                Text(switch (status) {
                  'pending' => 'Waiting for patient location.',
                  'captured' => 'Device location received.',
                  'permission_denied' =>
                    'Location permission denied. Hospital notification is paused.',
                  _ => 'Location unavailable. Hospital notification is paused.',
                }),
              if (_actor == 'patient' &&
                  incident.monitoringStatus == null &&
                  incident.locationStatus != 'captured' &&
                  _locationResults.containsKey((incident.runId, incident.id)))
                FilledButton(
                  onPressed: () {
                    _locationResults.remove((incident.runId, incident.id));
                    _request(action: 'location');
                  },
                  child: const Text('Retry patient location'),
                ),
              if (incident.patientLocation case final location?) ...[
                SelectableText(
                  'Patient location: ${location['latitude']}, ${location['longitude']}',
                ),
                Text('Location accuracy: ${location['accuracyM']} m'),
                if (incident.locationReceivedAt case final receivedAt?)
                  Text('Location received (UTC): $receivedAt'),
                OutlinedButton(
                  onPressed: () => _openPatientMap(location),
                  child: const Text('Open patient location in Maps'),
                ),
              ],
              Text(
                'Assigned hospital: '
                '${_hospitalNames[incident.assignedHospital] ?? incident.assignedHospital ?? 'Unassigned'}',
              ),
              if (incident.responseDeadline case final deadline?)
                Text('Response deadline (UTC): $deadline'),
              if (incident.noHospitalAccepted)
                const Text(
                  'No hospital has accepted this incident. Hospital response is unconfirmed.',
                ),
              for (final hospital in incident.noResponseHospitals)
                Text('${_hospitalNames[hospital] ?? hospital}: No response'),
              const SizedBox(height: 12),
              Text(
                incident.acknowledgedAt == null
                    ? 'Not acknowledged'
                    : 'Acknowledged at ${incident.acknowledgedAt}',
              ),
              Text(
                incident.preparingAt == null
                    ? 'No response update saved'
                    : 'Preparing Response saved at ${incident.preparingAt}',
              ),
              if (incident.dispatchedAt case final dispatchedAt?)
                Text('Hospital-reported Ambulance Dispatched at $dispatchedAt'),
              if (incident.dispatchedAt != null)
                const Text(
                  'This hospital report does not confirm vehicle arrival.',
                ),
              for (final response in incident.responseHistory)
                Text(
                  '${_hospitalNames[response.hospitalId] ?? response.hospitalId}: '
                  '${response.label} — ${response.recordedAt} (hospital-reported)',
                ),
              const SizedBox(height: 12),
              if (_actor == incident.assignedHospital &&
                  incident.acknowledgedAt == null)
                FilledButton(
                  onPressed: () => _request(action: 'acknowledge'),
                  child: const Text('Acknowledge incident'),
                ),
              if (_actor == incident.assignedHospital &&
                  incident.acknowledgedAt != null &&
                  incident.preparingAt == null &&
                  incident.dispatchedAt == null)
                FilledButton(
                  onPressed: () => _request(action: 'prepare'),
                  child: const Text('Save Preparing Response'),
                ),
              if (_actor == incident.assignedHospital &&
                  incident.dispatchedAt == null) ...[
                if (incident.acknowledgedAt != null)
                  FilledButton(
                    onPressed: () => _request(action: 'ambulance_dispatched'),
                    child: Text(
                      'Record ${HospitalResponseStatus.ambulanceDispatched.label}',
                    ),
                  ),
                OutlinedButton(
                  onPressed: () => _request(action: 'unable_to_respond'),
                  child: Text(HospitalResponseStatus.unableToRespond.label),
                ),
              ],
            ],
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _busy ? null : () => _request(),
              child: const Text('Reload from emulator'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FallPrompt {
  const _FallPrompt(this.id, this.remainingMs);

  factory _FallPrompt.decode(Object? value) {
    if (value is! Map ||
        value['id'] is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(value['id'] as String) ||
        value['remainingMs'] is! int ||
        (value['remainingMs'] as int) < 1 ||
        (value['remainingMs'] as int) > 20000) {
      throw const FormatException('Invalid fall confirmation');
    }
    return _FallPrompt(value['id'] as String, value['remainingMs'] as int);
  }

  final String id;
  final int remainingMs;
}

class _Incident {
  const _Incident({
    required this.runId,
    required this.id,
    required this.reason,
    required this.assignedHospital,
    required this.acknowledgedAt,
    required this.preparingAt,
    required this.dispatchedAt,
    required this.responseHistory,
    required this.recordedResponse,
    required this.responseDeadline,
    required this.noResponseHospitals,
    required this.noHospitalAccepted,
    required this.locationStatus,
    required this.hospitalOptions,
    required this.monitoringStatus,
    required this.monitoringLocationSource,
    required this.monitoringLocationStatus,
    required this.monitoringSessionExpired,
    required this.continuousBleAvailable,
    required this.patientLocation,
    required this.locationReceivedAt,
    required this.fallPrompt,
  });

  static _Incident decode(List<int> bytes) {
    final body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final runId = body['runId'] as String;
    final id = body['incidentId'] as String;
    final hospital = body['assignedHospital'] as String?;
    final acknowledgedAt = body['acknowledgedAt'] as String?;
    final preparingAt = body['preparingAt'] as String?;
    final dispatchedAt = body['dispatchedAt'] as String?;
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(runId) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(id) ||
        (hospital != null &&
            !RegExp(
              r'^(city|riverside|hreg-[a-z0-9-]{1,80})$',
            ).hasMatch(hospital)) ||
        ((preparingAt != null || dispatchedAt != null) &&
            acknowledgedAt == null)) {
      throw const FormatException('Invalid demo incident');
    }
    return _Incident(
      runId: runId,
      id: id,
      reason: switch (body['emergencyReason']) {
        'AWAITING_SENSOR_EVENT'
            when const [
              'waiting',
              'ready',
              'stopped',
            ].contains(body['monitoringStatus']) =>
          'Awaiting sensor event',
        'EMERGENCY_USER_REQUESTED' => 'Help requested',
        'EMERGENCY_NO_RESPONSE' => 'No response',
        _ => throw const FormatException('Invalid emergency reason'),
      },
      assignedHospital: hospital,
      acknowledgedAt: acknowledgedAt,
      preparingAt: preparingAt,
      dispatchedAt: dispatchedAt,
      responseHistory: [
        for (final entry
            in (body['responseHistory'] as List<dynamic>? ?? const []))
          _HospitalResponse.decode(entry as Map<String, dynamic>),
      ],
      recordedResponse: body['recordedResponse'] == null
          ? null
          : _HospitalResponse.decode(
              body['recordedResponse'] as Map<String, dynamic>,
            ),
      responseDeadline: body['responseDeadline'] as String?,
      noResponseHospitals:
          (body['noResponseHospitals'] as List<dynamic>?)?.cast<String>() ??
          const [],
      noHospitalAccepted: body['dispatchStatus'] == 'no_hospital_accepted',
      locationStatus: body['locationStatus'] as String?,
      hospitalOptions: (body['hospitalOptions'] as List<dynamic>?)
          ?.cast<Map<String, dynamic>>(),
      monitoringStatus: body['monitoringStatus'] as String?,
      monitoringLocationSource: body['monitoringLocationSource'] as String?,
      monitoringLocationStatus: body['monitoringLocationStatus'] as String?,
      monitoringSessionExpired: body['monitoringSessionExpired'] == true,
      continuousBleAvailable: body['continuousBleAvailable'] == true,
      patientLocation: body['patientLocation'] as Map<String, dynamic>?,
      locationReceivedAt: body['locationReceivedAt'] as String?,
      fallPrompt: body['fallConfirmation'] == null
          ? null
          : _FallPrompt.decode(body['fallConfirmation']),
    );
  }

  final String runId;
  final String id;
  final String reason;
  final String? assignedHospital;
  final String? acknowledgedAt;
  final String? preparingAt;
  final String? dispatchedAt;
  final List<_HospitalResponse> responseHistory;
  final _HospitalResponse? recordedResponse;
  final String? responseDeadline;
  final List<String> noResponseHospitals;
  final bool noHospitalAccepted;
  final String? locationStatus;
  final List<Map<String, dynamic>>? hospitalOptions;
  final String? monitoringStatus;
  final String? monitoringLocationSource;
  final String? monitoringLocationStatus;
  final bool monitoringSessionExpired;
  final bool continuousBleAvailable;
  final Map<String, dynamic>? patientLocation;
  final String? locationReceivedAt;
  final _FallPrompt? fallPrompt;
}

class _HospitalResponse {
  const _HospitalResponse(this.hospitalId, this.status, this.recordedAt);

  factory _HospitalResponse.decode(Map<String, dynamic> body) {
    final hospital = body['hospitalId'] as String;
    final status = body['status'] as String;
    final recordedAt = body['recordedAt'] as String;
    if (!RegExp(
          r'^(city|riverside|hreg-[a-z0-9-]{1,80})$',
        ).hasMatch(hospital) ||
        !const [
          'acknowledged',
          'preparing_response',
          'unable_to_respond',
          'ambulance_dispatched',
        ].contains(status) ||
        DateTime.tryParse(recordedAt) == null) {
      throw const FormatException('Invalid hospital response');
    }
    return _HospitalResponse(hospital, status, recordedAt);
  }

  final String hospitalId;
  final String status;
  final String recordedAt;
  String get label => switch (status) {
    'acknowledged' => HospitalResponseStatus.acknowledged.label,
    'preparing_response' => HospitalResponseStatus.preparingResponse.label,
    'unable_to_respond' => HospitalResponseStatus.unableToRespond.label,
    _ => HospitalResponseStatus.ambulanceDispatched.label,
  };
}
