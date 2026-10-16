import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:efrps_mobile/core/push/io_push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_bridge_transport.dart';
import 'package:efrps_mobile/core/push/push_registration_failure.dart';
import 'package:flutter_test/flutter_test.dart';

/// Isolated loopback checks for the real HTTP client.
///
/// A deadline abort cannot undo a mutation the server already accepted.
/// These tests do not claim that, and they do not retry the request.
void main() {
  test('redirect headers with a stalled body return without waiting', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(
        HttpHeaders.locationHeader,
        'http://127.0.0.1/not-followed',
      );
      request.response.write('x');
      // Headers are flushed with the first byte. The body is never finished.
      unawaited(request.response.flush().catchError((Object _) {}));
    });
    addTearDown(server.close);
    final started = DateTime.now();
    final response = await const IoPushBridgeTransport()
        .send(_request(server.port, const Duration(seconds: 3)))
        .timeout(const Duration(milliseconds: 800));
    expect(response.redirected, isTrue);
    expect(response.statusCode, HttpStatus.found);
    expect(response.bodyBytes, isEmpty);
    expect(
      DateTime.now().difference(started),
      lessThan(const Duration(milliseconds: 800)),
    );
  });

  test('trickling chunks still hit the total deadline', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stop = Completer<void>();
    server.listen((request) async {
      try {
        request.response.statusCode = HttpStatus.ok;
        request.response.bufferOutput = false;
        while (!stop.isCompleted) {
          request.response.write(' ');
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      } catch (_) {}
    });
    addTearDown(() async {
      if (!stop.isCompleted) {
        stop.complete();
      }
      await server.close(force: true);
    });
    final started = DateTime.now();
    await _expectTimeout(
      const IoPushBridgeTransport().send(
        _request(server.port, const Duration(milliseconds: 180)),
      ),
    );
    final elapsed = DateTime.now().difference(started);
    expect(elapsed, greaterThan(const Duration(milliseconds: 120)));
    expect(elapsed, lessThan(const Duration(milliseconds: 800)));
  });

  test(
    'deadline closes the client and does not send the request later',
    () async {
      final hanging = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final released = Completer<void>();
      hanging.listen((socket) {
        socket.listen(
          (_) {},
          onError: (Object _) {
            if (!released.isCompleted) {
              released.complete();
            }
          },
          onDone: () {
            if (!released.isCompleted) {
              released.complete();
            }
          },
        );
      });
      addTearDown(hanging.close);
      final stalled = const IoPushBridgeTransport().send(
        _request(hanging.port, const Duration(milliseconds: 180)),
      );
      final started = DateTime.now();
      await _expectTimeout(stalled);
      expect(
        DateTime.now().difference(started),
        lessThan(const Duration(milliseconds: 800)),
      );
      await released.future.timeout(const Duration(seconds: 1));
      await _expectTimeout(stalled);

      final quiet = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var received = 0;
      quiet.listen((request) async {
        received += 1;
        request.response.statusCode = HttpStatus.ok;
        request.response.write('{}');
        await request.response.close();
      });
      addTearDown(() => quiet.close(force: true));
      await _expectTimeout(
        const IoPushBridgeTransport().send(_request(quiet.port, Duration.zero)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(received, 0);

      final response = await const IoPushBridgeTransport().send(
        _request(quiet.port, const Duration(seconds: 2)),
      );
      expect(received, 1);
      expect(response.statusCode, HttpStatus.ok);
      expect(response.redirected, isFalse);
      expect(utf8.decode(response.bodyBytes), '{}');
    },
  );
}

PushBridgeRequest _request(int port, Duration timeout) {
  return PushBridgeRequest(
    url: Uri.parse('http://127.0.0.1:$port/v1/device-registrations:upsert'),
    headers: const <String, String>{'Content-Type': 'application/json'},
    body: utf8.encode('{"probe":true}'),
    timeout: timeout,
    maxResponseBytes: 64,
  );
}

Future<void> _expectTimeout(Future<PushBridgeResponse> pending) async {
  try {
    await pending;
    fail('expected timeout');
  } on PushRegistrationFailure catch (error) {
    expect(error.code, PushRegistrationFailureCode.timeout);
    expect(error.toString(), isNot(contains('probe')));
  }
}
