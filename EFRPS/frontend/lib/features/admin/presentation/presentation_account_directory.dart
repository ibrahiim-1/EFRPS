import 'package:flutter/material.dart';

import '../../../core/accounts/account_profile_models.dart';
import '../../../core/accounts/account_profile_schema.dart';
import '../../../core/accounts/presentation_accounts.dart';
import 'confirm_account_deletion.dart';

class PresentationAccountDirectory extends StatefulWidget {
  const PresentationAccountDirectory({
    super.key,
    required this.accounts,
    required this.adminUid,
  });

  final PresentationAccounts accounts;
  final String adminUid;

  @override
  State<PresentationAccountDirectory> createState() =>
      _PresentationAccountDirectoryState();
}

class _PresentationAccountDirectoryState
    extends State<PresentationAccountDirectory> {
  AccountRole _role = AccountRole.patient;
  List<AccountProfile> _rows = const [];
  bool _busy = false;
  bool _failed = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({Future<void> Function()? update}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await update?.call();
      final result = await widget.accounts.request({
        'action': 'accounts',
        'role': _role.wireValue,
      }, uid: widget.adminUid);
      final rows = (result['accounts'] as List)
          .map(PresentationAccounts.parseProfile)
          .toList();
      if (mounted) setState(() => _rows = rows);
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _rows = const [];
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm(AccountProfile account) async {
    final action = account.status == AccountStatus.active
        ? 'Deactivate'
        : 'Reactivate';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$action account?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(account.displayName), SelectableText(account.uid)],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _load(
        update: () async {
          await widget.accounts.request({
            'action': 'set_status',
            'uid': account.uid,
            'status': account.status == AccountStatus.active
                ? 'inactive'
                : 'active',
          }, uid: widget.adminUid);
        },
      );
    }
  }

  Future<void> _delete(AccountProfile account) => _load(
    update: () async {
      final deleted = await confirmAccountDeletion(
        context,
        accounts: widget.accounts,
        adminUid: widget.adminUid,
        role: account.role.wireValue,
        target: account.uid,
      );
      if (mounted && deleted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Account deleted.')));
      }
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Manage accounts')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final (role, label) in [
              (AccountRole.patient, 'Patients'),
              (AccountRole.caretaker, 'Caretakers'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _role == role,
                onSelected: _busy
                    ? null
                    : (_) {
                        setState(() {
                          _role = role;
                          _rows = const [];
                        });
                        _load();
                      },
              ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        TextField(
          decoration: const InputDecoration(
            labelText: 'Search by name or account ID',
          ),
          onChanged: (value) =>
              setState(() => _query = value.trim().toLowerCase()),
        ),
        if (_failed)
          const Text(
            'Could not update or load the account list. Reload to check its current state.',
          ),
        if (!_failed && !_busy && _rows.isEmpty)
          const Text('No accounts found.'),
        for (final account in _rows.where(
          (account) =>
              account.displayName.toLowerCase().contains(_query) ||
              account.uid.toLowerCase().contains(_query),
        ))
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  title: Text(account.displayName),
                  subtitle: Text(switch (account.status) {
                    AccountStatus.active => 'Active',
                    AccountStatus.deleting => 'Deletion incomplete',
                    _ => 'Inactive',
                  }),
                ),
                Wrap(
                  children: [
                    if (account.status != AccountStatus.deleting)
                      TextButton(
                        onPressed: _busy ? null : () => _confirm(account),
                        child: Text(
                          account.status == AccountStatus.active
                              ? 'Deactivate'
                              : 'Reactivate',
                        ),
                      ),
                    if (account.status != AccountStatus.active)
                      TextButton(
                        onPressed: _busy ? null : () => _delete(account),
                        child: Text(
                          account.status == AccountStatus.deleting
                              ? 'Finish deletion'
                              : 'Delete account',
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        OutlinedButton(
          onPressed: _busy ? null : _load,
          child: const Text('Reload accounts'),
        ),
      ],
    ),
  );
}
