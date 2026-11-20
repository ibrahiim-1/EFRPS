import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/summary_panel.dart';

class PatientSensorRiskCard extends StatefulWidget {
  const PatientSensorRiskCard({
    super.key,
    required this.uid,
    required this.client,
    required this.isCurrent,
    this.caretakerUid,
    this.linkId,
    this.monitoringActive,
  });

  final String uid;
  final String? caretakerUid, linkId;
  final bool? monitoringActive;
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
  List<({String day, List<String> activities, int? score})> _history = [];
  String? _activity;
  DateTime? _activityAt, _assessedAt;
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
      final rows = <({String day, List<String> activities, int? score})>[];
      for (final day in data['history'] as List) {
        final totals = (day['seconds'] as Map).entries
            .map(
              (e) =>
                  '${_label(e.key as String)} · ${_duration(e.value as num)}',
            )
            .toList(growable: false);
        rows.add((
          day: day['day'] as String,
          activities: totals,
          score: day['score'] as int?,
        ));
      }
      setState(() {
        _activity = data['lastActivity'] as String?;
        _activityAt = _utc(data['observedAt']);
        _assessedAt = _utc(data['calculatedAt']);
        _unavailable = false;
        _history = rows.reversed.toList(growable: false);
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
          _activityAt = _assessedAt = null;
          _historyLimited = false;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static DateTime? _utc(Object? value) {
    if (value is! String) return null;
    final date = DateTime.tryParse(value);
    if (date == null || date.isUtc) return date;
    return DateTime.tryParse('${value}Z');
  }

  static String _label(String value) {
    final words = value.toLowerCase().replaceAll('_', ' ');
    return words.isEmpty
        ? 'Unavailable'
        : '${words[0].toUpperCase()}${words.substring(1)}';
  }

  static String _duration(num seconds) {
    final total = seconds.round();
    return total < 60 ? '$total s' : '${total ~/ 60} min ${total % 60} s';
  }

  String _dateTime(BuildContext context, DateTime stamp) {
    final local = stamp.toLocal();
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatShortDate(local)} at ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  @override
  Widget build(BuildContext context) {
    final level = switch (_level) {
      'HIGH' => 'High',
      'MODERATE' => 'Moderate',
      _ => 'Low',
    };
    final tone = switch (_level) {
      'HIGH' => SummaryTone.urgent,
      'MODERATE' => SummaryTone.caution,
      'LOW' => SummaryTone.positive,
      _ => SummaryTone.neutral,
    };
    final activityAt = _activityAt;
    final assessedAt = _assessedAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loading && _confirmedFalls == null)
          const LinearProgressIndicator(),
        SummaryPanel(
          title: 'Last wearable activity',
          icon: Icons.directions_walk_outlined,
          children: [
            Text(
              _activity == null ? 'Unavailable' : _label(_activity!),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              activityAt != null
                  ? 'Recorded ${_dateTime(context, activityAt)}'
                  : 'Waiting for confirmed activity',
              style: const TextStyle(color: AppColors.muted),
            ),
            if (widget.monitoringActive == false && _activity != null)
              const Text('Monitoring is inactive. Showing the saved activity.'),
          ],
        ),
        SummaryPanel(
          title: 'Fall risk estimate',
          tone: tone,
          icon: Icons.assessment_outlined,
          children: [
            if (_unavailable)
              const Text('Risk history is unavailable. Try again.')
            else if (_score != null)
              Text(
                '$_score/100 · $level',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              )
            else if (_confirmedFalls != null)
              const Text('Insufficient observations for a risk score.'),
            if (assessedAt != null)
              Text('Assessed ${_dateTime(context, assessedAt)}'),
            if (_confirmedFalls != null)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('View risk factors and coverage'),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Confirmed sensor falls (7 days): $_confirmedFalls'),
                  Text('Dismissed alerts (24 h): $_dismissals'),
                  Text('Valid mobility baseline days: $_baseline'),
                  if (_baseline < 3)
                    const Text('Mobility baseline is still being established.'),
                  const Text(
                    'Persistent shuffling assessment awaits sensor mapping.',
                  ),
                  if (_historyLimited)
                    const Text(
                      'The estimate covers the latest 20 emergency records.',
                    ),
                  const Text('Rule-based demo score in points.'),
                ],
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Check risk score'),
              ),
            ),
          ],
        ),
        if (_confirmedFalls != null)
          Card(
            child: ExpansionTile(
              leading: const Icon(Icons.history, color: AppColors.teal),
              title: const Text('7-day activity and risk history'),
              subtitle: const Text('Daily totals · UTC'),
              children: [
                for (final day in _history)
                  ListTile(
                    title: Text(day.day),
                    subtitle: Text(
                      [
                        if (day.activities.isEmpty)
                          'No activity recorded'
                        else
                          ...day.activities,
                        if (day.score case final score?)
                          'Risk score $score/100'
                        else
                          'Risk score unavailable',
                      ].join('\n'),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
