import 'package:efrps_mobile/core/hospital_registration/hospital_registration_models.dart';
import 'package:efrps_mobile/core/incidents/demo_hospital_incidents.dart';
import 'package:efrps_mobile/core/incidents/hospital_admin_demo.dart';
import 'package:efrps_mobile/core/incidents/incident_models.dart';
import 'package:efrps_mobile/core/links/development_link_demo.dart';
import 'package:efrps_mobile/features/hospital/data/hospital_response_status.dart';
import 'package:efrps_mobile/main_hospital_admin_demo.dart' as demo;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'assignment requires a known admin and approved request and is stable',
    () {
      final services = DevelopmentPreviewServices();
      addTearDown(services.dispose);
      final workflow = services.hospitalAdminDemo;
      final registrations = services.registrationService;
      final admin = kDemoPreviewAdmin.id;
      String submit(String op) => registrations
          .submitRegistrationRequest(
            operationId: op,
            hospitalName: 'Demo Hospital $op',
            officialEmail: 'office@example.invalid',
            contactNumber: '0211234567',
            address: 'Demo address',
          )
          .requestId;
      final first = submit('first');
      final second = submit('second');
      expect(
        () => workflow.assignIncident(adminId: admin, requestId: first),
        throwsStateError,
      );
      for (final id in [first, second]) {
        registrations.approveRequest(
          actorAdminId: admin,
          requestId: id,
          operationId: 'approve-$id',
        );
      }
      expect(
        () => workflow.assignIncident(adminId: 'unknown', requestId: first),
        throwsA(
          isA<HospitalRegistrationServiceException>().having(
            (error) => error.code,
            'code',
            HospitalRegistrationServiceErrorCode.unknownAdmin,
          ),
        ),
      );
      workflow.assignIncident(adminId: admin, requestId: first);
      final assigned = workflow.assignedHospital!.hospitalId;
      expect(
        () => services.incidentService.incidentDetails(
          actorHospitalId: kDemoIncidentHospital.hospitalId,
          incidentId: kAdminDemoIncidentId,
        ),
        throwsA(
          isA<IncidentServiceException>().having(
            (error) => error.code,
            'code',
            IncidentServiceErrorCode.notAssignedToHospital,
          ),
        ),
      );
      services.incidentService.acknowledgeIncident(
        actorHospitalId: assigned,
        actorAccountId: 'demo-staff',
        incidentId: kAdminDemoIncidentId,
      );
      workflow.assignIncident(adminId: admin, requestId: first);
      expect(
        () => workflow.assignIncident(adminId: admin, requestId: second),
        throwsStateError,
      );
      expect(
        services.incidentService
            .incidentDetails(
              actorHospitalId: assigned,
              incidentId: kAdminDemoIncidentId,
            )
            .acknowledgement
            ?.actorAccountId,
        'demo-staff',
      );
    },
  );

  testWidgets('standalone demo connects approval, assignment and response', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    demo.main();
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Register a hospital'));
    for (final (hint, value) in [
      ('Enter hospital name', 'City Demo Hospital'),
      ('Enter official email address', 'office@example.invalid'),
      ('Enter hospital contact number', '0211234567'),
      ('Enter address and city', 'Demo address, Karachi'),
    ]) {
      await tester.enterText(find.widgetWithText(TextFormField, hint), value);
    }
    await tap(find.text('Submit request'));
    await tap(find.text('‹  Back to demo menu'));
    await tap(find.text('Open Admin review'));
    await tap(find.text('City Demo Hospital'));
    expect(find.text('Assign demo incident'), findsNothing);
    await tap(find.text('Approve request'));
    await tap(find.text('Assign demo incident'));
    expect(
      find.text('Assigned incident: $kAdminDemoIncidentId'),
      findsOneWidget,
    );
    await tap(find.text('‹  Hospital requests'));
    await tap(find.text('‹  Back to demo menu'));

    await tap(find.text('Open Hospital dashboard'));
    expect(find.textContaining(kAdminDemoIncidentId), findsNothing);
    await tap(find.byType(DropdownButton<String>));
    await tap(find.text('City Demo Hospital').last);
    await tap(find.textContaining(kAdminDemoIncidentId));
    await tap(find.widgetWithText(FilledButton, 'Acknowledge incident'));
    await tap(find.text('Record response update'));
    await tap(find.byType(DropdownButtonFormField<HospitalResponseStatus>));
    await tap(find.text('Preparing Response').last);
    await tap(find.text('Save response update'));
    expect(find.text('Preparing Response'), findsOneWidget);
    expect(find.text('Not acknowledged'), findsNothing);
    expect(find.text('Delivery not recorded'), findsOneWidget);
  });
}
