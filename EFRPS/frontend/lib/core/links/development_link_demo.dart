import 'package:flutter/widgets.dart';

import '../hospital_registration/hospital_registration_models.dart';
import '../hospital_registration/hospital_registration_service.dart';
import '../hospital_registration/mock_hospital_registration_service.dart';
import '../incidents/demo_hospital_incidents.dart';
import '../incidents/incident_models.dart';
import '../incidents/incident_service.dart';
import '../incidents/mock_incident_service.dart';
import '../profile/mock_patient_profile_service.dart';
import '../profile/patient_profile_models.dart';
import '../profile/patient_profile_service.dart';
import '../records/mock_records_service.dart';
import '../records/records_service.dart';
import 'demo_link_accounts.dart';
import 'link_service.dart';
import 'mock_link_service.dart';

/// Owns shared in-memory demo services for development role previews.
///
/// Place above Patient, Caretaker, and Hospital preview routes so returning to
/// Login and switching roles reuses the same state. Restarting the app creates
/// fresh services and resets demo state.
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
  late final MockIncidentService _incidentService;
  late final MockRecordsService _recordsService;
  late final MockHospitalRegistrationService _registrationService;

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
    _incidentService = MockIncidentService(
      hospitals: const [kDemoIncidentHospital],
      seededIncidents: kDemoSeededIncidents,
    );
    // Bilal starts with no stored activity, risk, or incident records.
    // Archived reference fixtures keep their original patient IDs.
    _recordsService = MockRecordsService(linkService: _linkService);
    // Hospital registration starts empty. Independent sample HREQ-DEMO-001 and
    // Riverside incident accounts are not seeded here.
    _registrationService = MockHospitalRegistrationService(
      knownAdminIds: [for (final admin in kDemoAdminAccounts) admin.id],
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
    _registrationService.dispose();
    _recordsService.dispose();
    _profileService.dispose();
    _incidentService.dispose();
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
        child: DevelopmentHospitalIncidents(
          incidentService: _incidentService,
          hospital: kDemoIncidentHospital,
          staffAccountId: kDemoIncidentStaffAccountId,
          child: DevelopmentCaretakerRecords(
            recordsService: _recordsService,
            child: DevelopmentHospitalRegistration(
              registrationService: _registrationService,
              previewAdmin: kDemoPreviewAdmin,
              child: widget.child,
            ),
          ),
        ),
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

/// Provides the shared development [IncidentService] for hospital previews.
class DevelopmentHospitalIncidents extends InheritedNotifier<IncidentService> {
  const DevelopmentHospitalIncidents({
    super.key,
    required IncidentService incidentService,
    required this.hospital,
    required this.staffAccountId,
    required super.child,
  }) : super(notifier: incidentService);

  /// Approved fictional hospital represented by the hospital preview.
  final HospitalAccount hospital;

  /// Staff actor account id for acknowledgement / response updates.
  final String staffAccountId;

  IncidentService get incidentService => notifier!;

  static DevelopmentHospitalIncidents of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<DevelopmentHospitalIncidents>();
    assert(
      scope != null,
      'DevelopmentHospitalIncidents.of() called outside '
      'DevelopmentLinkDemoHost.',
    );
    return scope!;
  }

  static DevelopmentHospitalIncidents? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<DevelopmentHospitalIncidents>();
  }

  @override
  bool updateShouldNotify(DevelopmentHospitalIncidents oldWidget) {
    return incidentService != oldWidget.incidentService ||
        hospital != oldWidget.hospital ||
        staffAccountId != oldWidget.staffAccountId;
  }
}

/// Provides the shared development [RecordsService] for caretaker views.
class DevelopmentCaretakerRecords extends InheritedNotifier<RecordsService> {
  const DevelopmentCaretakerRecords({
    super.key,
    required RecordsService recordsService,
    required super.child,
  }) : super(notifier: recordsService);

  RecordsService get recordsService => notifier!;

  static DevelopmentCaretakerRecords of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<DevelopmentCaretakerRecords>();
    assert(
      scope != null,
      'DevelopmentCaretakerRecords.of() called outside '
      'DevelopmentLinkDemoHost.',
    );
    return scope!;
  }

  static DevelopmentCaretakerRecords? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<DevelopmentCaretakerRecords>();
  }

  @override
  bool updateShouldNotify(DevelopmentCaretakerRecords oldWidget) {
    return recordsService != oldWidget.recordsService;
  }
}

/// Provides the shared development [HospitalRegistrationService].
///
/// Starts with registered fictional admins and no requests. Independent sample
/// fixtures such as `HREQ-DEMO-001` are not seeded into this service.
class DevelopmentHospitalRegistration
    extends InheritedNotifier<HospitalRegistrationService> {
  const DevelopmentHospitalRegistration({
    super.key,
    required HospitalRegistrationService registrationService,
    required this.previewAdmin,
    required super.child,
  }) : super(notifier: registrationService);

  /// Administrator identity represented by the Admin development preview.
  final DemoAdminAccount previewAdmin;

  HospitalRegistrationService get registrationService => notifier!;

  static DevelopmentHospitalRegistration of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<DevelopmentHospitalRegistration>();
    assert(
      scope != null,
      'DevelopmentHospitalRegistration.of() called outside '
      'DevelopmentLinkDemoHost.',
    );
    return scope!;
  }

  static DevelopmentHospitalRegistration? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<DevelopmentHospitalRegistration>();
  }

  @override
  bool updateShouldNotify(DevelopmentHospitalRegistration oldWidget) {
    return registrationService != oldWidget.registrationService ||
        previewAdmin.id != oldWidget.previewAdmin.id;
  }
}
