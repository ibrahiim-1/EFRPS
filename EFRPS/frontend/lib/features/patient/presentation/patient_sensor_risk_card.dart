import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';

class PatientSensorRiskCard extends StatefulWidget {
  const PatientSensorRiskCard({
    super.key,
    required this.uid,
    required this.client,
    required this.isCurrent,
  });

  final String uid;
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

  Future<void> _load() async {
    if (_loading || !widget.isCurrent()) return;
    setState(() {
      _loading = true;
      _unavailable = false;
      _score = _confirmedFalls = null;
      _level = null;
      _historyLimited = false;
    });
    try {
      final expected = HospitalAccessContext(
        uid: widget.uid,
        role: AccountRole.patient,
      );
      final reply = await widget.client.request(
        uid: widget.uid,
        body: const {'action': 'sensor_risk'},
        expected: expected,
      );
      if (!mounted || !widget.isCurrent()) return;
      final data = reply.result;
      final score = data['score'];
      final count = data['verifiedFalls'];
      final level = data['level'];
      final limited = data['historyLimited'];
      if (reply.context.uid != widget.uid ||
          reply.context.role != AccountRole.patient ||
          reply.context.hospitalId != null ||
          data['patientId'] != widget.uid ||
          data['windowDays'] != 7 ||
          data['coverage'] != 'confirmed_sensor_falls_only' ||
          limited is! bool ||
          count is! int ||
          count < 0 ||
          count > 20 ||
          (count == 0
              ? score != null || level != null
              : score is! int ||
                    score < 0 ||
                    score > 100 ||
                    !const ['LOW', 'MODERATE', 'HIGH'].contains(level))) {
        throw const FormatException('Invalid fall risk summary');
      }
      setState(() {
        _loading = false;
        _score = score as int?;
        _confirmedFalls = count;
        _level = level as String?;
        _historyLimited = limited;
      });
    } catch (_) {
      if (mounted && widget.isCurrent()) {
        setState(() {
          _loading = false;
          _unavailable = true;
        });
      }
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
            if (_confirmedFalls == 0)
              const Text('Not enough verified fall history to show a score.'),
            if (_score != null) Text('$_score/100 · $level'),
            if (_confirmedFalls != null)
              Text(
                'Confirmed sensor falls in the last 7 days: $_confirmedFalls',
              ),
            if (_historyLimited)
              const Text(
                'The estimate covers only the latest 20 emergency records.',
              ),
            const Text(
              'Demo estimate from confirmed sensor falls. Activity and mobility data are still needed.',
            ),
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
