import 'package:flutter/foundation.dart';

import 'emergency_alert_models.dart';

/// Latest-20 alert list observation.
///
/// Cache/pending snapshots never authorize display of alert content or
/// navigation actions as confirmed.
@immutable
class EmergencyAlertListObservation {
  const EmergencyAlertListObservation({
    required this.alerts,
    required this.isFromCache,
    required this.hasPendingWrites,
    this.parseError,
  });

  final List<EmergencyAlert> alerts;
  final Object? parseError;
  final bool isFromCache;
  final bool hasPendingWrites;

  bool get isServerConfirmed => !isFromCache && !hasPendingWrites;

  bool get isConfirmedEmpty =>
      isServerConfirmed && alerts.isEmpty && parseError == null;

  bool get isConfirmedPopulated =>
      isServerConfirmed && alerts.isNotEmpty && parseError == null;

  bool get isMalformed => parseError != null;
}
