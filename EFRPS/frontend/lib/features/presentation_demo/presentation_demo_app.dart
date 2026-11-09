import 'package:flutter/material.dart';

import '../../core/push/io_push_bridge_transport.dart';
import '../../core/push/push_bridge_transport.dart';
import '../../core/theme/app_theme.dart';
import '../../main_hospital_emulator_demo.dart';
import '../authenticated_enrollment_demo/authenticated_enrollment_demo_app.dart';
import '../authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import '../hospital/presentation/authenticated_hospital_admin_page.dart';

/// Borrows the bootstrap's one Firebase account scope for the presentation.
class PresentationDemoApp extends StatefulWidget {
  const PresentationDemoApp({
    super.key,
    required this.scope,
    this.hospitalTransport = const IoPushBridgeTransport(),
  });

  final AuthenticatedEnrollmentDemoScope scope;
  final PushBridgeTransport hospitalTransport;

  @override
  State<PresentationDemoApp> createState() => _PresentationDemoAppState();
}

class _PresentationDemoAppState extends State<PresentationDemoApp>
    with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _visited = <int>{0};
  int _selected = 0;
  String? _openedAlertKey;
  static const _labels = [
    'Demo menu',
    'Patient monitoring',
    'Caretaker alerts',
    'Hospital / Admin',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.scope.emergency?.addListener(_alertChanged);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null) didChangeAppLifecycleState(lifecycle);
    WidgetsBinding.instance.addPostFrameCallback((_) => _alertChanged());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      widget.scope.emergency?.setForeground(state == AppLifecycleState.resumed);

  void _select(int index) {
    setState(() {
      _selected = index;
      _visited.add(index);
    });
  }

  void _alertChanged() {
    final key = widget.scope.emergency?.openedAlertKey;
    if (key == _openedAlertKey) return;
    _openedAlertKey = key;
    if (key == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.scope.emergency?.openedAlertKey != key) return;
      _navigator.currentState?.popUntil((route) => route.isFirst);
      _select(2);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    widget.scope.emergency?.removeListener(_alertChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget _menu() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      const Text(
        'EFRPS presentation demo',
        style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 12),
      const Text(
        'Patient monitoring uses a synthetic local fixture. Caretaker and '
        'Hospital/Admin use real Firebase login with local incident data and role fixtures.',
      ),
      const SizedBox(height: 20),
      for (var index = 1; index < _labels.length; index++)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FilledButton(
            onPressed: () => _select(index),
            child: Text(_labels[index]),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    title: 'EFRPS presentation demo',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    home: PopScope(
      canPop: _selected == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(0);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_labels[_selected]),
          leading: _selected == 0
              ? null
              : IconButton(
                  tooltip: 'Back to demo menu',
                  icon: const Icon(Icons.home_outlined),
                  onPressed: () => _select(0),
                ),
        ),
        body: Column(
          children: [
            if (widget.scope.emergency case final emergency?)
              ListenableBuilder(
                listenable: emergency,
                builder: (context, _) => emergency.banner == null
                    ? const SizedBox.shrink()
                    : MaterialBanner(
                        content: const Text(
                          'Caretaker emergency alert received.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () {
                              _select(2);
                              emergency.openBanner();
                            },
                            child: const Text('Open caretaker alert'),
                          ),
                        ],
                      ),
              ),
            Expanded(
              child: IndexedStack(
                index: _selected,
                children: [
                  _menu(),
                  if (_visited.contains(1))
                    HospitalEmulatorDemoPage(
                      key: const ValueKey('presentation-patient'),
                      transport: widget.hospitalTransport,
                      initialActor: 'patient',
                      patientOnly: true,
                      active: _selected == 1,
                    )
                  else
                    const SizedBox.shrink(),
                  if (_visited.contains(2))
                    AuthenticatedEnrollmentDemoApp(
                      scope: widget.scope,
                      embedded: true,
                    )
                  else
                    const SizedBox.shrink(),
                  if (_visited.contains(3))
                    AuthenticatedHospitalAdminPage(
                      key: const ValueKey('presentation-hospital'),
                      scope: widget.scope,
                      transport: widget.hospitalTransport,
                      active: _selected == 3,
                    )
                  else
                    const SizedBox.shrink(),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
