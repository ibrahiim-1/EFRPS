import 'package:flutter/material.dart';

import '../../core/push/io_push_bridge_transport.dart';
import '../../core/push/push_bridge_transport.dart';
import '../../core/theme/app_theme.dart';
import '../../core/accounts/account_profile_schema.dart';
import '../../core/accounts/account_session_state.dart';
import '../authenticated_enrollment_demo/authenticated_enrollment_demo_app.dart';
import '../authenticated_enrollment_demo/authenticated_enrollment_demo_scope.dart';
import '../authenticated_enrollment_demo/demo_account_session.dart';
import '../hospital/presentation/authenticated_hospital_admin_page.dart';
import '../patient/presentation/authenticated_patient_monitoring_page.dart';
import '../patient/presentation/patient_monitoring_session.dart';
import '../patient/presentation/account_links_page.dart';

/// Borrows the Caretaker scope; owns separate Patient/Hospital login entries.
class PresentationDemoApp extends StatefulWidget {
  const PresentationDemoApp({
    super.key,
    required this.scope,
    this.hospitalTransport = const IoPushBridgeTransport(),
    this.patientSession,
    this.hospitalSession,
  });

  final AuthenticatedEnrollmentDemoScope scope;
  final PushBridgeTransport hospitalTransport;
  final PatientMonitoringSession? patientSession;
  final DemoAccountSession? hospitalSession;

  @override
  State<PresentationDemoApp> createState() => _PresentationDemoAppState();
}

class _PresentationDemoAppState extends State<PresentationDemoApp>
    with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _visited = <int>{0};
  int _selected = 0;
  String? _openedAlertKey;
  bool _caretakerLinksOpen = false;
  String? _caretakerPatientUid, _caretakerPatientLink;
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
    widget.scope.accountSession.addListener(_caretakerAccountChanged);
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

  void _caretakerAccountChanged() {
    if (mounted) {
      setState(() {
        _caretakerLinksOpen = false;
        _caretakerPatientUid = _caretakerPatientLink = null;
      });
    }
  }

  void _alertChanged() {
    final key = widget.scope.emergency?.openedAlertKey;
    if (key == _openedAlertKey) return;
    _openedAlertKey = key;
    if (key == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.scope.emergency?.openedAlertKey != key) return;
      _navigator.currentState?.popUntil((route) => route.isFirst);
      _caretakerLinksOpen = false;
      _caretakerPatientUid = _caretakerPatientLink = null;
      _select(2);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    widget.scope.emergency?.removeListener(_alertChanged);
    widget.scope.accountSession.removeListener(_caretakerAccountChanged);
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
        'Patient, Caretaker and Hospital/Admin use real Firebase login. '
        'Each area keeps its own login so Caretaker alerts can stay signed in. '
        'Incidents, roles and caretaker links use local demo data. Hardware is paused.',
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
                    widget.patientSession != null
                        ? AuthenticatedPatientMonitoringPage(
                            key: const ValueKey('presentation-patient'),
                            scope: widget.patientSession!,
                            transport: widget.hospitalTransport,
                            active: _selected == 1,
                          )
                        : PatientMonitoringEntry(
                            key: const ValueKey('presentation-patient'),
                            config: widget.scope.config,
                            transport: widget.hospitalTransport,
                            active: _selected == 1,
                          )
                  else
                    const SizedBox.shrink(),
                  if (_visited.contains(2))
                    _caretakerArea()
                  else
                    const SizedBox.shrink(),
                  if (_visited.contains(3))
                    widget.hospitalSession != null
                        ? AuthenticatedHospitalAdminPage(
                            key: const ValueKey('presentation-hospital'),
                            scope: widget.hospitalSession!,
                            transport: widget.hospitalTransport,
                            active: _selected == 3,
                          )
                        : DemoAccountEntry(
                            key: const ValueKey('presentation-hospital'),
                            config: widget.scope.config,
                            area: DemoAccountArea.hospital,
                            builder: (session) =>
                                AuthenticatedHospitalAdminPage(
                                  scope: session,
                                  transport: widget.hospitalTransport,
                                  active: _selected == 3,
                                ),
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

  Widget _caretakerArea() {
    final state = widget.scope.accountSession.state;
    final eligible =
        state is AccountSessionReady &&
        state.profile.role == AccountRole.caretaker &&
        state.profile.status == AccountStatus.active;
    void openLinks([String? patientUid, String? linkId]) => setState(() {
      _caretakerPatientUid = patientUid;
      _caretakerPatientLink = linkId;
      _caretakerLinksOpen = true;
    });
    return _caretakerLinksOpen && eligible
        ? AccountLinksPage(
            key: ValueKey(
              'caretaker-links-${state.identity.uid}-$_caretakerPatientUid-$_caretakerPatientLink',
            ),
            scope: DemoAccountSession.borrow(widget.scope),
            transport: widget.hospitalTransport,
            active: _selected == 2,
            initialPatientUid: _caretakerPatientUid,
            initialLinkId: _caretakerPatientLink,
            onClose: () => setState(() => _caretakerLinksOpen = false),
          )
        : AuthenticatedEnrollmentDemoApp(
            scope: widget.scope,
            embedded: true,
            dashboard: true,
            linkedPatients: eligible
                ? AccountLinksPage(
                    key: ValueKey('caretaker-roster-${state.identity.uid}'),
                    scope: DemoAccountSession.borrow(widget.scope),
                    transport: widget.hospitalTransport,
                    active: _selected == 2,
                    dashboard: true,
                    onOpenPatient: openLinks,
                    onClose: openLinks,
                  )
                : null,
          );
  }
}
