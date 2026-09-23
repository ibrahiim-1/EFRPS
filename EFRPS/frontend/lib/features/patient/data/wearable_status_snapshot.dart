/// Presentation-only wearable readiness snapshot.
///
/// This is not a sensor pipeline, permission client, or inference runtime.
/// Unknown / not-checked / unavailable values stay explicit. No battery,
/// device ID, last-sample time, sampling-rate measurement, or permission
/// result is invented here.
///
/// Directly inspected `ai/runtime/STREAM_PREPROCESSING.md` and
/// `ai/runtime/MODEL_BRIDGE.md` (timing classes, stream reset, and UCI
/// withheld until physical Y/Z mapping is LOCKED). Conversation
/// requirements, not those docs, require this presentation to keep a
/// stream interruption from deleting history or dismissing an emergency,
/// and to avoid implying that SisFall fall detection is disabled.
enum WearableConnectionState { unknown, disconnected, connected }

enum WearablePermissionState { unknown, notChecked, granted, denied }

enum WearableSensorStreamState {
  unknown,
  unavailable,
  awaitingData,
  interrupted,
  valid,
}

enum WearableMountState { unknown, notChecked, verified }

enum WearableUciCalibrationState { unknown, notChecked, pending, locked }

enum WearableInferenceIntegrationState { unknown, notIntegrated }

/// Immutable status rows shown on Wearable status.
class WearableStatusSnapshot {
  const WearableStatusSnapshot({
    required this.connection,
    required this.permissions,
    required this.sensorStream,
    required this.mounting,
    required this.uciCalibration,
    required this.inferenceIntegration,
  });

  /// Ordinary dashboard / route: no wearable observations exist.
  const WearableStatusSnapshot.unobserved()
    : connection = WearableConnectionState.disconnected,
      permissions = WearablePermissionState.notChecked,
      sensorStream = WearableSensorStreamState.unavailable,
      mounting = WearableMountState.notChecked,
      uciCalibration = WearableUciCalibrationState.notChecked,
      inferenceIntegration = WearableInferenceIntegrationState.notIntegrated;

  final WearableConnectionState connection;
  final WearablePermissionState permissions;
  final WearableSensorStreamState sensorStream;
  final WearableMountState mounting;
  final WearableUciCalibrationState uciCalibration;
  final WearableInferenceIntegrationState inferenceIntegration;

  WearableStatusSnapshot copyWith({
    WearableConnectionState? connection,
    WearablePermissionState? permissions,
    WearableSensorStreamState? sensorStream,
    WearableMountState? mounting,
    WearableUciCalibrationState? uciCalibration,
    WearableInferenceIntegrationState? inferenceIntegration,
  }) {
    return WearableStatusSnapshot(
      connection: connection ?? this.connection,
      permissions: permissions ?? this.permissions,
      sensorStream: sensorStream ?? this.sensorStream,
      mounting: mounting ?? this.mounting,
      uciCalibration: uciCalibration ?? this.uciCalibration,
      inferenceIntegration: inferenceIntegration ?? this.inferenceIntegration,
    );
  }
}
