import 'dart:convert';

import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/main_hospital_emulator_demo.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _run = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _fall =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

class _DemoTransport implements PushBridgeTransport {
  String? assigned;
  String? acknowledged;
  String? preparing;
  bool automatic = false;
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
    return PushBridgeResponse(
      statusCode: 200,
      bodyBytes: utf8.encode(
        jsonEncode({
          'runId': _run,
          'incidentId': _fall,
          'emergencyReason': 'EMERGENCY_USER_REQUESTED',
          'assignedHospital': assigned,
          'acknowledgedAt': acknowledged,
          'preparingAt': preparing,
          'locationStatus': ?locationStatus,
          if (automatic) ...{
            'dispatchStatus': 'awaiting_response',
            'responseDeadline': '2026-11-06T00:01:00Z',
            if (actor == 'admin') 'noResponseHospitals': noResponse,
          },
        }),
      ),
      redirected: false,
    );
  }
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
}
