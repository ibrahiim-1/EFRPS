import 'package:efrps_mobile/emulator/local_emulator_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LocalEmulatorConfig', () {
    test('accepts demo project and loopback endpoints', () {
      final config = LocalEmulatorConfig.parse(
        projectId: kLocalEmulatorDemoProjectId,
        firestoreHostPort: '127.0.0.1:8080',
        authHostPort: 'localhost:9099',
      );
      expect(config.projectId, kLocalEmulatorDemoProjectId);
      expect(config.firestorePort, 8080);
      expect(config.authPort, 9099);
    });

    test('rejects live development project', () {
      expect(
        () => LocalEmulatorConfig.parse(
          projectId: 'efrps-development-35b58',
          firestoreHostPort: '127.0.0.1:8080',
          authHostPort: '127.0.0.1:9099',
        ),
        throwsA(isA<LocalEmulatorConfigException>()),
      );
    });

    test('rejects non-loopback hosts', () {
      expect(
        () => LocalEmulatorConfig.parse(
          projectId: kLocalEmulatorDemoProjectId,
          firestoreHostPort: '10.0.0.2:8080',
          authHostPort: '127.0.0.1:9099',
        ),
        throwsA(isA<LocalEmulatorConfigException>()),
      );
    });

    test('rejects URL schemes and userinfo', () {
      expect(
        () => LocalEmulatorConfig.parse(
          projectId: kLocalEmulatorDemoProjectId,
          firestoreHostPort: 'http://127.0.0.1:8080',
          authHostPort: '127.0.0.1:9099',
        ),
        throwsA(isA<LocalEmulatorConfigException>()),
      );
      expect(
        () => LocalEmulatorConfig.parse(
          projectId: kLocalEmulatorDemoProjectId,
          firestoreHostPort: '127.0.0.1:8080',
          authHostPort: 'user@127.0.0.1:9099',
        ),
        throwsA(isA<LocalEmulatorConfigException>()),
      );
    });

    test('defaults match firebase.json ports', () {
      final config = LocalEmulatorConfig.defaults();
      expect(config.firestoreEndpoint, '127.0.0.1:8080');
      expect(config.authEndpoint, '127.0.0.1:9099');
    });
  });
}
