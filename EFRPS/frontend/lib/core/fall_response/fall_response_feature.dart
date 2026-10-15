/// Compile-time gate for fall-response UI (Stage 2 client).
///
/// Enabled only when explicitly passed, e.g. emulator runs:
/// `--dart-define=EFRPS_FALL_RESPONSE_UI=true`
const bool kFallResponseUiEnabled = bool.fromEnvironment(
  'EFRPS_FALL_RESPONSE_UI',
  defaultValue: false,
);
