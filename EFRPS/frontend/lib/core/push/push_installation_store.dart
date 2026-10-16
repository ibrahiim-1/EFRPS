import 'dart:math';

/// Stable-per-install id for Slice A registration identity.
///
/// B1 keeps an injectable store. Durable Android persistence is a later
/// hardening step; session-lifetime memory is enough for fake-backed tests.
abstract class PushInstallationStore {
  Future<String> getOrCreateInstallationId();

  Future<void> clear();
}

class MemoryPushInstallationStore implements PushInstallationStore {
  MemoryPushInstallationStore({String? seedId}) : _id = seedId;

  String? _id;
  final Random _random = Random();

  @override
  Future<String> getOrCreateInstallationId() async {
    final existing = _id;
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final created =
        'inst_${DateTime.now().toUtc().millisecondsSinceEpoch}_'
        '${_random.nextInt(1 << 32).toRadixString(16)}';
    _id = created;
    return created;
  }

  @override
  Future<void> clear() async {
    _id = null;
  }
}
