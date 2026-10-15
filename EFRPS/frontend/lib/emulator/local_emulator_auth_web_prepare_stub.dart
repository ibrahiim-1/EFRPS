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
  return (
    hostname: '',
    seededSessionMarker: false,
    clearedStaleSessionMarker: false,
  );
}

void confirmWebAuthEmulatorSessionMarker({
  required String appName,
  required String emulatorOrigin,
}) {}
