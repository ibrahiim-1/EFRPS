import 'local_emulator_loopback_redirect_stub.dart'
    if (dart.library.html) 'local_emulator_loopback_redirect_web.dart'
    as impl;

export 'local_emulator_auth_web_prepare_support.dart'
    show isAuthEmulatorLoopbackHostname, localhostEquivalentHref;

/// Emulator-entry only: if the page is open on `127.0.0.1` / `::1`, navigate to
/// the equivalent `localhost` URL (same port/path/query/fragment) and return
/// `true` so the caller stops Firebase initialization on this page.
///
/// No-op on non-web and when already on `localhost`. Does not affect
/// `main.dart` / shared `web/index.html`.
bool redirectLoopbackEmulatorPreviewToLocalhost() {
  return impl.redirectLoopbackEmulatorPreviewToLocalhost();
}
