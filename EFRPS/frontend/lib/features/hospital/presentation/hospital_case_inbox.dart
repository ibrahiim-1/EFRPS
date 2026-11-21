import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/accounts/presentation_accounts.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';
import '../../../core/push/push_bridge_transport.dart';
import '../../../main_hospital_emulator_demo.dart';
import '../../admin/presentation/hospital_emulator_directory_page.dart';
import '../../admin/presentation/confirm_account_deletion.dart';
import '../../admin/presentation/presentation_account_directory.dart';

/// Bounded discovery only. Opening and every response obtain fresh server access.
class HospitalCaseInbox extends StatefulWidget {
  const HospitalCaseInbox({
    super.key,
    required this.account,
    required this.send,
    this.accounts,
  });
  final HospitalAccessContext account;
  final Future<PushBridgeResponse> Function(Map<String, Object?>) send;
  final PresentationAccounts? accounts;

  @override
  State<HospitalCaseInbox> createState() => _HospitalCaseInboxState();
}

class _HospitalCaseInboxState extends State<HospitalCaseInbox> {
  List<Map<String, dynamic>> _cases = const [];
  bool _busy = false;
  String? _error;
  late final Timer _timer;
  bool get _admin => widget.account.role == AccountRole.admin;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (ModalRoute.of(context)?.isCurrent == true) _load();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _request(Map<String, Object?> body) async {
    final reply = await widget.send(body);
    if (reply.redirected || reply.statusCode != 200) {
      throw const HospitalAccessFailure();
    }
    return jsonDecode(utf8.decode(reply.bodyBytes)) as Map<String, dynamic>;
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _request({'action': 'cases'});
      final rows = result['cases'];
      if (result.length != 2 ||
          result['limit'] != 20 ||
          rows is! List ||
          rows.length > 20) {
        throw const FormatException('Invalid case list');
      }
      final parsed = <Map<String, dynamic>>[];
      final seen = <String>{};
      for (final row in rows) {
        if (row is! Map<String, dynamic> ||
            row.length != 6 ||
            row.keys.any(
              (key) => !const {
                'runId',
                'incidentId',
                'assignedHospital',
                'acknowledgedAt',
                'preparingAt',
                'dispatchedAt',
              }.contains(key),
            ) ||
            row['runId'] is! String ||
            !RegExp(r'^[0-9a-f]{32}$').hasMatch(row['runId'] as String) ||
            row['incidentId'] is! String ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(row['incidentId'] as String) ||
            !seen.add(row['runId'] as String) ||
            (!_admin && row['assignedHospital'] != widget.account.hospitalId) ||
            (row['assignedHospital'] != null &&
                (row['assignedHospital'] is! String ||
                    !RegExp(
                      r'^hreg-[a-z0-9-]{1,80}$',
                    ).hasMatch(row['assignedHospital'] as String)))) {
          throw const FormatException('Invalid case binding');
        }
        for (final field in ['acknowledgedAt', 'preparingAt', 'dispatchedAt']) {
          final value = row[field];
          if (value != null &&
              (value is! String || DateTime.tryParse(value) == null)) {
            throw const FormatException('Invalid response time');
          }
        }
        parsed.add(row);
      }
      if (mounted) {
        setState(() {
          _cases = parsed;
          _busy = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _cases = const [];
          _busy = false;
          _error = 'Could not load emergencies. Check access and reload.';
        });
      }
    }
  }

  Future<PushBridgeResponse> _caseSend(String run, Map<String, Object?> body) {
    if (body['runId'] != null && body['runId'] != run) {
      throw const HospitalAccessFailure(409);
    }
    if (const {
      'registrations',
      'register',
      'review',
      'availability',
    }.contains(body['action'])) {
      return widget.send(Map<String, Object?>.from(body)..remove('runId'));
    }
    return widget.send({
      ...body,
      'action': body['action'] == 'view' ? 'view_case' : body['action'],
      'runId': run,
    });
  }

  Future<void> _open(Map<String, dynamic> row) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => HospitalEmulatorDemoPage(
          hospitalDashboard: true,
          fixedActor: _admin ? 'admin' : widget.account.hospitalId,
          accountLabel: _admin
              ? 'Signed-in role: Admin'
              : 'Signed-in hospital: ${widget.account.hospitalName}',
          authenticatedSend: (body) => _caseSend(row['runId'] as String, body),
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _directory() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => HospitalEmulatorDirectoryPage(
          readable: true,
          send: (body) =>
              _request(Map<String, Object?>.from(body)..remove('actor')),
          deleteRegistration: widget.accounts == null
              ? null
              : (id) => confirmAccountDeletion(
                  context,
                  accounts: widget.accounts!,
                  adminUid: widget.account.uid,
                  role: 'hospital',
                  target: id,
                ),
        ),
      ),
    );
    if (mounted) await _load();
  }

  String _time(String value) {
    final time = DateTime.tryParse(value)?.toLocal();
    if (time == null) return 'Time unavailable';
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatCompactDate(time)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: true)}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_admin ? 'Emergency overview' : 'Assigned emergencies'),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          _admin
              ? 'Signed-in role: Admin'
              : 'Signed-in hospital: ${widget.account.hospitalName}',
        ),
        if (_admin)
          Card(
            child: ListTile(
              leading: const Icon(Icons.fact_check_outlined),
              title: const Text('Registration approvals'),
              subtitle: const Text('Manage hospital registrations'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _directory,
            ),
          ),
        if (widget.accounts case final accounts? when _admin)
          Card(
            child: ListTile(
              leading: const Icon(Icons.manage_accounts_outlined),
              title: const Text('Manage accounts'),
              subtitle: const Text('Patients and Caretakers'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => PresentationAccountDirectory(
                    accounts: accounts,
                    adminUid: widget.account.uid,
                  ),
                ),
              ),
            ),
          ),
        if (_error == null && (!_busy || _cases.isNotEmpty))
          Text(
            '${_cases.length} emergencies shown',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        OutlinedButton(
          onPressed: _busy ? null : _load,
          child: const Text('Reload emergencies'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (!_busy && _error == null && _cases.isEmpty)
          const Text('No emergencies available for this account.'),
        for (final row in _cases)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_admin)
                    Text(
                      row['assignedHospital'] == null
                          ? 'Hospital not assigned'
                          : 'Hospital assigned',
                    ),
                  Text(
                    row['dispatchedAt'] != null
                        ? 'Ambulance Dispatched'
                        : row['preparingAt'] != null
                        ? 'Preparing Response'
                        : row['acknowledgedAt'] != null
                        ? 'Acknowledged'
                        : 'Awaiting response',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (row['dispatchedAt'] != null)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Dispatch reported: ${_time(row['dispatchedAt'] as String)}',
                        ),
                        const Text(
                          'Hospital-reported; vehicle arrival is unconfirmed.',
                        ),
                      ],
                    )
                  else if (row['preparingAt'] != null)
                    Text(
                      'Response saved: ${_time(row['preparingAt'] as String)}',
                    )
                  else if (row['acknowledgedAt'] != null)
                    Text(
                      'Acknowledged: ${_time(row['acknowledgedAt'] as String)}',
                    ),
                  FilledButton(
                    onPressed: () => _open(row),
                    child: const Text('Open emergency'),
                  ),
                  ExpansionTile(
                    key: ValueKey(
                      'hospital-inbox-${widget.account.uid}-${row['runId']}',
                    ),
                    title: const Text('Case details'),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText('Incident: ${row['incidentId']}'),
                      SelectableText('Session run: ${row['runId']}'),
                      if (row['assignedHospital'] != null)
                        SelectableText(
                          'Hospital ID: ${row['assignedHospital']}',
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const Text(
          'Up to 20 cases, undispatched first. Refreshes every 15 seconds while this list is open. Opening rechecks current access.',
        ),
      ],
    ),
  );
}
