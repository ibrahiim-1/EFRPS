import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';
import '../../../core/push/caretaker_hospital_response.dart';

/// Owner history only: no monitoring controls, location capture or send path.
class PatientEmergencyHistoryPage extends StatefulWidget {
  const PatientEmergencyHistoryPage({
    super.key,
    required this.uid,
    required this.client,
    required this.isCurrent,
    required this.onClose,
  });
  final String uid;
  final HospitalAccessClient client;
  final bool Function() isCurrent;
  final VoidCallback onClose;
  @override
  State<PatientEmergencyHistoryPage> createState() => _HistoryState();
}

class _HistoryState extends State<PatientEmergencyHistoryPage> {
  List<Map<String, dynamic>> _items = const [];
  Map<String, dynamic>? _detail;
  CaretakerHospitalResponse? _hospital;
  bool _busy = false, _refreshing = false;
  String? _error;
  int _serial = 0;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      final detail = _detail;
      if (_current && detail != null && !_busy && !_refreshing) {
        unawaited(_open(detail['fallDocumentId'] as String, quiet: true));
      }
    });
  }

  bool get _current => mounted && widget.isCurrent();
  @override
  void dispose() {
    _serial++;
    _timer.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _request(Map<String, Object?> body) async {
    final expected = HospitalAccessContext(
      uid: widget.uid,
      role: AccountRole.patient,
    );
    final reply = await widget.client.request(
      uid: widget.uid,
      body: body,
      expected: expected,
    );
    if (!_current ||
        reply.context.uid != widget.uid ||
        reply.context.role != AccountRole.patient ||
        reply.context.hospitalId != null) {
      throw const HospitalAccessFailure(403);
    }
    return reply.result;
  }

  static bool _keys(Map<String, dynamic> value, Set<String> keys) =>
      value.length == keys.length && value.keys.every(keys.contains);
  static String _id(Object? value) {
    if (value is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(value)) {
      throw const FormatException('Invalid incident');
    }
    return value;
  }

  static String _time(Object? value, {bool utc = false}) {
    if (value is! String ||
        DateTime.tryParse(value) == null ||
        (utc &&
            !RegExp(
              r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$',
            ).hasMatch(value))) {
      throw const FormatException('Invalid time');
    }
    return value;
  }

  static String _reason(Object? value) => switch (value) {
    'EMERGENCY_USER_REQUESTED' => 'Help requested',
    'EMERGENCY_NO_RESPONSE' => 'No response',
    _ => throw const FormatException('Invalid emergency'),
  };

  void _failed(int serial) {
    if (!_current || serial != _serial) return;
    setState(() {
      _items = const [];
      _detail = null;
      _hospital = null;
      _busy = _refreshing = false;
      _error = 'Patient history unavailable. Reload or check your account.';
    });
  }

  Future<void> _load() async {
    if (!_current) return;
    final serial = ++_serial;
    setState(() {
      _detail = null;
      _hospital = null;
      _busy = true;
      _refreshing = false;
      _error = null;
      _items = const [];
    });
    try {
      final result = await _request({'action': 'recent'});
      if (!_current || serial != _serial) return;
      if (!_keys(result, {'items', 'limit'}) ||
          result['limit'] != 20 ||
          result['items'] is! List ||
          (result['items'] as List).length > 20) {
        throw const FormatException('Invalid history');
      }
      final items = <Map<String, dynamic>>[];
      final seen = <String>{};
      String? previous;
      for (final row in result['items'] as List) {
        if (row is! Map<String, dynamic> ||
            !_keys(row, {
              'fallDocumentId',
              'reason',
              'resolvedAt',
              'publishedAt',
            }) ||
            !seen.add(_id(row['fallDocumentId']))) {
          throw const FormatException('Invalid row');
        }
        _reason(row['reason']);
        _time(row['resolvedAt']);
        final stamp = _time(row['publishedAt'], utc: true);
        if (previous != null && stamp.compareTo(previous) > 0) {
          throw const FormatException('Invalid order');
        }
        previous = stamp;
        items.add(Map.unmodifiable(row));
      }
      setState(() {
        _items = items;
        _busy = false;
      });
    } catch (_) {
      _failed(serial);
    }
  }

  Future<void> _open(String fall, {bool quiet = false}) async {
    if (!_current || quiet && (_busy || _refreshing)) return;
    final serial = quiet ? _serial : ++_serial;
    if (quiet) {
      _refreshing = true;
    } else {
      setState(() {
        _detail = null;
        _hospital = null;
        _busy = true;
        _error = null;
      });
    }
    try {
      final result = await _request({
        'action': 'read_history',
        'fallDocumentId': fall,
      });
      if (!_current || serial != _serial) return;
      if (!_keys(result, {
            'patientId',
            'fallDocumentId',
            'reason',
            'startedAt',
            'resolvedAt',
            'publishedAt',
            'hospital',
          }) ||
          result['patientId'] != widget.uid ||
          _id(result['fallDocumentId']) != fall) {
        throw const FormatException('Invalid owner');
      }
      _reason(result['reason']);
      _time(result['startedAt']);
      _time(result['resolvedAt']);
      _time(result['publishedAt'], utc: true);
      final hospital = result['hospital'] == null
          ? null
          : CaretakerHospitalResponse.parse(
              result['hospital'],
              patientId: widget.uid,
              incidentId: fall,
            );
      setState(() {
        _detail = Map.unmodifiable(result);
        _hospital = hospital;
        _busy = _refreshing = false;
      });
    } catch (_) {
      _failed(serial);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final hospital = _hospital;
    return Scaffold(
      appBar: AppBar(
        title: Text(detail == null ? 'Recent emergencies' : 'Saved emergency'),
        leading: IconButton(
          tooltip: 'Close Patient history',
          icon: const Icon(Icons.arrow_back),
          onPressed: widget.onClose,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SelectableText('Patient: ${widget.uid}'),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (detail == null) ...[
            OutlinedButton(
              onPressed: _busy ? null : _load,
              child: const Text('Reload recent emergencies'),
            ),
            if (!_busy && _error == null && _items.isEmpty)
              const Text('No completed emergencies available.'),
            for (final item in _items)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_reason(item['reason'])),
                      SelectableText('Incident: ${item['fallDocumentId']}'),
                      Text('Resolved: ${item['resolvedAt']}'),
                      Text('Published (UTC): ${item['publishedAt']}'),
                      FilledButton(
                        onPressed: () =>
                            _open(item['fallDocumentId'] as String),
                        child: const Text('Open saved emergency'),
                      ),
                    ],
                  ),
                ),
              ),
            const Text(
              'Showing recent emergencies. Opening an incident checks your current access.',
            ),
          ] else ...[
            Text('Emergency: ${_reason(detail['reason'])}'),
            SelectableText('Incident: ${detail['fallDocumentId']}'),
            Text('Started: ${detail['startedAt']}'),
            Text('Resolved: ${detail['resolvedAt']}'),
            const SizedBox(height: 12),
            const Text(
              'Saved hospital response',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            if (hospital == null)
              const Text(
                'Hospital response information is unavailable for this incident.',
              )
            else ...[
              Text(
                'Assigned hospital: ${hospital.assignedHospital?.name ?? 'Not assigned'}',
              ),
              Text('Routing: ${hospital.routingLabel}'),
              if (hospital.latestResponse case final response?) ...[
                Text(
                  'Latest hospital-reported response: ${response.status.label}',
                ),
                Text('Reported by: ${response.hospitalName}'),
                Text('Response recorded (UTC): ${response.recordedAt}'),
              ] else
                const Text('No hospital response recorded yet.'),
              if (hospital.dispatchedAt case final stamp?)
                Text('Dispatch reported (UTC): $stamp'),
            ],
            const Text(
              'Saved response only; ambulance arrival is not confirmed. Access is rechecked while this view is open.',
            ),
            OutlinedButton(
              onPressed: () => _open(detail['fallDocumentId'] as String),
              child: const Text('Reload saved emergency'),
            ),
            TextButton(
              onPressed: _load,
              child: const Text('Back to recent emergencies'),
            ),
          ],
        ],
      ),
    );
  }
}
