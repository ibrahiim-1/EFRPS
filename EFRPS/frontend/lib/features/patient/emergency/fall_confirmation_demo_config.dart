/// Demo-only timeout for the local possible-fall confirmation preview.
///
/// Kept separate from any future production response-period configuration.
abstract final class FallConfirmationDemoConfig {
  /// Configurable demo countdown length.
  static const Duration timeout = Duration(seconds: 10);

  /// How often the preview UI rechecks the fixed deadline while pending.
  static const Duration tickInterval = Duration(milliseconds: 200);
}
