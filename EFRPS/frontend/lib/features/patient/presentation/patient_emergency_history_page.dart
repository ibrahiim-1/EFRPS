import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';
import '../../../core/push/caretaker_hospital_response.dart';
import '../../../core/theme/summary_panel.dart';

/// Read-only owner history or exact-link Caretaker history; no send controls.
class PatientEmergencyHistoryPage extends StatefulWidget {
  const PatientEmergencyHistoryPage({
    super.key,
    required this.uid,
    required this.client,
    required this.isCurrent,
    required this.onClose,
    this.caretakerUid,
    this.linkId,
  }) : assert((caretakerUid == null) == (linkId == null));
  final String uid;
  final HospitalAccessClient client;
  final bool Function() isCurrent;
  final VoidCallback onClose;
  final String? caretakerUid;
  final String? linkId;
  @override
  PatientEmergencyHistoryPageState createState() =>
      PatientEmergencyHistoryPageState();
}

class PatientEmergencyHistoryPageState
    extends State<PatientEmergencyHistoryPage> {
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
      if (_current && !_busy && !_refreshing) {
        if (detail != null) {
          unawaited(_open(detail['fallDocumentId'] as String, quiet: true));
        } else if (widget.caretakerUid != null && _error == null) {
          unawaited(_load(quiet: true));
        }
      }
    });
  }

  bool get _current => mounted && widget.isCurrent();

  bool maybePop() {
    if (_detail == null) return false;
    unawaited(_load());
    return true;
  }

  @override
  void dispose() {
    _serial++;
    _timer.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _request(Map<String, Object?> body) async {
    final caretaker = widget.caretakerUid;
    if ((caretaker == null) != (widget.linkId == null)) {
      throw const HospitalAccessFailure(403);
    }
    final actor = caretaker ?? widget.uid;
    final role = caretaker == null
        ? AccountRole.patient
        : AccountRole.caretaker;
    final expected = HospitalAccessContext(uid: actor, role: role);
    final reply = await widget.client.request(
      uid: actor,
      body: caretaker == null
          ? body
          : {
              ...body,
              'action': body['action'] == 'recent'
                  ? 'patient_recent'
                  : 'patient_history',
              'patientUid': widget.uid,
              'linkId': widget.linkId,
            },
      expected: expected,
    );
    if (!_current ||
        reply.context.uid != actor ||
        reply.context.role != role ||
        reply.context.hospitalId != null) {
      throw const HospitalAccessFailure(403);
    }
    if (caretaker == null) return reply.result;
    final result = reply.result;
    if (!_keys(result, {'patientId', 'linkId', 'history'}) ||
        result['patientId'] != widget.uid ||
        result['linkId'] != widget.linkId ||
        result['history'] is! Map<String, dynamic>) {
      throw const HospitalAccessFailure(403);
    }
    return result['history'] as Map<String, dynamic>;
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

  Future<void> _load({bool quiet = false}) async {
    if (!_current) return;
    if (quiet && (_busy || _refreshing)) return;
    final serial = quiet ? _serial : ++_serial;
    if (quiet) {
      _refreshing = true;
    } else {
      setState(() {
        _detail = null;
        _hospital = null;
        _busy = true;
        _refreshing = false;
        _error = null;
        _items = const [];
      });
    }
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
        _refreshing = false;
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

  String _displayTime(BuildContext context, Object? value) {
    if (value is! String) return 'Time unavailable';
    final date = DateTime.tryParse(value);
    if (date == null) return 'Time unavailable';
    final local = (date.isUtc ? date : (DateTime.tryParse('${value}Z') ?? date))
        .toLocal();
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatShortDate(local)} at ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final hospital = _hospital;
    return Scaffold(
      appBar: AppBar(
        title: Text(detail == null ? 'Recent emergencies' : 'Saved emergency'),
        leading: IconButton(
          tooltip: detail == null
              ? 'Close Patient history'
              : 'Back to recent emergencies',
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (!maybePop()) widget.onClose();
          },
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (detail == null) ...[
            if (!_busy && _error == null && _items.isEmpty)
              const Text('No completed emergencies available.'),
            for (final item in _items)
              SummaryPanel(
                title: _reason(item['reason']),
                tone: SummaryTone.urgent,
                icon: Icons.emergency_outlined,
                children: [
                  Text('Resolved ${_displayTime(context, item['resolvedAt'])}'),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => _open(item['fallDocumentId'] as String),
                      child: const Text('Open saved emergency'),
                    ),
                  ),
                ],
              ),
            OutlinedButton(
              onPressed: _busy ? null : _load,
              child: const Text('Reload recent emergencies'),
            ),
          ] else ...[
            SummaryPanel(
              title: 'Emergency: ${_reason(detail['reason'])}',
              tone: SummaryTone.urgent,
              icon: Icons.emergency_outlined,
              children: [
                Text('Started ${_displayTime(context, detail['startedAt'])}'),
                Text('Resolved ${_displayTime(context, detail['resolvedAt'])}'),
              ],
            ),
            SummaryPanel(
              title: 'Saved hospital response',
              icon: Icons.local_hospital_outlined,
              children: [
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
              ],
            ),
            Card(
              child: ExpansionTile(
                title: const Text('Incident references'),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText('Incident: ${detail['fallDocumentId']}'),
                  SelectableText('Patient: ${widget.uid}'),
                  SelectableText('Started (UTC): ${detail['startedAt']}'),
                  SelectableText('Resolved (UTC): ${detail['resolvedAt']}'),
                  SelectableText('Published (UTC): ${detail['publishedAt']}'),
                  if (widget.linkId != null)
                    SelectableText('Caretaker link: ${widget.linkId}'),
                ],
              ),
            ),
            OutlinedButton(
              onPressed: () => _open(detail['fallDocumentId'] as String),
              child: const Text('Reload saved emergency'),
            ),
          ],
        ],
      ),
    );
  }
}
