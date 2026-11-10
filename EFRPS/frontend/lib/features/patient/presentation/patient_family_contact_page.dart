import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/hospital_access/authenticated_hospital_client.dart';

class PatientFamilyContactPage extends StatefulWidget {
  const PatientFamilyContactPage({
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
  State<PatientFamilyContactPage> createState() => _ContactState();
}

class _ContactState extends State<PatientFamilyContactPage> {
  final _email = TextEditingController();
  bool _enabled = false, _busy = false, _loaded = false;
  String? _revision, _message;
  int _serial = 0;
  bool get _current => mounted && widget.isCurrent();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _serial++;
    _email.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _request(Map<String, Object?> body) async {
    final reply = await widget.client.request(
      uid: widget.uid,
      expected: HospitalAccessContext(
        uid: widget.uid,
        role: AccountRole.patient,
      ),
      body: body,
    );
    if (!_current ||
        reply.context.uid != widget.uid ||
        reply.context.role != AccountRole.patient ||
        reply.context.hospitalId != null) {
      throw const HospitalAccessFailure(403);
    }
    return reply.result;
  }

  void _apply(Map<String, dynamic> data) {
    final email = data['email'], revision = data['revision'];
    if (data.length != 3 ||
        !data.keys.every({'email', 'enabled', 'revision'}.contains) ||
        data['enabled'] is! bool ||
        (revision == null
            ? email != null || data['enabled'] != false
            : revision is! String ||
                  revision.isEmpty ||
                  revision.length > 256 ||
                  email is! String ||
                  email.isEmpty ||
                  email.length > 254 ||
                  email.contains('\r') ||
                  email.contains('\n'))) {
      throw const FormatException('Invalid family contact');
    }
    _email.text = email as String? ?? '';
    _revision = revision as String?;
    _enabled = data['enabled'] as bool;
    _loaded = true;
    _busy = false;
  }

  void _failed(int serial, {bool saving = false}) {
    if (!_current || serial != _serial) return;
    setState(() {
      _email.clear();
      _revision = null;
      _enabled = _busy = _loaded = false;
      _message = saving
          ? 'Save not confirmed. Reload saved contact before trying again.'
          : 'Family contact unavailable. Reload or check your account.';
    });
  }

  Future<void> _load() async {
    if (!_current || _busy) return;
    final serial = ++_serial;
    setState(() {
      _busy = true;
      _loaded = false;
      _email.clear();
      _revision = null;
      _enabled = false;
      _message = null;
    });
    try {
      final result = await _request({'action': 'family_contact'});
      if (!_current || serial != _serial) return;
      setState(() => _apply(result));
    } catch (_) {
      _failed(serial);
    }
  }

  Future<void> _save() async {
    if (!_current || !_loaded || _busy) return;
    if (_email.text.trim().isEmpty) {
      setState(() => _message = 'Enter one family email address.');
      return;
    }
    final serial = ++_serial;
    final body = <String, Object?>{
      'action': 'save_family_contact',
      'email': _email.text.trim(),
      'enabled': _enabled,
      'revision': _revision,
    };
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result = await _request(body);
      if (!_current || serial != _serial) return;
      setState(() {
        _apply(result);
        _message = _enabled
            ? 'Family email saved. Alerts enabled.'
            : 'Family email saved. Alerts disabled.';
      });
    } catch (error) {
      if (_current &&
          serial == _serial &&
          error is HospitalAccessFailure &&
          error.status == 400) {
        setState(() {
          _busy = false;
          _message = 'Enter one valid family email address.';
        });
      } else {
        _failed(serial, saving: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Family email contact'),
      leading: IconButton(
        tooltip: 'Close family email contact',
        icon: const Icon(Icons.arrow_back),
        onPressed: widget.onClose,
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Choose one family member who agrees to receive emergency emails. For this demo, use an inbox you control.',
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) Text(_message!),
        TextField(
          controller: _email,
          enabled: _loaded && !_busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Family email address'),
        ),
        SwitchListTile(
          title: const Text('Enable family emergency emails'),
          value: _enabled,
          onChanged: _loaded && !_busy
              ? (value) => setState(() => _enabled = value)
              : null,
        ),
        const Text(
          'Disabling email keeps caretaker alerts and hospital routing enabled. Saving does not send a message or resend an old emergency.',
        ),
        FilledButton(
          onPressed: _loaded && !_busy ? _save : null,
          child: const Text('Save family email'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : _load,
          child: const Text('Reload saved contact'),
        ),
      ],
    ),
  );
}
