import 'package:flutter/material.dart';

import '../../../core/hospital_registration/hospital_registration_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/presentation/hospital_registration_screen.dart';

/// Registration and review for the loopback Hospital/Admin emulator demo.
class HospitalEmulatorDirectoryPage extends StatefulWidget {
  const HospitalEmulatorDirectoryPage({
    super.key,
    required this.send,
    this.readable = false,
    this.deleteRegistration,
  });

  final Future<Map<String, dynamic>> Function(Map<String, Object?>) send;
  final bool readable;
  final Future<bool> Function(String)? deleteRegistration;

  @override
  State<HospitalEmulatorDirectoryPage> createState() =>
      _HospitalEmulatorDirectoryPageState();
}

class _HospitalEmulatorDirectoryPageState
    extends State<HospitalEmulatorDirectoryPage> {
  List<Map<String, dynamic>> _registrations = const [];
  bool _busy = false;
  String? _error;
  String _statusFilter = 'pending';

  @override
  void initState() {
    super.initState();
    _update();
  }

  Future<void> _update({
    String action = 'registrations',
    String? id,
    String? value,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.send({
        'actor': 'admin',
        'action': action,
        'hospital': ?id,
        'value': ?value,
      });
      if (!mounted) return;
      setState(() {
        _registrations = (result['registrations'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _registrations = const [];
        _busy = false;
        _error = 'Directory request failed. Reload and try again.';
      });
    }
  }

  Future<void> _register() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => HospitalRegistrationScreen(
          backLabel: 'Back to hospital directory',
          submitWithCoordinates: (operationId, details, latitude, longitude) async {
            try {
              final result = await widget.send({
                'actor': 'registration',
                'action': 'register',
                'hospital': operationId,
                'details': {
                  'name': details.hospitalName,
                  'email': details.officialEmail,
                  'contact': details.contactNumber,
                  'address': details.address,
                  'latitude': latitude,
                  'longitude': longitude,
                },
              });
              return HospitalRegistrationRequest(
                requestId: result['registrationId'] as String,
                submissionOperationId: operationId,
                details: details,
                submittedAt: DateTime.now(),
                status: HospitalRegistrationStatus.pending,
              );
            } catch (_) {
              throw const HospitalRegistrationServiceException(
                HospitalRegistrationServiceErrorCode.validationFailed,
                'Registration could not be saved. Check the details and retry.',
              );
            }
          },
        ),
      ),
    );
    if (mounted) await _update();
  }

  Future<void> _delete(String id) async {
    if (_busy || widget.deleteRegistration == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final deleted = await widget.deleteRegistration!(id);
      if (!mounted) return;
      if (deleted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Hospital account deleted.')),
        );
      }
      setState(() => _busy = false);
      await _update();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error =
            'Deletion could not be confirmed. Reload and check its current status.';
      });
    }
  }

  Widget _registrationCard(Map<String, dynamic> registration) {
    final id = registration['id'] as String;
    final status = registration['status'] as String;
    final active = registration['active'] == true;
    if (widget.readable) return _readableRegistration(registration);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(registration['name'] as String),
            Text(registration['address'] as String),
            Text('${registration['latitude']}, ${registration['longitude']}'),
            Text(
              status == 'approved'
                  ? (active ? 'Approved and active' : 'Approved and inactive')
                  : status == 'pending'
                  ? 'Pending review'
                  : 'Rejected',
            ),
            if (status == 'pending')
              Wrap(
                spacing: 8,
                children: [
                  for (final decision in {
                    'approved': 'Approve',
                    'rejected': 'Reject',
                  }.entries)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _update(
                              action: 'review',
                              id: id,
                              value: decision.key,
                            ),
                      child: Text(decision.value),
                    ),
                ],
              ),
            if (status == 'approved')
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _update(
                        action: 'availability',
                        id: id,
                        value: active ? 'inactive' : 'active',
                      ),
                child: Text(active ? 'Deactivate' : 'Activate'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _readableRegistration(Map<String, dynamic> registration) {
    final id = registration['id'] as String;
    final status = registration['status'] as String;
    final active = registration['active'] == true;
    final archived = registration['archived'] == true;
    final deleting = status == 'deleting';
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text(
              registration['name'] as String,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              deleting
                  ? 'Deletion incomplete'
                  : archived
                  ? 'Archived'
                  : status == 'pending'
                  ? 'Pending review'
                  : status == 'approved'
                  ? (active ? 'Approved and active' : 'Approved and inactive')
                  : 'Rejected',
            ),
          ),
          ExpansionTile(
            key: ValueKey('registration-details-$id-$status'),
            title: Text(
              status == 'pending' ? 'Open request' : 'Registration details',
            ),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text(registration['address'] as String),
              if (registration['email'] case final String email) Text(email),
              if (registration['contact'] case final String contact)
                Text(contact),
              SelectableText('Hospital ID: $id'),
              SelectableText(
                'Coordinates: ${registration['latitude']}, ${registration['longitude']}',
              ),
              if (status == 'pending') ...[
                const SizedBox(height: 8),
                const Text(
                  'Approval makes this hospital eligible for demo dispatch.',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _update(
                              action: 'review',
                              id: id,
                              value: 'approved',
                            ),
                      child: const Text('Approve'),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.statusDisconnectedTitle,
                      ),
                      onPressed: _busy
                          ? null
                          : () => _update(
                              action: 'review',
                              id: id,
                              value: 'rejected',
                            ),
                      child: const Text('Reject'),
                    ),
                  ],
                ),
              ],
              if (status == 'approved' && !archived)
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _update(
                          action: 'availability',
                          id: id,
                          value: active ? 'inactive' : 'active',
                        ),
                  child: Text(active ? 'Deactivate' : 'Activate'),
                ),
              if (status != 'pending' && !active && !deleting)
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _update(
                          action: 'availability',
                          id: id,
                          value: archived ? 'restore' : 'archive',
                        ),
                  child: Text(archived ? 'Restore' : 'Archive'),
                ),
              if (!active && widget.deleteRegistration != null)
                TextButton(
                  onPressed: _busy ? null : () => _delete(id),
                  child: Text(deleting ? 'Finish deletion' : 'Delete account'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.readable
        ? _registrations.where((row) {
            final archived = row['archived'] == true;
            if (row['status'] == 'deleting') return _statusFilter == 'deleting';
            return _statusFilter == 'archived'
                ? archived
                : !archived && row['status'] == _statusFilter;
          })
        : _registrations;
    final pending = _registrations
        .where((row) => row['status'] == 'pending')
        .length;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.readable ? 'Hospital requests' : 'Demo hospital directory',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.readable)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final (status, label) in [
                    ('pending', 'Pending ($pending)'),
                    ('approved', 'Approved'),
                    ('rejected', 'Rejected'),
                    ('archived', 'Archived'),
                    if (widget.deleteRegistration != null)
                      ('deleting', 'Deletion incomplete'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _statusFilter == status,
                      onSelected: (_) => setState(() => _statusFilter = status),
                    ),
                ],
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_error case final error?) Text(error),
          if (!_busy && _error == null && visible.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                widget.readable
                    ? 'No $_statusFilter hospital requests.'
                    : 'No hospital registrations yet.',
              ),
            ),
          for (final registration in visible) _registrationCard(registration),
          FilledButton(
            onPressed: _busy ? null : _register,
            child: const Text('Register a hospital'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : () => _update(),
            child: const Text('Reload registrations'),
          ),
        ],
      ),
    );
  }
}
