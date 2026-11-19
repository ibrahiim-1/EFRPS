import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';

class PatientSensorRiskCard extends StatefulWidget {
  const PatientSensorRiskCard({
    super.key,
    required this.uid,
    required this.client,
    required this.isCurrent,
    this.caretakerUid,
    this.linkId,
  });

  final String uid;
  final String? caretakerUid, linkId;
  final HospitalAccessClient client;
  final bool Function() isCurrent;

  @override
  State<PatientSensorRiskCard> createState() => _PatientSensorRiskCardState();
}

class _PatientSensorRiskCardState extends State<PatientSensorRiskCard> {
  bool _loading = false;
  bool _unavailable = false;
  int? _score;
  int? _confirmedFalls;
  String? _level;
  bool _historyLimited = false;

  late final Timer _timer;
  List<String> _history = [];
  String? _activity;
  int _dismissals = 0, _baseline = 0;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading || !widget.isCurrent()) return;
    setState(() => _loading = true);
    final actor = widget.caretakerUid ?? widget.uid;
    final role = widget.caretakerUid == null
        ? AccountRole.patient
        : AccountRole.caretaker;
    try {
      final reply = await widget.client.request(
        uid: actor,
        body: role == AccountRole.patient
            ? const {'action': 'activity_risk'}
            : {
                'action': 'patient_activity_risk',
                'patientUid': widget.uid,
                'linkId': widget.linkId,
              },
        expected: HospitalAccessContext(uid: actor, role: role),
      );
      if (!mounted || !widget.isCurrent()) return;
      final data = reply.result;
      final score = data['score'];
      final level = data['level'];
      if (reply.context.uid != actor ||
          reply.context.role != role ||
          reply.context.hospitalId != null ||
          data['patientId'] != widget.uid ||
          data['linkId'] != widget.linkId ||
          data['windowDays'] != 7 ||
          data['coverage'] != 'ble_activity_history' ||
          (score == null
              ? level != null
              : score is! int ||
                    score < 0 ||
                    score > 100 ||
                    !const ['LOW', 'MODERATE', 'HIGH'].contains(level))) {
        throw const FormatException('Invalid activity or risk summary');
      }
      final rows = <String>[];
      for (final day in data['history'] as List) {
        final totals = (day['seconds'] as Map).entries
            .map(
              (e) =>
                  "${e.key.toString().toLowerCase().replaceAll('_', ' ')} ${(e.value as num).round()} s",
            )
            .join(', ');
        rows.add(
          "${day['day']} · ${totals.isEmpty ? 'No activity recorded' : totals} · ${day['score'] ?? '—'}/100",
        );
      }
      final label = data['lastActivity'] as String?;
      final stamp = data['observedAt'] as String?;
      setState(() {
        _activity = label == null
            ? null
            : "${label.toLowerCase().replaceAll('_', ' ')} · ${stamp?.split('.').first} UTC";
        _unavailable = false;
        _history = rows;
        _score = score as int?;
        _confirmedFalls = data['verifiedFalls'] as int;
        _level = level as String?;
        _historyLimited = data['historyLimited'] as bool;
        _dismissals = data['dismissed24h'] as int;
        _baseline = data['validBaselineDays'] as int;
      });
    } catch (_) {
      if (mounted && widget.isCurrent()) {
        setState(() {
          _unavailable = true;
          _score = _confirmedFalls = null;
          _history = [];
          _activity = null;
          _historyLimited = false;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final level = switch (_level) {
      'HIGH' => 'High',
      'MODERATE' => 'Moderate',
      _ => 'Low',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Fall risk estimate',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_unavailable)
              const Text('Risk history is unavailable. Try again.'),
            if (_confirmedFalls != null && _score == null)
              const Text('Insufficient observations for a risk score.'),
            if (_score != null) Text('$_score/100 · $level'),
            if (_confirmedFalls != null)
              Text(
                'Confirmed sensor falls in the last 7 days: $_confirmedFalls',
              ),
            if (_historyLimited)
              const Text(
                'The estimate covers only the latest 20 emergency records.',
              ),
            if (_confirmedFalls != null) ...[
              Text(
                'Last wearable activity: ${_activity ?? "Waiting for confirmed activity"}',
              ),
              Text(
                'Dismissed alerts (24 h): $_dismissals · Valid baseline days: $_baseline',
              ),
              const Text(
                'Rule-based demo estimate. Persistent shuffling assessment awaits sensor mapping.',
              ),
              ExpansionTile(
                title: const Text('7-day activity and risk history'),
                children: [
                  for (final row in _history) ListTile(title: Text(row)),
                ],
              ),
            ],
            OutlinedButton(
              onPressed: _loading ? null : _load,
              child: const Text('Check risk score'),
            ),
          ],
        ),
      ),
    );
  }
}
