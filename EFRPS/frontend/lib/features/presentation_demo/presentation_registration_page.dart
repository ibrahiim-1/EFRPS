import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../../core/accounts/account_profile_models.dart';
import '../../core/accounts/account_profile_schema.dart';
import '../../core/accounts/presentation_accounts.dart';
import '../../core/auth/auth_models.dart';
import '../../core/auth/firebase_auth_service.dart';
import '../../core/hospital_registration/hospital_registration_models.dart';
import '../../core/push/push_bridge_transport.dart';
import '../../core/push/push_registration_credentials.dart';
import '../../firebase_options.dart';
import '../auth/presentation/hospital_registration_screen.dart';

class PresentationRegistrationPage extends StatefulWidget {
  const PresentationRegistrationPage({
    super.key,
    required this.transport,
    required this.initialRole,
  });

  final PushBridgeTransport transport;
  final AccountRole initialRole;

  @override
  State<PresentationRegistrationPage> createState() =>
      _PresentationRegistrationPageState();
}

class _PresentationRegistrationPageState
    extends State<PresentationRegistrationPage> {
  static const _appName = 'efrps-presentation-registration';
  final _name = TextEditingController();
  late AccountRole _role = widget.initialRole;
  FirebaseAuth? _auth;
  PresentationAccounts? _accounts;
  AccountProfile? _profile;
  bool _verified = false;
  bool _checked = false;
  bool _busy = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final app = Firebase.apps.any((app) => app.name == _appName)
          ? Firebase.app(_appName)
          : await Firebase.initializeApp(
              name: _appName,
              options: DefaultFirebaseOptions.android,
            ).timeout(const Duration(seconds: 20));
      if (!mounted) return;
      final auth = FirebaseAuth.instanceFor(app: app);
      _auth = auth;
      _accounts = PresentationAccounts(
        credentialsFromFirebaseAuth(auth),
        widget.transport,
      );
      await _refresh();
    } catch (_) {
      _message = 'Could not open account setup. Reopen the page and try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final auth = _auth!;
    await auth.currentUser?.reload();
    final user = auth.currentUser;
    _checked = false;
    _profile = null;
    _verified = user?.emailVerified ?? false;
    if (user != null && _verified) {
      await user.getIdToken(true);
      _profile = await _accounts!.fetchOwnProfile(
        identity: AuthenticatedIdentity(uid: user.uid),
      );
      _checked = true;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on AuthException catch (error) {
      _message = error.message;
    } on PresentationAccountFailure catch (error) {
      _message = error.status == 409
          ? 'This account already has a registration. Check account status.'
          : 'Account setup could not be saved or loaded. Check the backend and try again.';
    } catch (_) {
      _message = 'This step could not be completed. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _authenticate(
    String email,
    String password, {
    required bool create,
  }) => _run(() async {
    final service = FirebaseAuthService(firebaseAuth: _auth!);
    if (create) {
      await service.createAccount(email: email, password: password);
    } else {
      await service.signIn(email: email, password: password);
    }
    await _refresh();
  });

  Future<void> _hospital() async {
    final user = _auth!.currentUser!;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => HospitalRegistrationScreen(
          backLabel: 'Back to account setup',
          initialOfficialEmail: user.email,
          submitWithCoordinates: (operationId, details, latitude, longitude) async {
            try {
              final result = await _accounts!.request({
                'action': 'request_hospital',
                'details': {
                  'name': details.hospitalName,
                  'email': details.officialEmail,
                  'contact': details.contactNumber,
                  'address': details.address,
                  'latitude': latitude,
                  'longitude': longitude,
                },
              }, uid: user.uid);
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
                'Request could not be saved. Use your verified account email and reload status before retrying.',
              );
            }
          },
        ),
      ),
    );
    if (mounted) await _run(_refresh);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String _roleLabel(AccountRole role) => switch (role) {
    AccountRole.patient => 'Patient',
    AccountRole.caretaker => 'Caretaker',
    AccountRole.hospital => 'Hospital',
    AccountRole.admin => 'Admin',
  };

  @override
  Widget build(BuildContext context) {
    final user = _auth?.currentUser;
    final profile = _profile;
    return Scaffold(
      appBar: AppBar(title: const Text('Account registration')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_message case final message?) Text(message),
          if (_auth != null && user == null)
            PresentationRegistrationCredentials(
              busy: _busy,
              authenticate: _authenticate,
            ),
          if (user != null) ...[
            if (user.email case final email?) Text(email),
            if (!_verified) ...[
              const Text('Verify your email to continue.'),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        await user.sendEmailVerification();
                        _message =
                            'Verification email sent. Open the link, then tap Check account status.';
                      }),
                child: const Text('Send verification email'),
              ),
            ],
            if (profile != null) ...[
              Text('${_roleLabel(profile.role)} account'),
              Text(switch (profile.status) {
                AccountStatus.pending => 'Pending Admin approval',
                AccountStatus.rejected => 'Registration rejected',
                AccountStatus.inactive => 'Account inactive',
                AccountStatus.deleting => 'Account deletion is in progress',
                AccountStatus.deleted => 'Account deleted',
                AccountStatus.active =>
                  'Account ready. Return to the menu and sign in to your workspace.',
              }),
            ],
            if (_verified && _checked && profile == null) ...[
              Wrap(
                spacing: 8,
                children: [
                  for (final role in [
                    AccountRole.patient,
                    AccountRole.caretaker,
                    AccountRole.hospital,
                  ])
                    ChoiceChip(
                      label: Text(_roleLabel(role)),
                      selected: _role == role,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _role = role),
                    ),
                ],
              ),
              if (_role == AccountRole.hospital)
                FilledButton(
                  onPressed: _busy ? null : _hospital,
                  child: const Text('Register a hospital'),
                )
              else ...[
                TextField(
                  controller: _name,
                  maxLength: 100,
                  enabled: !_busy,
                  decoration: const InputDecoration(labelText: 'Full name'),
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          final name = _name.text.trim();
                          if (name.isEmpty) {
                            _message = 'Enter your full name.';
                            return;
                          }
                          _profile = await _accounts!.createInitialProfile(
                            identity: AuthenticatedIdentity(uid: user.uid),
                            displayName: name,
                            role: _role,
                          );
                        }),
                  child: const Text('Finish registration'),
                ),
              ],
            ],
            OutlinedButton(
              onPressed: _busy ? null : () => _run(_refresh),
              child: const Text('Check account status'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      await _auth!.signOut();
                      _verified = _checked = false;
                      _profile = null;
                      if (mounted) {
                        _name.clear();
                      }
                    }),
              child: const Text('Sign out of account setup'),
            ),
          ],
        ],
      ),
    );
  }
}

