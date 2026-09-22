import 'package:flutter/widgets.dart';

import '../profile/mock_patient_profile_service.dart';
import '../profile/patient_profile_models.dart';
import '../profile/patient_profile_service.dart';
import 'demo_link_accounts.dart';
import 'link_service.dart';
import 'mock_link_service.dart';

/// Owns one [MockLinkService] and one [MockPatientProfileService] for
/// development role previews.
///
/// Place above both Patient and Caretaker preview routes so returning to Login
/// and switching roles reuses the same in-memory state. Restarting the app
/// creates fresh services and resets demo link/profile state.
///
/// Mounted only from [EfrpsApp] in debug mode — release builds do not seed or
/// expose mock account state. This is not authentication, persistence, or a
/// mutable global singleton.
class DevelopmentLinkDemoHost extends StatefulWidget {
  const DevelopmentLinkDemoHost({super.key, required this.child});

  final Widget child;

  @override
  State<DevelopmentLinkDemoHost> createState() =>
      _DevelopmentLinkDemoHostState();
}

class _DevelopmentLinkDemoHostState extends State<DevelopmentLinkDemoHost> {
  late final MockLinkService _linkService;
  late final MockPatientProfileService _profileService;

  @override
  void initState() {
    super.initState();
    _linkService = MockLinkService(
      knownPatientIds: [kDemoLinkPatient.id],
      knownCaretakerIds: [
        for (final account in kDemoLinkCaretakers) account.id,
      ],
    );
    _profileService = MockPatientProfileService(
      seedProfile: PatientProfile(
        patientId: kDemoLinkPatient.id,
        displayName: kDemoLinkPatient.displayName,
        email: kDemoLinkPatient.email,
      ),
    );
    _profileService.addListener(_onProfileChanged);
  }

  void _onProfileChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _profileService.removeListener(_onProfileChanged);
    _profileService.dispose();
    _linkService.dispose();
    super.dispose();
  }

  DemoLinkAccount get _patientAccount {
    final profile = _profileService.profileFor(kDemoLinkPatient.id);
    return DemoLinkAccount(
      id: profile.patientId,
      displayName: profile.displayName,
      email: profile.email,
    );
  }

  @override
  Widget build(BuildContext context) {
    return DevelopmentLinkDemo(
      linkService: _linkService,
      patient: _patientAccount,
      caretakerDirectory: kDemoLinkCaretakers,
      previewCaretaker: kDemoPreviewCaretaker,
      child: DevelopmentPatientProfile(
        profileService: _profileService,
        patientId: kDemoLinkPatient.id,
        child: widget.child,
      ),
    );
  }
}

/// Provides the shared development [LinkService] and demo account identities.
///
/// Dependents rebuild when the service notifies listeners.
class DevelopmentLinkDemo extends InheritedNotifier<LinkService> {
  const DevelopmentLinkDemo({
    super.key,
    required LinkService linkService,
    required this.patient,
    required this.caretakerDirectory,
    required this.previewCaretaker,
    required super.child,
  }) : super(notifier: linkService);

  /// Fictional patient for the Patient development preview.
  ///
  /// [DemoLinkAccount.displayName] tracks the shared profile service so
  /// caretaker-facing link UI stays consistent after a profile save.
  final DemoLinkAccount patient;

  /// Registered caretaker accounts available for patient search/selection.
  final List<DemoLinkAccount> caretakerDirectory;

  /// Caretaker identity represented by the Caretaker development preview.
  final DemoLinkAccount previewCaretaker;

  LinkService get linkService => notifier!;

  static DevelopmentLinkDemo of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<DevelopmentLinkDemo>();
    assert(
      scope != null,
      'DevelopmentLinkDemo.of() called outside DevelopmentLinkDemoHost.',
    );
    return scope!;
  }

  static DevelopmentLinkDemo? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<DevelopmentLinkDemo>();
  }

  DemoLinkAccount? caretakerById(String id) {
    for (final account in caretakerDirectory) {
      if (account.id == id) {
        return account;
      }
    }
    return null;
  }

  @override
  bool updateShouldNotify(DevelopmentLinkDemo oldWidget) {
    return linkService != oldWidget.linkService ||
        patient != oldWidget.patient ||
        previewCaretaker != oldWidget.previewCaretaker ||
        caretakerDirectory != oldWidget.caretakerDirectory;
  }
}

/// Provides the shared development [PatientProfileService].
class DevelopmentPatientProfile
    extends InheritedNotifier<PatientProfileService> {
  const DevelopmentPatientProfile({
    super.key,
    required PatientProfileService profileService,
    required this.patientId,
    required super.child,
  }) : super(notifier: profileService);

  /// Demo patient id scoped for profile and emergency-contact edits.
  final String patientId;

  PatientProfileService get profileService => notifier!;

  static DevelopmentPatientProfile of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<DevelopmentPatientProfile>();
    assert(
      scope != null,
      'DevelopmentPatientProfile.of() called outside DevelopmentLinkDemoHost.',
    );
    return scope!;
  }

  static DevelopmentPatientProfile? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<DevelopmentPatientProfile>();
  }

  @override
  bool updateShouldNotify(DevelopmentPatientProfile oldWidget) {
    return profileService != oldWidget.profileService ||
        patientId != oldWidget.patientId;
  }
}
