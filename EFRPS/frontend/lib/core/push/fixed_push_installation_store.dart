import 'push_installation_store.dart';

/// Stable installation id that does not rotate across clears or restarts.
///
/// Used by the physical-Android registration demo so ownership identity stays
/// consistent. Do not invent a new id merely to bypass ownership conflicts.
class FixedPushInstallationStore implements PushInstallationStore {
  FixedPushInstallationStore(this.installationId)
    : assert(installationId.isNotEmpty, 'installationId required');

  final String installationId;

  @override
  Future<String> getOrCreateInstallationId() async => installationId;

  @override
  Future<void> clear() async {
    // Intentionally keep the same id — demo identity must survive sign-out.
  }
}
