import 'package:flutter/foundation.dart';

import 'local_emulator_auth_web_prepare_stub.dart'
    if (dart.library.html) 'local_emulator_auth_web_prepare_web.dart'
    as impl;
import 'local_emulator_auth_web_prepare_support.dart';

export 'local_emulator_auth_web_prepare_support.dart';

/// Result of preparing the Auth emulator sessionStorage marker before
/// [Firebase.initializeApp].
///
/// **Debug-web + localhost only:** FlutterFire Auth web 6.3.0 auto-applies the
/// marker in `ensurePluginInitialized` only when
/// `hostname == 'localhost' && kDebugMode`. Outside that path the marker must
/// not be seeded, or `useAuthEmulator` will early-return without binding.
class AuthEmulatorWebPrepareResult {
  const AuthEmulatorWebPrepareResult({
    required this.hostname,
    required this.debugMode,
    required this.seededSessionMarker,
    required this.clearedStaleSessionMarker,
  });

  final String hostname;
  final bool debugMode;
  final bool seededSessionMarker;
  final bool clearedStaleSessionMarker;

  bool get canAutoApplyEmulatorBeforeInit =>
      canFlutterFireAutoApplyAuthEmulator(
        hostname: hostname,
        debugMode: debugMode,
      );
}

/// No-op on non-web. On web, seeds the FlutterFire Auth emulator marker only
/// when auto-apply will actually run (`localhost` + debug); otherwise clears a
/// stale marker on numeric loopback so `useAuthEmulator` cannot false-skip.
AuthEmulatorWebPrepareResult prepareWebAuthEmulatorBeforeFirebaseInit({
  required String appName,
  required String emulatorOrigin,
  bool? debugMode,
}) {
  final resolvedDebug = debugMode ?? kDebugMode;
  final raw = impl.prepareWebAuthEmulatorBeforeFirebaseInit(
    appName: appName,
    emulatorOrigin: emulatorOrigin,
    debugMode: resolvedDebug,
  );
  return AuthEmulatorWebPrepareResult(
    hostname: raw.hostname,
    debugMode: resolvedDebug,
    seededSessionMarker: raw.seededSessionMarker,
    clearedStaleSessionMarker: raw.clearedStaleSessionMarker,
  );
}

/// Writes the FlutterFire sessionStorage marker after a successful emulator
/// bind (no-op on non-web). Call only when [kDebugMode] so the next debug
/// refresh can auto-apply before Auth init.
void confirmWebAuthEmulatorSessionMarker({
  required String appName,
  required String emulatorOrigin,
  bool? debugMode,
}) {
  final resolvedDebug = debugMode ?? kDebugMode;
  if (!resolvedDebug) {
    return;
  }
  impl.confirmWebAuthEmulatorSessionMarker(
    appName: appName,
    emulatorOrigin: emulatorOrigin,
  );
}
