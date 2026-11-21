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
import 'presentation_registration_page.dart';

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
  final _patientPage = GlobalKey<AuthenticatedPatientMonitoringPageState>();
  final _hospitalPage = GlobalKey<AuthenticatedHospitalAdminPageState>();
  final _caretakerLinksPage = GlobalKey<AccountLinksPageState>();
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    widget.scope.emergency?.setForeground(state == AppLifecycleState.resumed);
  }

  Future<void> _backFromWorkspace() async {
    final selected = _selected;
    switch (selected) {
      case 0:
        return;
      case 1:
        if (_patientPage.currentState?.maybePop() == true) return;
      case 2:
        if (_caretakerLinksOpen) {
          final links = _caretakerLinksPage.currentState;
          if (links != null) {
            links.goBack();
          } else {
            _closeCaretakerLinks();
          }
          return;
        }
        final emergency = widget.scope.emergency;
        if (emergency != null && emergency.openedAlertKey != null) {
          emergency.closeIncident();
          return;
        }
      case 3:
        if ((await _hospitalPage.currentState?.maybePop()) == true) return;
    }
    if (mounted && _selected == selected) _select(0);
  }

  void _select(int index) {
    setState(() {
      _selected = index;
      _visited.add(index);
    });
  }

  void _register(AccountRole role) {
    _navigator.currentState!.push<void>(
      MaterialPageRoute(
        builder: (_) => PresentationRegistrationPage(
          transport: widget.hospitalTransport,
          initialRole: role,
        ),
      ),
    );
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

  Widget _menu(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AppTheme.dashboardMaxWidth),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
        children: [
          Text(
            'EFRPS',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppColors.teal,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Elderly Fall Risk Prediction System',
            style: TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 28),
          Text(
            'Choose a workspace',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          for (final (index, icon, description) in const [
            (
              1,
              Icons.health_and_safety_outlined,
              'Wearable status, activity and risk history',
            ),
            (2, Icons.people_outline, 'Linked patients and emergency alerts'),
            (
              3,
              Icons.local_hospital_outlined,
              'Assigned cases and hospital registrations',
            ),
          ])
            Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                leading: Icon(icon, color: AppColors.teal),
                trailing: const Icon(
                  Icons.chevron_right,
                  color: AppColors.teal,
                ),
                title: Text(
                  _labels[index],
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(description),
                onTap: () => _select(index),
              ),
            ),
          TextButton(
            onPressed: () => _register(AccountRole.patient),
            child: const Text('Create account or register a hospital'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    title: 'EFRPS presentation demo',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    home: PopScope(
      canPop: _selected == 0,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await _backFromWorkspace();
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
                  _menu(context),
                  if (_visited.contains(1))
                    widget.patientSession != null
                        ? AuthenticatedPatientMonitoringPage(
                            key: _patientPage,
                            scope: widget.patientSession!,
                            transport: widget.hospitalTransport,
                            active: _selected == 1,
                            onCreateAccount: () =>
                                _register(AccountRole.patient),
                          )
                        : PatientMonitoringEntry(
                            key: const ValueKey('presentation-patient'),
                            config: widget.scope.config,
                            transport: widget.hospitalTransport,
                            active: _selected == 1,
                            pageKey: _patientPage,
                            onCreateAccount: () =>
                                _register(AccountRole.patient),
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
                            key: _hospitalPage,
                            scope: widget.hospitalSession!,
                            transport: widget.hospitalTransport,
                            active: _selected == 3,
                            onCreateAccount: () =>
                                _register(AccountRole.hospital),
                          )
                        : DemoAccountEntry(
                            key: const ValueKey('presentation-hospital'),
                            config: widget.scope.config,
                            area: DemoAccountArea.hospital,
                            presentationAccountsTransport:
                                widget.hospitalTransport,
                            builder: (session) =>
                                AuthenticatedHospitalAdminPage(
                                  key: _hospitalPage,
                                  scope: session,
                                  transport: widget.hospitalTransport,
                                  active: _selected == 3,
                                  onCreateAccount: () =>
                                      _register(AccountRole.hospital),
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

  void _closeCaretakerLinks() => setState(() {
    _caretakerLinksOpen = false;
    _caretakerPatientUid = _caretakerPatientLink = null;
  });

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
            key: _caretakerLinksPage,
            scope: DemoAccountSession.borrow(widget.scope),
            transport: widget.hospitalTransport,
            active: _selected == 2,
            initialPatientUid: _caretakerPatientUid,
            initialLinkId: _caretakerPatientLink,
            onClose: _closeCaretakerLinks,
          )
        : AuthenticatedEnrollmentDemoApp(
            scope: widget.scope,
            embedded: true,
            dashboard: true,
            onCreateAccount: () => _register(AccountRole.caretaker),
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
