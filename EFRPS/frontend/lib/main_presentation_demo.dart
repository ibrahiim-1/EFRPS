import 'package:flutter/material.dart';

import 'features/presentation_demo/presentation_demo_app.dart';
import 'main_authenticated_enrollment_demo.dart' as bootstrap;

void main() => bootstrap.startAuthenticatedEnrollmentDemo(
  emergencyDemo: true,
  usePresentationAccounts: true,
  appBuilder: (scope) => PresentationDemoApp(scope: scope),
  startupSplash: const _PresentationSplash(),
);

class _PresentationSplash extends StatelessWidget {
  const _PresentationSplash();

  @override
  Widget build(BuildContext context) => const MaterialApp(
    title: 'EFRPS',
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      backgroundColor: Color(0xFFECF3F5),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Image(
              image: AssetImage('assets/branding/efrps_splash.png'),
              width: 280,
              fit: BoxFit.contain,
              semanticLabel: 'EFRPS Monitoring System',
            ),
          ),
        ),
      ),
    ),
  );
}
