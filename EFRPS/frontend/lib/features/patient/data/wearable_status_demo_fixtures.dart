import 'wearable_status_snapshot.dart';

/// Isolated development-preview scenarios for wearable readiness.
///
/// These fixtures are presentation data only. They do not check a physical
/// device, request permissions, or run models. Scenario selection must stay
/// inside the Wearable readiness preview.
enum WearableReadinessPreviewScenario {
  disconnected,
  awaitingSensorData,
  streamInterrupted,
  validStreamCalibrationPending,
}

extension WearableReadinessPreviewScenarioLabel
    on WearableReadinessPreviewScenario {
  String get label {
    switch (this) {
      case WearableReadinessPreviewScenario.disconnected:
        return 'Disconnected';
      case WearableReadinessPreviewScenario.awaitingSensorData:
        return 'Simulated connection, awaiting sensor data';
      case WearableReadinessPreviewScenario.streamInterrupted:
        return 'Simulated stream interruption/rebuilding';
      case WearableReadinessPreviewScenario.validStreamCalibrationPending:
        return 'Simulated valid sensor stream, UCI calibration pending';
    }
  }
}

WearableStatusSnapshot wearableStatusForPreviewScenario(
  WearableReadinessPreviewScenario scenario,
) {
  switch (scenario) {
    case WearableReadinessPreviewScenario.disconnected:
      return const WearableStatusSnapshot.unobserved();
    case WearableReadinessPreviewScenario.awaitingSensorData:
      return const WearableStatusSnapshot(
        connection: WearableConnectionState.connected,
        permissions: WearablePermissionState.unknown,
        sensorStream: WearableSensorStreamState.awaitingData,
        mounting: WearableMountState.notChecked,
        uciCalibration: WearableUciCalibrationState.notChecked,
        inferenceIntegration: WearableInferenceIntegrationState.notIntegrated,
      );
    case WearableReadinessPreviewScenario.streamInterrupted:
      return const WearableStatusSnapshot(
        connection: WearableConnectionState.connected,
        permissions: WearablePermissionState.unknown,
        sensorStream: WearableSensorStreamState.interrupted,
        mounting: WearableMountState.notChecked,
        uciCalibration: WearableUciCalibrationState.notChecked,
        inferenceIntegration: WearableInferenceIntegrationState.notIntegrated,
      );
    case WearableReadinessPreviewScenario.validStreamCalibrationPending:
      return const WearableStatusSnapshot(
        connection: WearableConnectionState.connected,
        permissions: WearablePermissionState.unknown,
        sensorStream: WearableSensorStreamState.valid,
        mounting: WearableMountState.notChecked,
        uciCalibration: WearableUciCalibrationState.pending,
        inferenceIntegration: WearableInferenceIntegrationState.notIntegrated,
      );
  }
}
