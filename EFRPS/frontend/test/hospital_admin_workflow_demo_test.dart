import 'package:efrps_mobile/core/hospital_registration/hospital_registration_models.dart';
import 'package:efrps_mobile/core/links/development_link_demo.dart';
import 'package:efrps_mobile/main_hospital_admin_demo.dart' as demo;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'legacy preview refuses manual incident assignment even after approval',
    () {
      final services = DevelopmentPreviewServices();
      addTearDown(services.dispose);
      final registration = services.registrationService
          .submitRegistrationRequest(
            operationId: 'request',
            hospitalName: 'Demo Hospital',
            officialEmail: 'office@example.invalid',
            contactNumber: '0211234567',
            address: 'Demo address',
          );
      services.registrationService.approveRequest(
        actorAdminId: kDemoPreviewAdmin.id,
        requestId: registration.requestId,
        operationId: 'approve',
      );
      expect(
        () => services.hospitalAdminDemo.assignIncident(
          adminId: kDemoPreviewAdmin.id,
          requestId: registration.requestId,
        ),
        throwsStateError,
      );
      expect(services.hospitalAdminDemo.assignedHospital, isNull);
    },
  );

  testWidgets(
    'Admin can approve hospitals without a manual incident assignment action',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      demo.main();
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Register a hospital');
      for (final (hint, value) in [
        ('Enter hospital name', 'City Demo Hospital'),
        ('Enter official email address', 'office@example.invalid'),
        ('Enter hospital contact number', '0211234567'),
        ('Enter address and city', 'Demo address, Karachi'),
      ]) {
        await tester.enterText(find.widgetWithText(TextFormField, hint), value);
      }
      await tap('Submit request');
      await tap('‹  Back to demo menu');
      await tap('Open Admin review');
      await tap('City Demo Hospital');
      await tap('Approve request');
      expect(find.text('Assign demo incident'), findsNothing);
      expect(
        find.textContaining('Hospital incident routing is automatic'),
        findsOneWidget,
      );
    },
  );
}