class PresentationRegistrationCredentials extends StatefulWidget {
  const PresentationRegistrationCredentials({
    super.key,
    required this.busy,
    required this.authenticate,
  });

  final bool busy;
  final Future<void> Function(
    String email,
    String password, {
    required bool create,
  })
  authenticate;

  @override
  State<PresentationRegistrationCredentials> createState() =>
      _PresentationRegistrationCredentialsState();
}

class _PresentationRegistrationCredentialsState
    extends State<PresentationRegistrationCredentials> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  String? _confirmationError;

  Future<void> _submit({required bool create}) async {
    if (widget.busy) return;
    final password = _password.text;
    final confirmation = _confirmation.text;
    setState(() {
      _confirmationError = !create
          ? null
          : confirmation.isEmpty
          ? 'Confirm your password.'
          : confirmation != password
          ? 'Passwords do not match.'
          : null;
    });
    if (_confirmationError != null) return;
    try {
      await widget.authenticate(_email.text, password, create: create);
    } finally {
      if (mounted) {
        _password.clear();
        _confirmation.clear();
      }
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Create an account or sign in to continue account setup.'),
      TextField(
        controller: _email,
        decoration: const InputDecoration(labelText: 'Email'),
        keyboardType: TextInputType.emailAddress,
        enabled: !widget.busy,
      ),
      TextField(
        controller: _password,
        decoration: const InputDecoration(labelText: 'Password'),
        obscureText: true,
        enabled: !widget.busy,
      ),
      TextField(
        controller: _confirmation,
        decoration: InputDecoration(
          labelText: 'Confirm password',
          errorText: _confirmationError,
        ),
        obscureText: true,
        enabled: !widget.busy,
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: widget.busy ? null : () => _submit(create: true),
        child: const Text('Create account'),
      ),
      TextButton(
        onPressed: widget.busy ? null : () => _submit(create: false),
        child: const Text('Sign in to account setup'),
      ),
    ],
  );
}
