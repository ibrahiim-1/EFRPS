/// SessionStorage key used by FlutterFire Auth web for emulator origin.
///
/// Must stay aligned with `firebase_auth_web` `getOriginName`.
String authEmulatorSessionStorageKey(String appName) =>
    '$appName-firebaseEmulatorOrigin';

/// Whether [hostname] is a numeric/IPv6 loopback that is **not** the string
/// `localhost` FlutterFire Auth web checks for emulator auto-reconnect.
bool isAuthEmulatorLoopbackHostname(String hostname) {
  return hostname == '127.0.0.1' ||
      hostname == '::1' ||
      hostname == '[::1]';
}

/// Builds the canonical `localhost` href for a loopback preview URL.
///
/// Returns `null` when [hostname] is already `localhost` (or not loopback).
/// Preserves [protocol], [port], [pathname], [search], and [hash].
///
/// [protocol] must include the trailing colon (as in `window.location.protocol`).
String? localhostEquivalentHref({
  required String protocol,
  required String hostname,
  required String port,
  required String pathname,
  required String search,
  required String hash,
}) {
  if (!isAuthEmulatorLoopbackHostname(hostname)) {
    return null;
  }
  final portPart = port.isEmpty ? '' : ':$port';
  final path = pathname.isEmpty ? '/' : pathname;
  return '$protocol//localhost$portPart$path$search$hash';
}

/// Whether FlutterFire Auth web (`firebase_auth_web` 6.3.0) will apply the
/// sessionStorage emulator marker during `ensurePluginInitialized`.
///
/// That path requires **both** `location.hostname == 'localhost'` **and**
/// `kDebugMode`. Seeding the marker in any other condition causes
/// `useAuthEmulator` to early-return without ever binding the emulator before
/// Auth init — breaking both restore and subsequent sign-in.
bool canFlutterFireAutoApplyAuthEmulator({
  required String hostname,
  required bool debugMode,
}) {
  return hostname == 'localhost' && debugMode;
}
