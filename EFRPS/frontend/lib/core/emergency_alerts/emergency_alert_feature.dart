import 'package:flutter/foundation.dart';

/// Compile-time gate for caretaker emergency-alert inbox (Stage 2 client).
///
/// Enabled only when explicitly passed, e.g. emulator runs:
/// `--dart-define=EFRPS_EMERGENCY_ALERT_INBOX=true`
///
/// When false, no alert subscriptions or queries are created.
const bool kEmergencyAlertInboxEnabled = bool.fromEnvironment(
  'EFRPS_EMERGENCY_ALERT_INBOX',
  defaultValue: false,
);

/// Test-only override for [isEmergencyAlertInboxEnabled]. Null uses the
/// compile-time define. Must stay null outside widget/unit tests.
@visibleForTesting
bool? debugEmergencyAlertInboxEnabledOverride;

/// Effective inbox gate (compile-time define, optionally overridden in tests).
bool get isEmergencyAlertInboxEnabled =>
    debugEmergencyAlertInboxEnabledOverride ?? kEmergencyAlertInboxEnabled;
