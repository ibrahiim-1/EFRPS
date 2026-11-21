import 'package:flutter/material.dart';

import '../../core/accounts/account_profile_service.dart';
import '../../core/accounts/account_session_controller.dart';
import '../../core/accounts/account_session_state.dart';
import '../../core/accounts/presentation_accounts.dart';
import '../../core/session/display_name_update_workflow_controller.dart';

class PresentationProfilePage extends StatefulWidget {
  const PresentationProfilePage({
    super.key,
    required this.accountSession,
    required this.profiles,
    required this.account,
  });

  final AccountSessionController accountSession;
  final AccountProfileService profiles;
  final AccountSessionReady account;

  @override
  State<PresentationProfilePage> createState() =>
      _PresentationProfilePageState();
}

class _PresentationProfilePageState extends State<PresentationProfilePage> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.account.profile.displayName,
  );
  late final _workflow = DisplayNameUpdateWorkflowController(
    accountSession: widget.accountSession,
    profileService: widget.profiles,
  );

  String? _validateName(String? value) {
    final name = value?.trim() ?? '';
    if (name.length < 2 ||
        name.length > 100 ||
        name.runes.any((code) => code < 32) ||
        name.toLowerCase() == widget.account.identity.uid.toLowerCase()) {
      return 'Enter a full name of 2 to 100 characters.';
    }
    return null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    await _workflow.save(
      identity: widget.account.identity,
      displayName: _name.text,
    );
    if (!mounted || !_workflow.hasSuccessResult) return;
    if (ModalRoute.isCurrentOf(context) == true) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Profile saved.')));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _workflow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit profile')),
    body: ListenableBuilder(
      listenable: Listenable.merge([widget.accountSession, _workflow]),
      builder: (context, _) {
        final current = widget.accountSession.state;
        if (current is! AccountSessionReady ||
            current.identity != widget.account.identity ||
            current.profile.role != widget.account.profile.role) {
          return const Center(
            child: Text('Profile unavailable. Sign in again.'),
          );
        }
        final inFlight = _workflow.isInFlight;
        final error = _workflow.lastError;
        return Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text('Email · ${current.profile.email}'),
              TextFormField(
                controller: _name,
                enabled: !inFlight,
                maxLength: 100,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Full name'),
                validator: _validateName,
              ),
              if (error != null)
                Text(
                  error is PresentationAccountFailure && error.status == 409
                      ? 'Account changed while saving. Try again.'
                      : 'Could not confirm the saved profile. Try again.',
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: inFlight ? null : _save,
                child: Text(inFlight ? 'Saving profile…' : 'Save profile'),
              ),
            ],
          ),
        );
      },
    ),
  );
}
