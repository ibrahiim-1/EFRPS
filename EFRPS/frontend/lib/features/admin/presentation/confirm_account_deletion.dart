import 'package:flutter/material.dart';

import '../../../core/accounts/presentation_accounts.dart';

Future<bool> confirmAccountDeletion(
  BuildContext context, {
  required PresentationAccounts accounts,
  required String adminUid,
  required String role,
  required String target,
}) async {
  final action = {'role': role, 'target': target};
  final preview = await accounts.request({
    'action': 'preview_delete',
    ...action,
  }, uid: adminUid);
  if (!context.mounted) return false;
  final canDelete = preview['canDelete'] == true;
  final hasLogin = preview['hasLogin'] == true;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        canDelete
            ? 'Permanently delete account?'
            : 'Firebase deletion unavailable',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(preview['displayName'] as String),
            if (preview['authEmail'] case final String email)
              SelectableText(email),
            SelectableText(target),
            const SizedBox(height: 12),
            Text(
              !canDelete
                  ? 'This login still exists in Firebase. The backend needs a credential with permission to delete it.'
                  : hasLogin
                  ? 'This removes the Firebase login and frees its email for a new account. Past incident records are kept.'
                  : 'This removes the local record from the active lists. Past incident records are kept.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(canDelete ? 'Cancel' : 'Close'),
        ),
        if (canDelete)
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete permanently'),
          ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  final result = await accounts.request({
    'action': 'delete_account',
    ...action,
    'confirmation': preview['confirmation'],
  }, uid: adminUid);
  if (result['status'] != 'deleted') {
    throw const PresentationAccountFailure(503);
  }
  return true;
}
