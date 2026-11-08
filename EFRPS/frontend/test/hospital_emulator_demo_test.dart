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
  String runId = _run;
  String incidentId = _fall;
  String? assigned;
  String? acknowledged;
  String? preparing;
  String? dispatched;
  final responseHistory = <Map<String, Object?>>[];
  bool automatic = false;
  bool directoryEnabled = false;
  Map<String, dynamic>? registration;
  String? locationStatus;
  String? monitoringStatus;
  String? monitoringLocationStatus;
  Map<String, Object?>? patientLocation;
  String? locationAssignment;
  Map<String, dynamic>? submittedLocation;
  List<String> noResponse = [];
  final actions = <String>[];

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) async {
    expectSync(
      request.url.toString(),
      'http://127.0.0.1:18274/v1/hospital-demo',
    );
    final body = jsonDecode(utf8.decode(request.body)) as Map<String, dynamic>;
    final actor = body['actor'] as String;
    final action = body['action'] as String;
    Map<String, Object?>? recorded;
    actions.add('$actor/$action');
    if (action != 'view') expectSync(body['runId'], runId);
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
      case 'acknowledge':
        acknowledged = '2026-11-06T00:00:00Z';
        responseHistory.add({
          'hospitalId': actor,
          'status': 'acknowledged',
          'recordedAt': acknowledged,
        });
      case 'prepare':
        preparing = '2026-11-06T00:00:01Z';
        responseHistory.add({
          'hospitalId': actor,
          'status': 'preparing_response',
          'recordedAt': preparing,
        });
      case 'unable_to_respond':
        recorded = {
          'hospitalId': actor,
          'status': 'unable_to_respond',
          'recordedAt': '2026-11-08T00:00:02Z',
        };
        responseHistory.add(recorded);
        assigned = actor == 'city' ? 'riverside' : null;
        acknowledged = null;
        preparing = null;
        dispatched = null;
      case 'ambulance_dispatched':
        dispatched = '2026-11-08T00:00:03Z';
        responseHistory.add({
          'hospitalId': actor,
          'status': 'ambulance_dispatched',
          'recordedAt': dispatched,
        });
      case 'location':
        expectSync(actor, 'patient');
        submittedLocation = body['location'] as Map<String, dynamic>;
        locationStatus = submittedLocation!['status'] as String;
        if (locationStatus == 'captured') assigned = locationAssignment;
    }
    return _ok({
      'runId': runId,
      'incidentId': incidentId,
      'emergencyReason': 'EMERGENCY_USER_REQUESTED',
      'assignedHospital': assigned,
      'acknowledgedAt': acknowledged,
      'preparingAt': preparing,
      'dispatchedAt': dispatched,
      'responseHistory': responseHistory,
      'recordedResponse': ?recorded,
      'locationStatus': ?locationStatus,
      'monitoringStatus': ?monitoringStatus,
      'monitoringLocationStatus': ?monitoringLocationStatus,
      if (actor == assigned || actor == 'patient')
        'patientLocation': ?patientLocation,
      if (patientLocation != null) 'locationReceivedAt': '2026-11-08T00:00:00Z',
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
    final transport = _DemoTransport()..assigned = 'city';
    await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(find.textContaining('Assign to '), findsNothing);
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

  testWidgets(
    'hospital decline hands off and reported dispatch survives reopening',
    (tester) async {
      final transport = _DemoTransport()
        ..assigned = 'city'
        ..automatic = true
        ..locationStatus = 'captured';
      await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label);
        if (target.evaluate().isEmpty) {
          final actor = [
            'Admin',
            'Patient',
            'City Demo Hospital',
            'Riverside Care Hospital',
          ].contains(label);
          await tester.scrollUntilVisible(
            target,
            actor ? -300 : 300,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('City Demo Hospital');
      expect(find.text('Record Ambulance Dispatched'), findsNothing);
      await tap('Acknowledge incident');
      await tap('Save Preparing Response');
      await tap('Unable to Respond');
      expect(
        find.textContaining(
          'Unable to Respond recorded. The incident was offered',
        ),
        findsOneWidget,
      );
      expect(find.textContaining(_fall), findsNothing);
      final actionsAfterHandoff = transport.actions.length;
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(transport.actions.length, actionsAfterHandoff);
      await tap('Admin');
      expect(
        find.text('Assigned hospital: Riverside Care Hospital'),
        findsOneWidget,
      );
      expect(
        find.textContaining('City Demo Hospital: Unable to Respond'),
        findsOneWidget,
      );
      expect(find.text('Not acknowledged'), findsOneWidget);
      await tap('City Demo Hospital');
      expect(find.textContaining('Access denied'), findsOneWidget);
      await tap('Riverside Care Hospital');
      await tap('Acknowledge incident');
      await tap('Record Ambulance Dispatched');
      expect(
        find.textContaining('Hospital-reported Ambulance Dispatched at'),
        findsOneWidget,
      );
      expect(find.text('Unable to Respond'), findsNothing);
      expect(find.text('Save Preparing Response'), findsNothing);
      expect(find.text('Record Ambulance Dispatched'), findsNothing);
      expect(
        find.text('This hospital report does not confirm vehicle arrival.'),
        findsOneWidget,
      );
      await tap('Patient');
      expect(
        find.textContaining('Hospital-reported Ambulance Dispatched at'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
      await tester.pumpAndSettle();
      await tap('Riverside Care Hospital');
      expect(
        find.textContaining('Hospital-reported Ambulance Dispatched at'),
        findsOneWidget,
      );
      expect(
        transport.actions.where(
          (action) => action == 'riverside/ambulance_dispatched',
        ),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'permission denial pauses hospital routing without Admin assignment',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('efrps/demo_patient_location');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expectSync(call.method, 'currentLocation');
        return {'status': 'permission_denied'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final transport = _DemoTransport()..locationStatus = 'pending';
      await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
      await tester.pumpAndSettle();
      expect(find.text('Assign to City Demo Hospital'), findsNothing);
      expect(transport.submittedLocation, isNull);

      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Patient');
      expect(transport.submittedLocation, {'status': 'permission_denied'});
      await tap('Admin');
      expect(find.textContaining('Location permission denied'), findsOneWidget);
      expect(find.textContaining('Assign to '), findsNothing);
      await tap('City Demo Hospital');
      expect(find.textContaining('Access denied'), findsOneWidget);
      expect(
        transport.actions.any((action) => action.endsWith('/assign')),
        isFalse,
      );
    },
  );

  testWidgets(
    'new incident requests location once when Patient is foreground',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('efrps/demo_patient_location');
      final messenger = tester.binding.defaultBinaryMessenger;
      const location = {
        'status': 'captured',
        'latitude': 33.74,
        'longitude': 73.08,
        'accuracyM': 15.0,
      };
      var captureCount = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expectSync(call.method, 'currentLocation');
        captureCount++;
        return location;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final transport = _DemoTransport()
        ..locationStatus = 'captured'
        ..locationAssignment = 'riverside';
      await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Patient'));
      await tester.pumpAndSettle();
      expect(captureCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      transport
        ..runId = 'c' * 32
        ..incidentId = 'd' * 64
        ..locationStatus = 'pending';
      await tester.pump(const Duration(seconds: 3));
      expect(captureCount, 0);
      expect(find.text('Waiting for patient location.'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(captureCount, 1);
      expect(transport.submittedLocation, location);
      expect(find.text('Device location received.'), findsOneWidget);
      expect(
        find.text('Assigned hospital: Riverside Care Hospital'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(captureCount, 1);
      expect(
        transport.actions.where((action) => action == 'patient/location'),
        hasLength(1),
      );
      await tester.tap(find.text('Riverside Care Hospital'));
      await tester.pumpAndSettle();
      expect(find.textContaining(transport.incidentId), findsOneWidget);
    },
  );

  testWidgets(
    'locked-screen run starts monitoring explicitly and leaves capture to Android',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('efrps/demo_patient_location');
      final messenger = tester.binding.defaultBinaryMessenger;
      final methods = <String>[];
      final transport = _DemoTransport()
        ..locationStatus = 'pending'
        ..monitoringStatus = 'waiting';
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        expectSync(call.arguments, {'runId': _run});
        transport.monitoringStatus = 'ready';
        transport.monitoringLocationStatus = 'available';
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Patient'));
      await tester.pumpAndSettle();
      expect(methods, isEmpty);
      await tester.tap(find.text('Start monitoring'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.textContaining('Monitoring ready'), findsOneWidget);
      transport.monitoringLocationStatus = 'unavailable';
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Hospitals cannot be notified until a current'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Monitoring active with location unavailable'),
        findsOneWidget,
      );
      transport.monitoringStatus = 'triggered';
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Demo fall triggered.'), findsOneWidget);
      expect(methods, ['startMonitoring']);
      expect(
        transport.actions.where((action) => action == 'patient/location'),
        isEmpty,
      );
    },
  );

  testWidgets(
    'assigned hospital receives patient coordinates and opens the same map pin',
    (tester) async {
      const channel = MethodChannel('efrps/demo_patient_location');
      final messenger = tester.binding.defaultBinaryMessenger;
      final opened = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        opened.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final transport = _DemoTransport()
        ..assigned = 'city'
        ..locationStatus = 'captured'
        ..patientLocation = {
          'status': 'captured',
          'latitude': 33.71,
          'longitude': 73.05,
          'accuracyM': 15,
        };
      await tester.pumpWidget(HospitalEmulatorDemoApp(transport: transport));
      await tester.pumpAndSettle();
      await tester.tap(find.text('City Demo Hospital'));
      await tester.pumpAndSettle();
      expect(find.text('Patient location: 33.71, 73.05'), findsOneWidget);
      expect(find.textContaining('Location received (UTC)'), findsOneWidget);
      final map = find.text('Open patient location in Maps');
      await tester.ensureVisible(map);
      await tester.tap(map);
      await tester.pumpAndSettle();
      expect(opened.single.method, 'openIncidentLocation');
      expect(opened.single.arguments, {'latitude': 33.71, 'longitude': 73.05});
    },
  );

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
