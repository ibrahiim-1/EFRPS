import 'package:flutter/material.dart';

import '../accounts/account_profile_service.dart';
import '../accounts/account_session_controller.dart';
import '../auth/auth_session_controller.dart';
import '../emergency_alerts/emergency_alert_service.dart';
import '../emergency_contacts/emergency_contact_service.dart';
import '../push/emergency_alert_push_controller.dart';
import '../push/authenticated_enrollment_controller.dart';
import '../links/caretaker_directory_service.dart';
import '../links/caretaker_link_service.dart';
import '../links/development_link_demo.dart';
import '../fall_response/fall_response_service.dart';
import '../patient_records/patient_record_service.dart';
import '../patient_records/records_access_controller.dart';
import 'display_name_update_workflow_controller.dart';
import 'emergency_contact_workflow_controller.dart';
import 'link_workflow_controller.dart';
import 'registration_workflow_controller.dart';

/// Injected application session dependencies for the authenticated UI tree.
///
/// Authenticated screens read services from here. Development preview mocks are
/// optional and must never be substituted when this scope is missing.
class AppSessionScope extends InheritedWidget {
  const AppSessionScope({
    super.key,
    required this.authSession,
    required this.accountSession,
    required this.profileService,
    required this.emergencyContactService,
    required this.caretakerDirectoryService,
    required this.caretakerLinkService,
    required this.patientRecordService,
    this.fallResponseService,
    this.emergencyAlertService,
    this.emergencyAlertPushController,
    this.caretakerEnrollmentController,
    required this.registrationWorkflow,
    required this.displayNameUpdateWorkflow,
    required this.emergencyContactWorkflow,
    required this.linkWorkflow,
    required this.recordsAccess,
    required this.rootNavigatorKey,
    this.developmentPreview,
    required super.child,
  });

  final AuthSessionController authSession;
  final AccountSessionController accountSession;
  final AccountProfileService profileService;
  final EmergencyContactService emergencyContactService;
  final CaretakerDirectoryService caretakerDirectoryService;
  final CaretakerLinkService caretakerLinkService;
  final PatientRecordService patientRecordService;
  final FallResponseService? fallResponseService;

  /// Emulator Stage-2 caretaker inbox only; null when flag-off or not injected.
  final EmergencyAlertService? emergencyAlertService;

  /// Slice B1 Android push; null when flag-off / unsupported / not injected.
  final EmergencyAlertPushController? emergencyAlertPushController;
  final AuthenticatedEnrollmentController? caretakerEnrollmentController;
  final RegistrationWorkflowController registrationWorkflow;
  final DisplayNameUpdateWorkflowController displayNameUpdateWorkflow;
  final EmergencyContactWorkflowController emergencyContactWorkflow;
  final LinkWorkflowController linkWorkflow;
  final RecordsAccessController recordsAccess;
  final GlobalKey<NavigatorState> rootNavigatorKey;

  /// Shared debug/test preview services. Null unless explicitly enabled.
  final DevelopmentPreviewServices? developmentPreview;

  static AppSessionScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppSessionScope>();
    assert(scope != null, 'AppSessionScope.of() called outside EfrpsApp.');
    return scope!;
  }

  static AppSessionScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AppSessionScope>();
  }

  Future<void> signOut() => authSession.signOut();

  /// Pushes [page] inside the shared development preview shell when available.
  ///
  /// Uses a nested [Navigator] so subsequent preview routes stay under the
  /// demo InheritedWidgets (authenticated routes never enter this shell).
  void openDevelopmentPreview(Widget page, {RouteSettings? settings}) {
    final preview = developmentPreview;
    final nav = rootNavigatorKey.currentState;
    if (preview == null || nav == null) {
      return;
    }
    nav.push(
      MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => ListenableBuilder(
          listenable: preview,
          builder: (context, _) => preview.wrap(
            Navigator(
              onGenerateInitialRoutes: (navigator, initialRoute) {
                return [
                  MaterialPageRoute<void>(
                    settings: settings ?? const RouteSettings(name: '/'),
                    builder: (_) => page,
                  ),
                ];
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool updateShouldNotify(AppSessionScope oldWidget) {
    return authSession != oldWidget.authSession ||
        accountSession != oldWidget.accountSession ||
        profileService != oldWidget.profileService ||
        emergencyContactService != oldWidget.emergencyContactService ||
        caretakerDirectoryService != oldWidget.caretakerDirectoryService ||
        caretakerLinkService != oldWidget.caretakerLinkService ||
        patientRecordService != oldWidget.patientRecordService ||
        fallResponseService != oldWidget.fallResponseService ||
        emergencyAlertService != oldWidget.emergencyAlertService ||
        emergencyAlertPushController !=
            oldWidget.emergencyAlertPushController ||
        caretakerEnrollmentController !=
            oldWidget.caretakerEnrollmentController ||
        registrationWorkflow != oldWidget.registrationWorkflow ||
        displayNameUpdateWorkflow != oldWidget.displayNameUpdateWorkflow ||
        emergencyContactWorkflow != oldWidget.emergencyContactWorkflow ||
        linkWorkflow != oldWidget.linkWorkflow ||
        recordsAccess != oldWidget.recordsAccess ||
        developmentPreview != oldWidget.developmentPreview;
  }
}
