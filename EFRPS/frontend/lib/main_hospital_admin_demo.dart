import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/links/development_link_demo.dart';
import 'core/theme/app_theme.dart';
import 'features/admin/presentation/admin_dashboard_screen.dart';
import 'features/auth/presentation/hospital_registration_screen.dart';
import 'features/hospital/presentation/hospital_dashboard_screen.dart';

void main() {
  runApp(
    kDebugMode
        ? const DevelopmentLinkDemoHost(child: _HospitalAdminDemoApp())
        : const MaterialApp(
            home: Scaffold(
              body: Center(child: Text('This demo requires a debug build.')),
            ),
          ),
  );
}

class _HospitalAdminDemoApp extends StatelessWidget {
  const _HospitalAdminDemoApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'EFRPS Hospital / Admin demo',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    home: const _DemoMenu(),
  );
}

class _DemoMenu extends StatelessWidget {
  const _DemoMenu();
  static const _backLabel = 'Back to demo menu';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Hospital / Admin demo')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Local demo with fictional accounts and incidents. '
            'Changes last until the app restarts.',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => _open(
              context,
              const HospitalRegistrationScreen(backLabel: _backLabel),
            ),
            child: const Text('Register a hospital'),
          ),
          FilledButton(
            onPressed: () => _open(
              context,
              const AdminDashboardScreen(
                isDevelopmentPreview: true,
                backLabel: _backLabel,
              ),
            ),
            child: const Text('Open Admin review'),
          ),
          FilledButton(
            onPressed: () => _open(
              context,
              const HospitalDashboardScreen(
                isDevelopmentPreview: true,
                backLabel: _backLabel,
              ),
            ),
            child: const Text('Open Hospital dashboard'),
          ),
        ],
      ),
    ),
  );

  void _open(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }
}
