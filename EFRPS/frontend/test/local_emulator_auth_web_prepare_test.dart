import 'package:efrps_mobile/emulator/local_emulator_auth_web_prepare.dart';
import 'package:efrps_mobile/emulator/local_emulator_loopback_redirect.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('auth emulator web prepare helpers', () {
    test('session storage key matches FlutterFire getOriginName shape', () {
      expect(
        authEmulatorSessionStorageKey('[DEFAULT]'),
        '[DEFAULT]-firebaseEmulatorOrigin',
      );
      expect(
        authEmulatorSessionStorageKey('secondary'),
        'secondary-firebaseEmulatorOrigin',
      );
    });

    test('detects numeric loopback hostnames that are not localhost', () {
      expect(isAuthEmulatorLoopbackHostname('127.0.0.1'), isTrue);
      expect(isAuthEmulatorLoopbackHostname('::1'), isTrue);
      expect(isAuthEmulatorLoopbackHostname('[::1]'), isTrue);
      expect(isAuthEmulatorLoopbackHostname('localhost'), isFalse);
      expect(isAuthEmulatorLoopbackHostname('example.com'), isFalse);
    });

    test('FlutterFire auto-apply requires localhost and debug', () {
      expect(
        canFlutterFireAutoApplyAuthEmulator(
          hostname: 'localhost',
          debugMode: true,
        ),
        isTrue,
      );
      expect(
        canFlutterFireAutoApplyAuthEmulator(
          hostname: 'localhost',
          debugMode: false,
        ),
        isFalse,
      );
      expect(
        canFlutterFireAutoApplyAuthEmulator(
          hostname: '127.0.0.1',
          debugMode: true,
        ),
        isFalse,
      );
    });

    test('builds localhost equivalent href preserving port path query hash', () {
      expect(
        localhostEquivalentHref(
          protocol: 'http:',
          hostname: '127.0.0.1',
          port: '5230',
          pathname: '/app',
          search: '?x=1',
          hash: '#section',
        ),
        'http://localhost:5230/app?x=1#section',
      );
      expect(
        localhostEquivalentHref(
          protocol: 'http:',
          hostname: 'localhost',
          port: '5230',
          pathname: '/',
          search: '',
          hash: '',
        ),
        isNull,
      );
      expect(
        localhostEquivalentHref(
          protocol: 'http:',
          hostname: '::1',
          port: '5230',
          pathname: '',
          search: '',
          hash: '',
        ),
        'http://localhost:5230/',
      );
    });

    test('stub prepare is a no-op outside web', () {
      final result = prepareWebAuthEmulatorBeforeFirebaseInit(
        appName: '[DEFAULT]',
        emulatorOrigin: 'http://127.0.0.1:9230',
        debugMode: true,
      );
      expect(result.seededSessionMarker, isFalse);
      expect(result.clearedStaleSessionMarker, isFalse);
      expect(result.canAutoApplyEmulatorBeforeInit, isFalse);
    });

    test('stub loopback redirect is a no-op outside web', () {
      expect(redirectLoopbackEmulatorPreviewToLocalhost(), isFalse);
    });
  });
}
