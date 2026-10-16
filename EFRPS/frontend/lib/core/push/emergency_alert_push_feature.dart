import 'package:flutter/foundation.dart';

/// Compile-time gate for caretaker emergency-alert push (Slice B1 client).
///
/// Enabled only when explicitly passed:
/// `--dart-define=EFRPS_EMERGENCY_ALERT_PUSH=true`
///
/// Also requires an explicit supported environment:
/// `--dart-define=EFRPS_PUSH_ENVIRONMENT=<projectId>`
///
/// When false / unsupported, no FCM auto-init, token, or registration work runs.
/// Web and non-Android platforms stay push-free even if the define is true.
const bool kEmergencyAlertPushEnabled = bool.fromEnvironment(
  'EFRPS_EMERGENCY_ALERT_PUSH',
  defaultValue: false,
);

/// Explicit Firebase / demo project id for push registration binding.
const String kEmergencyAlertPushEnvironment = String.fromEnvironment(
  'EFRPS_PUSH_ENVIRONMENT',
  defaultValue: '',
);

/// Application id bound to Android push registrations (Slice A contract).
const String kEmergencyAlertPushAndroidAppId = 'com.example.efrps_mobile';

/// Environments allowed for Slice B1 client registration binding.
const Set<String> kSupportedEmergencyAlertPushEnvironments = {
  'demo-efrps-accounts',
  'efrps-development-35b58',
};

/// Test-only override for [isEmergencyAlertPushEnabled]. Null uses compiles.
@visibleForTesting
bool? debugEmergencyAlertPushEnabledOverride;

/// Test-only override for [emergencyAlertPushEnvironment].
@visibleForTesting
String? debugEmergencyAlertPushEnvironmentOverride;

/// Test-only override for Android platform gating (null = use real platform).
@visibleForTesting
bool? debugEmergencyAlertPushForceAndroidOverride;

/// Effective compile-time push flag (optionally overridden in tests).
bool get isEmergencyAlertPushEnabled =>
    debugEmergencyAlertPushEnabledOverride ?? kEmergencyAlertPushEnabled;

String get emergencyAlertPushEnvironment =>
    debugEmergencyAlertPushEnvironmentOverride ?? kEmergencyAlertPushEnvironment;

bool get isEmergencyAlertPushEnvironmentSupported {
  final env = emergencyAlertPushEnvironment.trim();
  return env.isNotEmpty &&
      kSupportedEmergencyAlertPushEnvironments.contains(env);
}

bool get isEmergencyAlertPushAndroidPlatform {
  if (debugEmergencyAlertPushForceAndroidOverride != null) {
    return debugEmergencyAlertPushForceAndroidOverride!;
  }
  if (kIsWeb) {
    return false;
  }
  return defaultTargetPlatform == TargetPlatform.android;
}

/// True only when flag-on, Android, and an explicit supported environment.
bool get isEmergencyAlertPushRuntimeEligible =>
    isEmergencyAlertPushEnabled &&
    isEmergencyAlertPushAndroidPlatform &&
    isEmergencyAlertPushEnvironmentSupported;
