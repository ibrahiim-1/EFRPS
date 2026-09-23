import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/links/development_link_demo.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/login_screen.dart';

class EfrpsApp extends StatelessWidget {
  const EfrpsApp({super.key});

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: 'EFRPS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      home: const LoginScreen(),
    );

    // Demo link/profile/incident accounts and shared in-memory services exist
    // only in debug builds used by role previews. Release builds do not seed
    // or expose them.
    if (kDebugMode) {
      return DevelopmentLinkDemoHost(child: app);
    }
    return app;
  }
}
