import 'package:flutter/foundation.dart';

import 'push_notification_payload.dart';
import 'push_registration_backend.dart';

enum EmergencyAlertPushPhase {
  /// Flag/platform/environment off — no messaging work.
  inactive,

  /// Eligible but caretaker has not explicitly enabled.
  idle,

  /// Ready caretaker requested enable; permission / registration in flight.
  enabling,

  /// Permission denied by the user.
  permissionDenied,

  /// Trusted registration backend missing / failed closed.
  backendUnavailable,

  /// Registered with an active binding (local view of trusted upsert).
  registered,

  /// Transient enable/register failure (retry via explicit action).
  failed,
}

@immutable
class EmergencyAlertPushState {
  const EmergencyAlertPushState({
    required this.phase,
    this.registration,
    this.foregroundBanner,
    this.pendingNavigation,
    this.lastError,
    this.installationId,
  });

  const EmergencyAlertPushState.inactive()
    : phase = EmergencyAlertPushPhase.inactive,
      registration = null,
      foregroundBanner = null,
      pendingNavigation = null,
      lastError = null,
      installationId = null;

  final EmergencyAlertPushPhase phase;
  final PushRegistrationRecord? registration;
  final EmergencyAlertPushPayload? foregroundBanner;
  final EmergencyAlertPushPayload? pendingNavigation;
  final String? lastError;
  final String? installationId;

  bool get isRegistered => phase == EmergencyAlertPushPhase.registered;

  EmergencyAlertPushState copyWith({
    EmergencyAlertPushPhase? phase,
    PushRegistrationRecord? registration,
    bool clearRegistration = false,
    EmergencyAlertPushPayload? foregroundBanner,
    bool clearForegroundBanner = false,
    EmergencyAlertPushPayload? pendingNavigation,
    bool clearPendingNavigation = false,
    String? lastError,
    bool clearLastError = false,
    String? installationId,
    bool clearInstallationId = false,
  }) {
    return EmergencyAlertPushState(
      phase: phase ?? this.phase,
      registration: clearRegistration
          ? null
          : (registration ?? this.registration),
      foregroundBanner: clearForegroundBanner
          ? null
          : (foregroundBanner ?? this.foregroundBanner),
      pendingNavigation: clearPendingNavigation
          ? null
          : (pendingNavigation ?? this.pendingNavigation),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      installationId: clearInstallationId
          ? null
          : (installationId ?? this.installationId),
    );
  }
}
