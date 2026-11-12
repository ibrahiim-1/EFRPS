import 'package:flutter/material.dart';

import '../../../core/hospital_registration/hospital_registration_models.dart';
import '../../auth/presentation/hospital_registration_screen.dart';

/// Registration and review for the loopback Hospital/Admin emulator demo.
class HospitalEmulatorDirectoryPage extends StatefulWidget {
  const HospitalEmulatorDirectoryPage({
    super.key,
    required this.send,
    this.readable = false,
  });

  final Future<Map<String, dynamic>> Function(Map<String, Object?>) send;
  final bool readable;

  @override
  State<HospitalEmulatorDirectoryPage> createState() =>
      _HospitalEmulatorDirectoryPageState();
}

class _HospitalEmulatorDirectoryPageState
    extends State<HospitalEmulatorDirectoryPage> {
  List<Map<String, dynamic>> _registrations = const [];
  bool _busy = false;
  String? _error;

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
    return Card(
      color: status == 'pending'
          ? Theme.of(context).colorScheme.secondaryContainer
          : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              registration['name'] as String,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              status == 'pending'
                  ? 'Pending review'
                  : status == 'approved'
                  ? (active ? 'Approved and active' : 'Approved and inactive')
                  : 'Rejected',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(registration['address'] as String),
            if (status == 'pending')
              Wrap(
                spacing: 8,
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
            if (status == 'approved')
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
            ExpansionTile(
              key: ValueKey('registration-details-$id'),
              title: const Text('Registration details'),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText('Hospital ID: $id'),
                SelectableText(
                  'Coordinates: ${registration['latitude']}, ${registration['longitude']}',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.readable ? 'Hospital registrations' : 'Demo hospital directory',
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Use fictional registrations. Approval makes a hospital available for demo dispatch.',
        ),
        if (widget.readable &&
            _error == null &&
            (!_busy || _registrations.isNotEmpty)) ...[
          Text(
            '${_registrations.where((row) => row['status'] == 'pending').length} pending review',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(
            '${_registrations.where((row) => row['status'] == 'approved' && row['active'] == true).length} approved and active in this list',
          ),
        ],
        FilledButton(
          onPressed: _busy ? null : _register,
          child: const Text('Register a hospital'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => _update(),
          child: const Text('Reload registrations'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error case final error?) Text(error),
        if (!_busy && _error == null && _registrations.isEmpty)
          const Text('No hospital registrations yet.'),
        if (widget.readable) ...[
          if (_registrations.any((row) => row['status'] == 'pending'))
            Text(
              'Needs approval',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          for (final registration in _registrations.where(
            (row) => row['status'] == 'pending',
          ))
            _registrationCard(registration),
          if (_registrations.any((row) => row['status'] != 'pending'))
            Text(
              'Reviewed registrations',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          for (final registration in _registrations.where(
            (row) => row['status'] != 'pending',
          ))
            _registrationCard(registration),
        ] else
          for (final registration in _registrations)
            _registrationCard(registration),
      ],
    ),
  );
}
