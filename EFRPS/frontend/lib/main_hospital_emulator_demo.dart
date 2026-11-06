import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/push/io_push_bridge_transport.dart';
import 'core/push/push_bridge_transport.dart';
import 'core/theme/app_theme.dart';

const _actors = {
  'admin': 'Admin',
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
    home: _WorkflowPage(transport: transport),
  );
}

class _WorkflowPage extends StatefulWidget {
  const _WorkflowPage({required this.transport});
  final PushBridgeTransport transport;

  @override
  State<_WorkflowPage> createState() => _WorkflowPageState();
}

class _WorkflowPageState extends State<_WorkflowPage> {
  static final _endpoint = Uri.parse('http://127.0.0.1:18274/v1/hospital-demo');

  String _actor = 'admin';
  String? _message;
  _Incident? _incident;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _request();
  }

  Future<void> _request({
    String? actor,
    String action = 'view',
    String? hospital,
  }) async {
    if (_busy) return;
    final runId = _incident?.runId;
    if (action != 'view' && runId == null) return;
    setState(() {
      _actor = actor ?? _actor;
      _incident = null;
      _message = null;
      _busy = true;
    });
    _Incident? result;
    String? error;
    try {
      final response = await widget.transport.send(
        PushBridgeRequest(
          url: _endpoint,
          headers: const {'Content-Type': 'application/json'},
          body: utf8.encode(
            jsonEncode({
              'action': action,
              'actor': _actor,
              if (action != 'view') 'runId': runId,
              'hospital': ?hospital,
            }),
          ),
          timeout: const Duration(seconds: 5),
          maxResponseBytes: 2048,
        ),
      );
      if (!response.redirected && response.statusCode == 200) {
        result = _Incident.decode(response.bodyBytes);
        if (action != 'view' && result.runId != runId) {
          throw const FormatException('Run changed');
        }
        if (_actor != 'admin' && result.assignedHospital != _actor) {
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
    if (!mounted) return;
    setState(() {
      _incident = result;
      _message = error;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final incident = _incident;
    return Scaffold(
      appBar: AppBar(title: const Text('Hospital / Admin emulator demo')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Fictional roles and a simulated fall. Updates are saved in '
              'the local Firestore emulator.',
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: [
                for (final actor in _actors.entries)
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
              SelectableText('Incident: ${incident.id}'),
              Text('Emergency: ${incident.reason}'),
              Text(
                'Assigned hospital: '
                '${_actors[incident.assignedHospital] ?? 'Unassigned'}',
              ),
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
              const SizedBox(height: 12),
              if (_actor == 'admin' && incident.assignedHospital == null)
                for (final hospital in _actors.entries.where(
                  (actor) => actor.key != 'admin',
                ))
                  FilledButton(
                    onPressed: () =>
                        _request(action: 'assign', hospital: hospital.key),
                    child: Text('Assign to ${hospital.value}'),
                  ),
              if (_actor != 'admin' && incident.acknowledgedAt == null)
                FilledButton(
                  onPressed: () => _request(action: 'acknowledge'),
                  child: const Text('Acknowledge incident'),
                ),
              if (_actor != 'admin' &&
                  incident.acknowledgedAt != null &&
                  incident.preparingAt == null)
                FilledButton(
                  onPressed: () => _request(action: 'prepare'),
                  child: const Text('Save Preparing Response'),
                ),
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

class _Incident {
  const _Incident({
    required this.runId,
    required this.id,
    required this.reason,
    required this.assignedHospital,
    required this.acknowledgedAt,
    required this.preparingAt,
  });

  static _Incident decode(List<int> bytes) {
    final body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final runId = body['runId'] as String;
    final id = body['incidentId'] as String;
    final hospital = body['assignedHospital'] as String?;
    final acknowledgedAt = body['acknowledgedAt'] as String?;
    final preparingAt = body['preparingAt'] as String?;
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(runId) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(id) ||
        (hospital != null && hospital != 'city' && hospital != 'riverside') ||
        (preparingAt != null && acknowledgedAt == null)) {
      throw const FormatException('Invalid demo incident');
    }
    return _Incident(
      runId: runId,
      id: id,
      reason: switch (body['emergencyReason']) {
        'EMERGENCY_USER_REQUESTED' => 'Help requested',
        'EMERGENCY_NO_RESPONSE' => 'No response',
        _ => throw const FormatException('Invalid emergency reason'),
      },
      assignedHospital: hospital,
      acknowledgedAt: acknowledgedAt,
      preparingAt: preparingAt,
    );
  }

  final String runId;
  final String id;
  final String reason;
  final String? assignedHospital;
  final String? acknowledgedAt;
  final String? preparingAt;
}
