import '../data/wearable_status_snapshot.dart';

/// User-facing copy for one wearable-status row.
class WearableStatusRowCopy {
  const WearableStatusRowCopy({
    required this.title,
    required this.status,
    required this.explanation,
  });

  final String title;
  final String status;
  final String explanation;
}

WearableStatusRowCopy wearableConnectionCopy(WearableConnectionState state) {
  switch (state) {
    case WearableConnectionState.unknown:
      return const WearableStatusRowCopy(
        title: 'Wearable connection',
        status: 'Unknown',
        explanation:
            'No connection observation is available. A Bluetooth link '
            'alone does not mean monitoring is operating.',
      );
    case WearableConnectionState.disconnected:
      return const WearableStatusRowCopy(
        title: 'Wearable connection',
        status: 'Disconnected',
        explanation:
            'No wearable is connected. Connection by itself would not '
            'mean monitoring is operating.',
      );
    case WearableConnectionState.connected:
      return const WearableStatusRowCopy(
        title: 'Wearable connection',
        status: 'Connected',
        explanation:
            'A wearable link is present. Connection alone does not mean '
            'monitoring is operating.',
      );
  }
}

WearableStatusRowCopy wearablePermissionCopy(WearablePermissionState state) {
  switch (state) {
    case WearablePermissionState.unknown:
      return const WearableStatusRowCopy(
        title: 'Bluetooth and device permissions',
        status: 'Unknown',
        explanation:
            'Required Bluetooth and device permissions have not been '
            'observed. No permission result is assumed.',
      );
    case WearablePermissionState.notChecked:
      return const WearableStatusRowCopy(
        title: 'Bluetooth and device permissions',
        status: 'Not checked',
        explanation:
            'Required Bluetooth and device permissions have not been '
            'checked. No permission result is assumed.',
      );
    case WearablePermissionState.granted:
      return const WearableStatusRowCopy(
        title: 'Bluetooth and device permissions',
        status: 'Granted',
        explanation:
            'Required Bluetooth and device permissions are recorded as '
            'granted. This is not a live permission request.',
      );
    case WearablePermissionState.denied:
      return const WearableStatusRowCopy(
        title: 'Bluetooth and device permissions',
        status: 'Denied',
        explanation:
            'Required Bluetooth and device permissions are recorded as '
            'denied. This is not a live permission request.',
      );
  }
}

WearableStatusRowCopy wearableSensorStreamCopy(
  WearableSensorStreamState state,
) {
  switch (state) {
    case WearableSensorStreamState.unknown:
      return const WearableStatusRowCopy(
        title: 'Sensor data',
        status: 'Unknown',
        explanation:
            'No observation of sensor-data availability or stream '
            'validity is available.',
      );
    case WearableSensorStreamState.unavailable:
      return const WearableStatusRowCopy(
        title: 'Sensor data',
        status: 'Unavailable',
        explanation:
            'No usable sensor stream is available. Fresh activity cannot '
            'be shown as current.',
      );
    case WearableSensorStreamState.awaitingData:
      return const WearableStatusRowCopy(
        title: 'Sensor data',
        status: 'Awaiting sensor data',
        explanation:
            'A connection is present, but no valid sensor stream has '
            'been observed yet. Fresh activity is unavailable.',
      );
    case WearableSensorStreamState.interrupted:
      return const WearableStatusRowCopy(
        title: 'Sensor data',
        status: 'Stream interrupted',
        explanation:
            'The sensor stream was interrupted and is being rebuilt. '
            'Fresh activity is unavailable. Recorded history is not '
            'deleted, and an active emergency is not dismissed.',
      );
    case WearableSensorStreamState.valid:
      return const WearableStatusRowCopy(
        title: 'Sensor data',
        status: 'Valid sensor stream',
        explanation:
            'A valid sensor stream is recorded for this presentation. '
            'This does not mean models are running or that UCI context '
            'is available.',
      );
  }
}

WearableStatusRowCopy wearableMountCopy(WearableMountState state) {
  switch (state) {
    case WearableMountState.unknown:
      return const WearableStatusRowCopy(
        title: 'Wearable placement',
        status: 'Unknown',
        explanation:
            'Physical mounting and orientation have not been observed.',
      );
    case WearableMountState.notChecked:
      return const WearableStatusRowCopy(
        title: 'Wearable placement',
        status: 'Not checked',
        explanation: 'Physical mounting and orientation have not been checked.',
      );
    case WearableMountState.verified:
      return const WearableStatusRowCopy(
        title: 'Wearable placement',
        status: 'Verified',
        explanation:
            'Physical mounting and orientation are recorded as verified '
            'for this presentation only.',
      );
  }
}

WearableStatusRowCopy wearableUciCalibrationCopy(
  WearableUciCalibrationState state,
) {
  switch (state) {
    case WearableUciCalibrationState.unknown:
      return const WearableStatusRowCopy(
        title: 'UCI physical calibration',
        status: 'Unknown',
        explanation:
            'Physical Y and Z calibration for UCI activity context has '
            'not been observed. UCI remains gated until that calibration '
            'is completed.',
      );
    case WearableUciCalibrationState.notChecked:
      return const WearableStatusRowCopy(
        title: 'UCI physical calibration',
        status: 'Not checked',
        explanation:
            'Physical Y and Z calibration for UCI activity context has '
            'not been checked. UCI remains gated until that calibration '
            'is completed.',
      );
    case WearableUciCalibrationState.pending:
      return const WearableStatusRowCopy(
        title: 'UCI physical calibration',
        status: 'Pending',
        explanation:
            'Physical Y and Z calibration for UCI activity context is '
            'still required. UCI remains gated. This does not disable '
            'SisFall fall detection, and no UCI activity context is '
            'invented.',
      );
    case WearableUciCalibrationState.locked:
      return const WearableStatusRowCopy(
        title: 'UCI physical calibration',
        status: 'Completed',
        explanation:
            'Physical Y and Z calibration for UCI activity context is '
            'recorded as completed for this presentation only.',
      );
  }
}

WearableStatusRowCopy wearableInferenceCopy(
  WearableInferenceIntegrationState state,
) {
  switch (state) {
    case WearableInferenceIntegrationState.unknown:
      return const WearableStatusRowCopy(
        title: 'On-device model status',
        status: 'Unknown',
        explanation:
            'Local model and runtime integration has not been observed. '
            'Location and notification readiness are separate from '
            'sensor and model readiness.',
      );
    case WearableInferenceIntegrationState.notIntegrated:
      return const WearableStatusRowCopy(
        title: 'On-device model status',
        status: 'Not integrated',
        explanation:
            'On-device inference is not integrated on this phone. No '
            'model is running from these observations. Location and '
            'notification readiness are separate from sensor and model '
            'readiness.',
      );
  }
}

List<WearableStatusRowCopy> wearableStatusRows(
  WearableStatusSnapshot snapshot,
) {
  return [
    wearableConnectionCopy(snapshot.connection),
    wearablePermissionCopy(snapshot.permissions),
    wearableSensorStreamCopy(snapshot.sensorStream),
    wearableMountCopy(snapshot.mounting),
    wearableUciCalibrationCopy(snapshot.uciCalibration),
    wearableInferenceCopy(snapshot.inferenceIntegration),
  ];
}
