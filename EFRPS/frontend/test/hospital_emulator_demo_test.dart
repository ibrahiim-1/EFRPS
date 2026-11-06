import 'dart:convert';

import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/main_hospital_emulator_demo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _run = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _fall =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

class _DemoTransport implements PushBridgeTransport {
  String? assigned;
  String? acknowledged;
  String? preparing;
  bool automatic = false;
  bool directoryEnabled = false;
  Map<String, dynamic>? registration;
  String? locationStatus;
  List<String> noResponse = [];
  final actions = <String>[];

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    expect(request.url.toString(), 'http://127.0.0.1:18274/v1/hospital-demo');
    final body = jsonDecode(utf8.decode(request.body)) as Map<String, dynamic>;
    final actor = body['actor'] as String;
    final action = body['action'] as String;
    actions.add('$actor/$action');
    if (action != 'view') expect(body['runId'], _run);
    if (action == 'register') {
      registration = {
        ...body['details'] as Map<String, dynamic>,
        'id': body['hospital'],
        'status': 'pending',
        'active': false,
      };
      return _ok({'registrationId': body['hospital']});
    }
    if (action == 'review') {
      registration!['status'] = body['value'];
      registration!['active'] = true;
    }
    if (action == 'registrations' || action == 'review') {
      return _ok({
        'registrations': [?registration],
      });
    }
    if (actor != 'admin' && actor != 'patient' && actor != assigned) {
      return const PushBridgeResponse(
        statusCode: 403,
        bodyBytes: [],
        redirected: false,
      );
    }
    switch (action) {
      case 'assign':
        assigned = body['hospital'] as String;
      case 'acknowledge':
        acknowledged = '2026-11-06T00:00:00Z';
      case 'prepare':
        preparing = '2026-11-06T00:00:01Z';
      case 'location':
        expect(actor, 'patient');
        expect(body['location'], {'status': 'permission_denied'});
        locationStatus = 'permission_denied';
    }
    return _ok({
      'runId': _run,
      'incidentId': _fall,
      'emergencyReason': 'EMERGENCY_USER_REQUESTED',
      'assignedHospital': assigned,
      'acknowledgedAt': acknowledged,
      'preparingAt': preparing,
      'locationStatus': ?locationStatus,
      if (directoryEnabled)
        'hospitalOptions': [
          if (registration?['status'] == 'approved')
            {
              'id': registration!['id'],
              'name': registration!['name'],
              'eligible': true,
            },
        ],
      if (automatic) ...{
        'dispatchStatus': 'awaiting_response',
        'responseDeadline': '2026-11-06T00:01:00Z',
        if (actor == 'admin') 'noResponseHospitals': noResponse,
      },
    });
  }

  PushBridgeResponse _ok(Map<String, Object?> body) => PushBridgeResponse(
    statusCode: 200,
    bodyBytes: utf8.encode(jsonEncode(body)),
    redirected: false,
  );
}

void main() {
  testWidgets('role switch, mutations and reopening use stored server state', (
    tester,
  ) async {
    final transport = _DemoTransport();
    await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Assign to City Demo Hospital');
    await tap('Riverside Care Hospital');
    expect(find.text('Access denied for this demo hospital.'), findsOneWidget);
    expect(find.textContaining(_fall), findsNothing);
    await tap('City Demo Hospital');
    await tap('Acknowledge incident');
    await tap('Save Preparing Response');
    expect(find.textContaining('Preparing Response saved at'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
    await tester.pumpAndSettle();
    await tap('City Demo Hospital');
    expect(find.textContaining('Acknowledged at'), findsOneWidget);
    expect(find.textContaining('Preparing Response saved at'), findsOneWidget);
    expect(
      transport.actions.where((action) => action == 'city/prepare'),
      hasLength(1),
    );
  });

  testWidgets('waiting hospital dashboard picks up a handoff without reload', (
    tester,
  ) async {
    final transport = _DemoTransport()
      ..assigned = 'city'
      ..automatic = true;
    await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
    await tester.pumpAndSettle();
    expect(find.textContaining('Response deadline'), findsOneWidget);
    await tester.tap(find.text('Riverside Care Hospital'));
    await tester.pumpAndSettle();
    expect(find.textContaining(_fall), findsNothing);

    transport
      ..assigned = 'riverside'
      ..noResponse = ['city'];
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining(_fall), findsOneWidget);

    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('City Demo Hospital: No response'), findsOneWidget);
  });

  testWidgets('denied Android permission exposes Admin assignment', (
    tester,
  ) async {
    const channel = MethodChannel('efrps/demo_patient_location');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'currentLocation');
      return {'status': 'permission_denied'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final transport = _DemoTransport()..locationStatus = 'pending';
    await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
    await tester.pumpAndSettle();
    expect(find.text('Assign to City Demo Hospital'), findsNothing);

    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Patient');
    await tap('Use phone location for this demo');
    await tap('Admin');
    expect(find.textContaining('Location permission denied'), findsOneWidget);
    await tap('Assign to City Demo Hospital');
    await tap('City Demo Hospital');
    expect(find.textContaining(_fall), findsOneWidget);
  });

  testWidgets(
    'registration coordinates reach the directory and approval exposes its hospital',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final transport = _DemoTransport()..directoryEnabled = true;
      await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(find.text('City Demo Hospital'), findsNothing);
      await tap('Manage hospital registrations');
      await tap('Register a hospital');
      for (final entry in {
        'Enter hospital name': 'Registered Demo Hospital',
        'Enter official email address': 'demo@example.invalid',
        'Enter hospital contact number': '0211234567',
        'Enter address and city': 'Demo Street',
        'Latitude': '33.71',
        'Longitude': '73.05',
      }.entries) {
        await tester.enterText(
          find.widgetWithText(TextFormField, entry.key),
          entry.value,
        );
      }
      await tap('Submit request');
      expect(transport.registration?['latitude'], 33.71);
      expect(transport.registration?['longitude'], 73.05);
      await tap('‹  Back to hospital directory');
      await tap('Approve');
      expect(find.text('Approved and active'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Registered Demo Hospital'), findsOneWidget);
    },
  );
}
