import 'package:flutter/material.dart';

import '../../../core/auth/auth_models.dart';
import '../../../core/auth/auth_session_controller.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../../admin/presentation/admin_dashboard_screen.dart';
import '../../caretaker/presentation/caretaker_dashboard_screen.dart';
import '../../caretaker/presentation/caretaker_record_access.dart';
import '../../hospital/presentation/hospital_dashboard_screen.dart';
import '../../patient/presentation/patient_dashboard_screen.dart';
import 'forgot_password_screen.dart';
import 'hospital_registration_screen.dart';
import 'registration_screen.dart';

/// Login screen matching Figure 4.8(a) from the project report.
class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    this.authSession,
    this.allowAccountActions = true,
    this.allowPasswordReset,
    this.onCreateAccount,
    this.header,
  });

  /// Explicit session for controlled shells that do not expose the full app.
  /// Null retains the normal AppSessionScope behavior.
  final AuthSessionController? authSession;
  final bool allowAccountActions;
  final bool? allowPasswordReset;
  final VoidCallback? onCreateAccount;
  final Widget? header;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _submitting = false;

  static final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final scope = AppSessionScope.maybeOf(context);
    final authSession = widget.authSession ?? scope?.authSession;
    if (authSession == null) {
      _showMessage(
        'Sign-in is unavailable because account services were not provided.',
      );
      return;
    }

    _submitting = true;
    setState(() {});
    final email = _emailController.text;
    final password = _passwordController.text;
    try {
      await authSession.signIn(email: email, password: password);
      // Keep submitting locked; AccountSessionGate replaces this screen.
      // Dashboard entry is driven only by AccountSessionReady — not this future.
    } on AuthException catch (error) {
      if (!mounted) {
        return;
      }
      _submitting = false;
      setState(() {});
      _showMessage(error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      _submitting = false;
      setState(() {});
      _showMessage('Sign-in failed. Please try again.');
    }
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) {
      return 'Email address is required.';
    }
    if (!_emailPattern.hasMatch(email)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  String? _validatePassword(String? value) {
    // Do not trim: preserve the password exactly as entered.
    if (value == null || value.isEmpty) {
      return 'Password is required.';
    }
    return null;
  }

  String? _registrationAuthFailureMessage(AppSessionScope? scope) {
    final workflow = scope?.registrationWorkflow;
    if (workflow == null || workflow.pendingUid != null) {
      return null;
    }
    final error = workflow.lastError;
    if (error is AuthException) {
      return error.message;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.maybeOf(context);
    final registrationError = _registrationAuthFailureMessage(scope);

    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 64,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppTheme.formMaxWidth,
                    ),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (widget.header != null) ...[
                            widget.header!,
                            const SizedBox(height: 24),
                          ],
                          const Text(
                            'EFRPS',
                            style: TextStyle(
                              color: AppColors.teal,
                              fontSize: 31,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Elderly Fall Risk Prediction System',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 15,
                              fontWeight: FontWeight.w400,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 40),
                          const Text(
                            'Welcome back',
                            style: TextStyle(
                              color: AppColors.navy,
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Sign in to your account.',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 17,
                              fontWeight: FontWeight.w400,
                              height: 1.3,
                            ),
                          ),
                          if (registrationError != null) ...[
                            const SizedBox(height: 16),
                            Text(
                              registrationError,
                              style: const TextStyle(
                                color: AppColors.navy,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                height: 1.3,
                              ),
                            ),
                          ],
                          const SizedBox(height: 32),
                          const Text(
                            'Email address',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email],
                            decoration: const InputDecoration(
                              hintText: 'Enter your email address',
                            ),
                            validator: _validateEmail,
                          ),
                          const SizedBox(height: 20),
                          const Text(
                            'Password',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.password],
                            onFieldSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              hintText: 'Enter your password',
                              suffixIcon: IconButton(
                                tooltip: _obscurePassword
                                    ? 'Show password'
                                    : 'Hide password',
                                onPressed: () {
                                  setState(() {
                                    _obscurePassword = !_obscurePassword;
                                  });
                                },
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  color: AppColors.muted,
                                ),
                              ),
                            ),
                            validator: _validatePassword,
                          ),
                          const SizedBox(height: 8),
                          if (widget.allowPasswordReset ??
                              widget.allowAccountActions)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => ForgotPasswordScreen(
                                        authSession: widget.authSession,
                                        initialEmail: _emailController.text
                                            .trim(),
                                      ),
                                    ),
                                  );
                                },
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text('Forgot password?'),
                              ),
                            ),
                          const SizedBox(height: 24),
                          FilledButton(
                            onPressed: _submitting ? null : _submit,
                            child: _submitting
                                ? const SizedBox(
                                    height: 22,
                                    width: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppColors.white,
                                    ),
                                  )
                                : const Text('Sign in'),
                          ),
                          const SizedBox(height: 28),
                          if (widget.onCreateAccount case final open?)
                            TextButton(
                              onPressed: _submitting ? null : open,
                              child: const Text('Create account'),
                            )
                          else if (widget.allowAccountActions)
                            TextButton(
                              onPressed: _submitting
                                  ? null
                                  : () {
                                      scope?.registrationWorkflow
                                          .clearAuthFailure();
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              const RegistrationScreen(),
                                        ),
                                      );
                                    },
                              child: const Text(
                                'New to EFRPS? Create an account',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          const SizedBox(height: 8),
                          if (widget.allowAccountActions)
                            TextButton(
                              onPressed: _submitting
                                  ? null
                                  : () {
                                      final page =
                                          const HospitalRegistrationScreen();
                                      if (scope?.developmentPreview != null) {
                                        scope!.openDevelopmentPreview(page);
                                      } else {
                                        Navigator.of(context).push(
                                          MaterialPageRoute<void>(
                                            builder: (_) => page,
                                          ),
                                        );
                                      }
                                    },
                              child: const Text('Register a hospital'),
                            ),
                          // Explicit preview shell only — not kDebugMode.
                          // Emulator entry sets enableDevelopmentPreviews:false.
                          if (widget.allowAccountActions &&
                              scope?.developmentPreview != null) ...[
                            const SizedBox(height: 16),
                            TextButton(
                              onPressed: () {
                                scope!.openDevelopmentPreview(
                                  const PatientDashboardScreen(
                                    isDevelopmentPreview: true,
                                  ),
                                );
                              },
                              child: const Text(
                                'Development preview: Patient dashboard',
                                textAlign: TextAlign.center,
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                scope!.openDevelopmentPreview(
                                  const CaretakerDashboardScreen(
                                    isDevelopmentPreview: true,
                                  ),
                                  settings: const RouteSettings(
                                    name: kCaretakerDashboardRouteName,
                                  ),
                                );
                              },
                              child: const Text(
                                'Development preview: Caretaker dashboard',
                                textAlign: TextAlign.center,
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                scope!.openDevelopmentPreview(
                                  const HospitalDashboardScreen(
                                    isDevelopmentPreview: true,
                                  ),
                                );
                              },
                              child: const Text(
                                'Development preview: Hospital dashboard',
                                textAlign: TextAlign.center,
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                scope!.openDevelopmentPreview(
                                  const AdminDashboardScreen(
                                    isDevelopmentPreview: true,
                                  ),
                                );
                              },
                              child: const Text(
                                'Development preview: Admin dashboard',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
