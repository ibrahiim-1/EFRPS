import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/accounts/account_session_state.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';
import '../../../core/push/io_push_bridge_transport.dart';
import '../../../core/push/push_bridge_transport.dart';
import '../../../core/theme/app_theme.dart';
import '../../authenticated_enrollment_demo/demo_account_session.dart';
import 'patient_emergency_history_page.dart';
import 'patient_sensor_risk_card.dart';

class AccountLinksPage extends StatefulWidget {
  const AccountLinksPage({
    super.key,
    required this.scope,
    required this.onClose,
    this.active = true,
    this.client,
    this.transport = const IoPushBridgeTransport(),
    this.dashboard = false,
    this.onOpenPatient,
    this.initialPatientUid,
    this.initialLinkId,
  }) : assert((initialPatientUid == null) == (initialLinkId == null));
  final DemoAccountSession scope;
  final VoidCallback onClose;
  final bool active;
  final HospitalAccessClient? client;
  final PushBridgeTransport transport;
  final bool dashboard;
  final void Function(String patientUid, String linkId)? onOpenPatient;
  final String? initialPatientUid, initialLinkId;
  @override
  AccountLinksPageState createState() => AccountLinksPageState();
}

class AccountLinksPageState extends State<AccountLinksPage>
    with WidgetsBindingObserver {
  final _historyPage = GlobalKey<PatientEmergencyHistoryPageState>();
  late final HospitalAccessClient _client;
  final _nameQuery = TextEditingController();
  List<Map<String, dynamic>> _searchResults = const [];
  Map<String, dynamic>? _selectedCaretaker;
  Map<String, dynamic>? _data;
  bool _busy = false, _foreground = true, _refreshing = false;
  late final Timer _refreshTimer;
  int _generation = 0;
  String? _message;
  Map<String, dynamic>? _selectedPatient;
  bool _showPatientHistory = false;
  bool _initialSelectionHandled = false;

  AccountSessionReady? get _ready {
    final state = widget.scope.accountSession.state;
    return state is AccountSessionReady &&
            state.profile.status == AccountStatus.active &&
            (state.profile.role == AccountRole.patient ||
                state.profile.role == AccountRole.caretaker)
        ? state
        : null;
  }

  bool _current(int generation, String uid) =>
      mounted &&
      widget.active &&
      _foreground &&
      generation == _generation &&
      _ready?.identity.uid == uid;

  @override
  void initState() {
    super.initState();
    _client =
        widget.client ??
        HttpHospitalAccessClient(
          credentials: widget.scope.credentials,
          transport: widget.transport,
          accountLinks: true,
        );
    widget.scope.accountSession.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_ready?.profile.role == AccountRole.caretaker &&
          _data != null &&
          !_busy &&
          !_refreshing) {
        unawaited(_send(const {'action': 'overview'}, quiet: true));
      }
    });
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      _generation++;
      _data = null;
      _selectedPatient = null;
      _showPatientHistory = false;
      _initialSelectionHandled = false;
      _message = null;
      _busy = false;
      _refreshing = false;
      _nameQuery.clear();
      _searchResults = const [];
      _selectedCaretaker = null;
    });
    _load();
  }

  @override
  void didUpdateWidget(AccountLinksPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _changed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    _changed();
  }

  @override
  void dispose() {
    _generation++;
    _refreshTimer.cancel();
    widget.scope.accountSession.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    _nameQuery.dispose();
    super.dispose();
  }

  static bool _keys(Map<String, dynamic> map, Set<String> keys) =>
      map.length == keys.length && map.keys.every(keys.contains);
  static bool _uid(Object? value) =>
      value is String && RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value);
  static bool _requestId(Object? value) =>
      value is String && RegExp(r'^applink_[a-f0-9]{32}$').hasMatch(value);
  static bool _unlinkId(Object? value) =>
      value is String && RegExp(r'^appunlink_[a-f0-9]{32}$').hasMatch(value);
  static bool _name(Object? value) =>
      value is String && value.trim().isNotEmpty && value.length <= 128;

  Map<String, dynamic> _validate(
    HospitalAccessReply reply,
    AccountSessionReady account,
  ) {
    final uid = account.identity.uid, role = account.profile.role;
    final data = reply.result;
    if (reply.context.uid != uid ||
        reply.context.role != role ||
        reply.context.hospitalId != null ||
        !_keys(data, {
          'patientState',
          'requests',
          'unlinkRequests',
          'linkedPatients',
        }) ||
        data['requests'] is! List ||
        (data['requests'] as List).length > 20 ||
        data['unlinkRequests'] is! List ||
        (data['unlinkRequests'] as List).length > 20 ||
        data['linkedPatients'] is! List ||
        (data['linkedPatients'] as List).length > 20) {
      throw const FormatException('Invalid links');
    }
    final state = data['patientState'];
    if (role == AccountRole.patient) {
      if (state is! Map<String, dynamic> ||
          !_keys(state, {
            'phase',
            'caretakerUid',
            'caretakerName',
            'requestId',
            'linkId',
          }) ||
          (data['requests'] as List).isNotEmpty ||
          (data['unlinkRequests'] as List).isNotEmpty ||
          (data['linkedPatients'] as List).isNotEmpty) {
        throw const FormatException('Invalid Patient state');
      }
      final phase = state['phase'];
      if (phase == 'free') {
        if (state.values.where((value) => value != null).length != 1) {
          throw const FormatException('Invalid free state');
        }
      } else {
        if (!_uid(state['caretakerUid']) ||
            state['caretakerUid'] == uid ||
            !_name(state['caretakerName'])) {
          throw const FormatException('Invalid caretaker');
        }
        if (phase == 'pending_link') {
          if (!_requestId(state['requestId']) || state['linkId'] != null) {
            throw const FormatException('Invalid pending state');
          }
        } else {
          if (!_uid(state['linkId']) ||
              (phase == 'pending_unlink'
                  ? !_unlinkId(state['requestId'])
                  : phase != 'linked' || state['requestId'] != null)) {
            throw const FormatException('Invalid linked state');
          }
        }
      }
    } else if (state != null) {
      throw const FormatException('Invalid Caretaker state');
    }
    final seen = <String>{};
    for (final row in data['requests'] as List) {
      if (row is! Map<String, dynamic> ||
          !_keys(row, {
            'requestId',
            'patientUid',
            'patientName',
            'caretakerUid',
            'caretakerName',
          }) ||
          !_requestId(row['requestId']) ||
          !seen.add(row['requestId'] as String) ||
          !_uid(row['patientUid']) ||
          row['patientUid'] == uid ||
          row['caretakerUid'] != uid ||
          !_name(row['patientName']) ||
          !_name(row['caretakerName'])) {
        throw const FormatException('Invalid addressed request');
      }
    }
    for (final row in data['unlinkRequests'] as List) {
      if (row is! Map<String, dynamic> ||
          !_keys(row, {
            'requestId',
            'linkId',
            'patientUid',
            'patientName',
            'caretakerUid',
            'caretakerName',
          }) ||
          !_unlinkId(row['requestId']) ||
          !seen.add(row['requestId'] as String) ||
          !_uid(row['linkId']) ||
          !_uid(row['patientUid']) ||
          row['patientUid'] == uid ||
          row['caretakerUid'] != uid ||
          !_name(row['patientName']) ||
          !_name(row['caretakerName'])) {
        throw const FormatException('Invalid addressed unlink request');
      }
    }
    final patients = <String>{};
    for (final row in data['linkedPatients'] as List) {
      if (row is! Map<String, dynamic> ||
          !_keys(row, {
            'patientUid',
            'patientName',
            'caretakerUid',
            'linkId',
            'phase',
          }) ||
          !_uid(row['patientUid']) ||
          !patients.add(row['patientUid'] as String) ||
          row['patientUid'] == uid ||
          row['caretakerUid'] != uid ||
          !_name(row['patientName']) ||
          !_uid(row['linkId']) ||
          row['phase'] != 'linked' && row['phase'] != 'pending_unlink') {
        throw const FormatException('Invalid linked Patient');
      }
    }
    return data;
  }

  Future<void> _load() => _send(const {'action': 'overview'});

  void _nameChanged(String _) {
    setState(() {
      _generation++;
      _busy = _refreshing = false;
      _searchResults = const [];
      _selectedCaretaker = null;
      _message = null;
    });
  }

  Future<void> _search() async {
    final account = _ready;
    if (account == null ||
        account.profile.role != AccountRole.patient ||
        !widget.active ||
        !_foreground ||
        _busy) {
      return;
    }
    final query = _nameQuery.text.trim();
    if (query.runes.length < 2 || query.runes.length > 100) {
      setState(
        () => _message = 'Enter at least 2 characters of the Caretaker name.',
      );
      return;
    }
    final generation = ++_generation, uid = account.identity.uid;
    setState(() {
      _busy = true;
      _message = null;
      _searchResults = const [];
      _selectedCaretaker = null;
    });
    try {
      final reply = await _client.request(
        uid: uid,
        body: {'action': 'search_caretakers', 'query': query},
        expected: HospitalAccessContext(uid: uid, role: AccountRole.patient),
      );
      if (!_current(generation, uid)) return;
      final data = reply.result;
      if (reply.context.uid != uid ||
          reply.context.role != AccountRole.patient ||
          reply.context.hospitalId != null ||
          !_keys(data, {'query', 'items', 'limit'}) ||
          data['query'] != query.toLowerCase() ||
          data['limit'] != 20 ||
          data['items'] is! List ||
          (data['items'] as List).length > 20) {
        throw const FormatException('Invalid directory response');
      }
      final rows = <Map<String, dynamic>>[], seen = <String>{};
      for (final row in data['items'] as List) {
        if (row is! Map<String, dynamic> ||
            !_keys(row, {'caretakerUid', 'displayName', 'email', 'revision'}) ||
            !_uid(row['caretakerUid']) ||
            row['caretakerUid'] == uid ||
            !seen.add(row['caretakerUid'] as String) ||
            !_name(row['displayName']) ||
            row['email'] is! String ||
            (row['email'] as String).length > 254 ||
            !RegExp(
              r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
            ).hasMatch(row['email'] as String) ||
            row['revision'] is! String ||
            (row['revision'] as String).isEmpty ||
            (row['revision'] as String).length > 256) {
          throw const FormatException('Invalid Caretaker result');
        }
        rows.add(Map.unmodifiable(row));
      }
      setState(() {
        _busy = false;
        _searchResults = rows;
        _message = rows.isEmpty
            ? 'No matching Caretakers. Ask them to publish their name and account email.'
            : null;
      });
    } catch (_) {
      if (!_current(generation, uid)) return;
      setState(() {
        _busy = false;
        _searchResults = const [];
        _selectedCaretaker = null;
        _message =
            'Caretaker search unavailable. Check the name and search again.';
      });
    }
  }

  Future<void> _send(Map<String, Object?> body, {bool quiet = false}) async {
    final account = _ready;
    if (account == null || !widget.active || !_foreground || _busy) return;
    if (quiet && (_refreshing || _data == null)) return;
    final generation = quiet ? _generation : ++_generation;
    final uid = account.identity.uid;
    if (quiet) {
      _refreshing = true;
    } else {
      setState(() {
        _busy = true;
        _refreshing = false;
        _data = null;
        _message = null;
        _searchResults = const [];
        _selectedCaretaker = null;
      });
    }
    try {
      final reply = await _client.request(
        uid: uid,
        body: body,
        expected: HospitalAccessContext(uid: uid, role: account.profile.role),
      );
      if (!_current(generation, uid)) return;
      final data = _validate(reply, account);
      setState(() {
        _data = data;
        _busy = false;
        _refreshing = false;
        if (!quiet) {
          _message = switch (body['action']) {
            'overview' => null,
            'publish_directory' =>
              'Your name and account email are searchable by Patients.',
            'hide_directory' => 'Hidden from Patient search.',
            _ => 'Link status saved.',
          };
        }
        if (!_initialSelectionHandled && body['action'] == 'overview') {
          _initialSelectionHandled = true;
          if (!widget.dashboard &&
              account.profile.role == AccountRole.caretaker) {
            for (final row in data['linkedPatients'] as List) {
              if (row['patientUid'] == widget.initialPatientUid &&
                  row['linkId'] == widget.initialLinkId) {
                _selectPatient(row as Map<String, dynamic>, openHistory: false);
                break;
              }
            }
          }
        }
        final selected = _selectedPatient;
        if (selected != null &&
            !(data['linkedPatients'] as List).any(
              (row) =>
                  row['patientUid'] == selected['patientUid'] &&
                  row['linkId'] == selected['linkId'],
            )) {
          _selectedPatient = null;
          _showPatientHistory = false;
        }
      });
    } catch (_) {
      if (!_current(generation, uid)) return;
      setState(() {
        _busy = false;
        _refreshing = false;
        _data = null;
        _selectedPatient = null;
        _showPatientHistory = false;
        _message =
            'Link action unavailable or not confirmed. Reload link status before trying again.';
      });
    }
  }

  void _selectPatient(Map<String, dynamic> row, {required bool openHistory}) {
    _generation++;
    _busy = _refreshing = false;
    _message = null;
    _selectedPatient = Map.unmodifiable(row);
    _showPatientHistory = openHistory;
  }

  void goBack() {
    if (_historyPage.currentState?.maybePop() == true) return;
    if (_showPatientHistory) {
      _closePatientHistory();
    } else {
      widget.onClose();
    }
  }

  void _closePatientHistory() {
    setState(() {
      _showPatientHistory = false;
      if (widget.initialPatientUid == null) _selectedPatient = null;
    });
    if (widget.initialPatientUid == null) unawaited(_load());
  }

  Widget _dashboard(
    AccountSessionReady? account,
    Map<String, dynamic>? data,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Linked patients', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      if (_busy) const LinearProgressIndicator(),
      if (account?.profile.role != AccountRole.caretaker)
        const Text('A verified active Caretaker account is required.')
      else if (data == null && !_busy)
        const Text(
          'Linked Patients are unavailable. Check your connection and refresh.',
        )
      else if (data != null) ...[
        if ((data['linkedPatients'] as List).isEmpty)
          const Text('No active linked Patients.'),
        for (final row in data['linkedPatients'] as List)
          Card(
            child: ListTile(
              leading: const Icon(Icons.person_outline, color: AppColors.teal),
              title: Text(row['patientName'] as String),
              subtitle: Text(
                row['phase'] == 'pending_unlink'
                    ? 'Unlink pending · link remains active'
                    : 'Patient-approved link',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: widget.onOpenPatient == null
                  ? null
                  : () => widget.onOpenPatient!(
                      row['patientUid'] as String,
                      row['linkId'] as String,
                    ),
            ),
          ),
      ],
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: widget.onClose,
            child: const Text('Manage Patient links'),
          ),
          TextButton(
            onPressed: _busy || account == null ? null : _load,
            child: const Text('Refresh linked Patients'),
          ),
        ],
      ),
      const SizedBox(height: 16),
    ],
  );

  Widget _patientDetails(
    AccountSessionReady account,
    Map<String, dynamic> selection,
  ) {
    final caretaker = account.identity.uid;
    final patient = selection['patientUid'] as String;
    final link = selection['linkId'] as String;
    final generation = _generation;
    bool isCurrent() =>
        _current(generation, caretaker) &&
        identical(_selectedPatient, selection);
    if (_showPatientHistory) {
      return PatientEmergencyHistoryPage(
        key: _historyPage,
        uid: patient,
        caretakerUid: caretaker,
        linkId: link,
        client: _client,
        isCurrent: isCurrent,
        onClose: _closePatientHistory,
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(selection['patientName'] as String),
        leading: IconButton(
          tooltip: 'Back to linked patients',
          icon: const Icon(Icons.arrow_back),
          onPressed: widget.onClose,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            selection['phase'] == 'pending_unlink'
                ? 'Unlink pending · link remains active'
                : 'Patient-approved link',
          ),
          const SizedBox(height: 12),
          PatientSensorRiskCard(
            key: ValueKey(
              'linked-activity-$caretaker-$patient-$link-$generation',
            ),
            uid: patient,
            caretakerUid: caretaker,
            linkId: link,
            client: _client,
            isCurrent: isCurrent,
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.history, color: AppColors.teal),
              trailing: const Icon(Icons.chevron_right),
              title: const Text('Recent emergencies'),
              onTap: () => setState(() => _showPatientHistory = true),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = _ready, data = _data;
    if (widget.dashboard) return _dashboard(account, data);
    final selection = _selectedPatient;
    if (selection != null && account?.profile.role == AccountRole.caretaker) {
      return _patientDetails(account!, selection);
    }
    if (widget.initialPatientUid != null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Patient details'),
          leading: IconButton(
            tooltip: 'Back to linked patients',
            icon: const Icon(Icons.arrow_back),
            onPressed: widget.onClose,
          ),
        ),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: _busy
              ? const LinearProgressIndicator()
              : const Text('This Patient’s linked details are unavailable.'),
        ),
      );
    }
    final patient = account?.profile.role == AccountRole.patient;
    final state = data?['patientState'] as Map<String, dynamic>?;
    return Scaffold(
      appBar: AppBar(
        title: Text(patient ? 'My caretaker link' : 'Patient link requests'),
        leading: IconButton(
          tooltip: 'Close account links',
          icon: const Icon(Icons.arrow_back),
          onPressed: widget.onClose,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (account == null)
            const Text(
              'Sign in to your Patient or Caretaker account, then reopen links.',
            )
          else
            SelectableText(
              '${patient ? 'Patient' : 'Caretaker'} UID: ${account.identity.uid}',
            ),
          if (!patient && account != null) ...[
            Text('Search name: ${account.profile.displayName}'),
            Text('Account email: ${account.profile.email}'),
            const Text(
              'Publish your name and account email so Patients can find the correct Caretaker. You can hide them again.',
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _send({
                          'action': 'publish_directory',
                          'displayName': account.profile.displayName,
                          'email': account.profile.email,
                        }),
                  child: const Text('Publish name and email'),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _send({'action': 'hide_directory'}),
                  child: const Text('Hide from Patient search'),
                ),
              ],
            ),
          ],
          if (_busy) const LinearProgressIndicator(),
          if (_message != null) Text(_message!),
          if (state != null) ...[
            Text('Link status: ${state['phase']}'),
            if (state['caretakerName'] != null)
              Text('Caretaker: ${state['caretakerName']}'),
            if (state['caretakerUid'] != null)
              SelectableText('Caretaker UID: ${state['caretakerUid']}'),
            if (state['linkId'] != null)
              SelectableText('Active link: ${state['linkId']}'),
            if (state['phase'] == 'linked')
              OutlinedButton(
                onPressed: () => _send({
                  'action': 'request_unlink',
                  'linkId': state['linkId'],
                }),
                child: const Text('Request unlink'),
              ),
            if (state['phase'] == 'pending_unlink')
              const Text(
                'Waiting for Caretaker unlink approval. This link stays active until approval.',
              ),
            if (state['phase'] == 'pending_link')
              const Text(
                'Waiting for this Caretaker to accept. Monitoring is not authorized yet.',
              ),
            if (state['phase'] == 'free') ...[
              const Text(
                'Monitoring needs an accepted Caretaker link. Your saved emergencies remain available in Recent emergencies.',
              ),
              TextField(
                controller: _nameQuery,
                onChanged: _nameChanged,
                decoration: const InputDecoration(labelText: 'Caretaker name'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : _search,
                child: const Text('Search Caretakers'),
              ),
              for (final row in _searchResults)
                Card(
                  child: ListTile(
                    title: Text(row['displayName'] as String),
                    subtitle: Text(row['email'] as String),
                    leading: Icon(
                      _selectedCaretaker?['caretakerUid'] == row['caretakerUid']
                          ? Icons.check_circle
                          : Icons.person_outline,
                    ),
                    trailing: TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _selectedCaretaker = row),
                      child: const Text('Select'),
                    ),
                    onTap: _busy
                        ? null
                        : () => setState(() => _selectedCaretaker = row),
                  ),
                ),
              if (_selectedCaretaker case final selected?)
                Text(
                  'Selected Caretaker: ${selected['displayName']}\nEmail: ${selected['email']}',
                ),
              FilledButton(
                onPressed: _busy || _selectedCaretaker == null
                    ? null
                    : () => _send({
                        'action': 'request',
                        'caretakerUid': _selectedCaretaker!['caretakerUid'],
                        'directoryRevision': _selectedCaretaker!['revision'],
                      }),
                child: const Text('Send link request'),
              ),
            ],
          ],
          if (!patient && data != null) ...[
            const Text(
              'Linked Patients',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            if ((data['linkedPatients'] as List).isEmpty)
              const Text('No active linked Patients.'),
            for (final row in data['linkedPatients'] as List)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Linked Patient: ${row['patientName']}'),
                      SelectableText('Patient UID: ${row['patientUid']}'),
                      SelectableText('Current link: ${row['linkId']}'),
                      Text(
                        row['phase'] == 'pending_unlink'
                            ? 'Unlink pending'
                            : 'Linked',
                      ),
                      FilledButton(
                        onPressed: () => setState(
                          () => _selectPatient(
                            row as Map<String, dynamic>,
                            openHistory: true,
                          ),
                        ),
                        child: const Text('Open Patient emergencies'),
                      ),
                    ],
                  ),
                ),
              ),
            const Text(
              'Updates while this screen is open. A pending unlink stays active until approved.',
            ),
            const SizedBox(height: 12),
            const Text(
              'Link requests',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            if ((data['requests'] as List).isEmpty)
              const Text('No pending Patient requests.'),
            for (final row in data['requests'] as List)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Patient: ${row['patientName']}'),
                      SelectableText('Patient UID: ${row['patientUid']}'),
                      SelectableText('Request: ${row['requestId']}'),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () => _send({
                              'action': 'accept',
                              'requestId': row['requestId'],
                            }),
                            child: const Text('Accept link'),
                          ),
                          OutlinedButton(
                            onPressed: () => _send({
                              'action': 'reject',
                              'requestId': row['requestId'],
                            }),
                            child: const Text('Reject link'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            const Text(
              'Unlink requests',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            if ((data['unlinkRequests'] as List).isEmpty)
              const Text('No pending unlink requests.'),
            for (final row in data['unlinkRequests'] as List)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Patient: ${row['patientName']}'),
                      SelectableText('Patient UID: ${row['patientUid']}'),
                      SelectableText('Unlink request: ${row['requestId']}'),
                      SelectableText('Link to end: ${row['linkId']}'),
                      const Text(
                        'Approval ends this link and its monitoring access. Existing emergencies are kept.',
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () => _send({
                              'action': 'approve_unlink',
                              'requestId': row['requestId'],
                            }),
                            child: const Text('Approve unlink'),
                          ),
                          OutlinedButton(
                            onPressed: () => _send({
                              'action': 'reject_unlink',
                              'requestId': row['requestId'],
                            }),
                            child: const Text('Reject unlink'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
          OutlinedButton(
            onPressed: _busy || account == null ? null : _load,
            child: const Text('Reload link status'),
          ),
        ],
      ),
    );
  }
}
