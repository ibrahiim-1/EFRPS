import 'package:web/web.dart' as web;

import 'local_emulator_auth_web_prepare_support.dart';

bool redirectLoopbackEmulatorPreviewToLocalhost() {
  final location = web.window.location;
  final target = localhostEquivalentHref(
    protocol: location.protocol,
    hostname: location.hostname,
    port: location.port,
    pathname: location.pathname,
    search: location.search,
    hash: location.hash,
  );
  if (target == null) {
    return false;
  }
  // Replace so the non-canonical loopback entry is not left in history.
  location.replace(target);
  return true;
}
