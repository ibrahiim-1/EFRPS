import 'package:web/web.dart' as web;

import 'local_emulator_auth_web_prepare_support.dart';

({
  String hostname,
  bool seededSessionMarker,
  bool clearedStaleSessionMarker,
})
prepareWebAuthEmulatorBeforeFirebaseInit({
  required String appName,
  required String emulatorOrigin,
  required bool debugMode,
}) {
  final hostname = web.window.location.hostname;
  final key = authEmulatorSessionStorageKey(appName);

  var seeded = false;
  var cleared = false;

  if (canFlutterFireAutoApplyAuthEmulator(
    hostname: hostname,
    debugMode: debugMode,
  )) {
    // Seed before Firebase.initializeApp so ensurePluginInitialized applies
    // connectAuthEmulator before onWaitInitState (session restore on refresh).
    web.window.sessionStorage.setItem(key, emulatorOrigin);
    seeded = true;
  } else if (isAuthEmulatorLoopbackHostname(hostname)) {
    // Numeric loopback must not keep a marker that makes useAuthEmulator
    // early-return. Prefer redirecting to localhost (emulator entry) instead.
    final existing = web.window.sessionStorage.getItem(key);
    if (existing != null) {
      web.window.sessionStorage.removeItem(key);
      cleared = true;
    }
  }

  return (
    hostname: hostname,
    seededSessionMarker: seeded,
    clearedStaleSessionMarker: cleared,
  );
}

void confirmWebAuthEmulatorSessionMarker({
  required String appName,
  required String emulatorOrigin,
}) {
  final key = authEmulatorSessionStorageKey(appName);
  web.window.sessionStorage.setItem(key, emulatorOrigin);
}
