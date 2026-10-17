import 'package:efrps_mobile/core/push/fixed_push_installation_store.dart';
import 'package:efrps_mobile/core/push/push_messaging_adapter.dart';
import 'package:efrps_mobile/core/push/synthetic_demo_push_messaging_adapter.dart';
import 'package:efrps_mobile/emulator/local_emulator_bootstrap.dart';
import 'package:efrps_mobile/features/push_registration_demo/push_registration_android_demo_constants.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('shouldConfigureAuthPersistence', () {
    test('web may set LOCAL persistence', () {
      expect(
        shouldConfigureAuthPersistence(
          configureAuthPersistence: true,
          isWeb: true,
        ),
        isTrue,
      );
    });

    test('native Android must not call web-only setPersistence', () {
      expect(
        shouldConfigureAuthPersistence(
          configureAuthPersistence: true,
          isWeb: false,
        ),
        isFalse,
      );
      expect(
        shouldConfigureAuthPersistence(
          configureAuthPersistence: false,
          isWeb: true,
        ),
        isFalse,
      );
    });
  });

  group('FixedPushInstallationStore', () {
    test('returns stable id across clear', () async {
      final store = FixedPushInstallationStore(
        kPushRegistrationAndroidDemoInstallationId,
      );
      expect(
        await store.getOrCreateInstallationId(),
        kPushRegistrationAndroidDemoInstallationId,
      );
      await store.clear();
      expect(
        await store.getOrCreateInstallationId(),
        kPushRegistrationAndroidDemoInstallationId,
      );
    });
  });

  group('SyntheticDemoPushMessagingAdapter', () {
    test('grants permission and returns stable synthetic token without FCM',
        () async {
      final messaging = SyntheticDemoPushMessagingAdapter(
        syntheticToken: kPushRegistrationAndroidDemoSyntheticToken,
      );
      expect(await messaging.requestPermission(), PushPermissionStatus.granted);
      expect(messaging.requestPermissionCalls, 1);
      expect(await messaging.getToken(), kPushRegistrationAndroidDemoSyntheticToken);
      expect(messaging.getTokenCalls, 1);

      await messaging.setAutoInitEnabled(true);
      expect(messaging.autoInitEnabled, isTrue);
      expect(messaging.setAutoInitCalls, 1);
      // Still the same synthetic token — no native messaging.
      expect(await messaging.getToken(), kPushRegistrationAndroidDemoSyntheticToken);
      expect(await messaging.getInitialMessage(), isNull);

      await messaging.dispose();
    });
  });

  group('demo constants', () {
    test('banner and stable identities are explicit', () {
      expect(
        kPushRegistrationAndroidDemoBanner,
        'Local registration test — no notifications',
      );
      expect(kPushRegistrationAndroidDemoInstallationId, startsWith('inst_'));
      expect(
        kPushRegistrationAndroidDemoSyntheticToken,
        startsWith('synthetic-fcm-token-'),
      );
      expect(
        kPushRegistrationAndroidDemoFirebaseAppName,
        'efrps-push-registration-demo',
      );
    });
  });
}
