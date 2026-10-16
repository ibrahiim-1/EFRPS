import 'package:flutter/foundation.dart';

/// Slice A–compatible registration upsert result from a trusted backend.
@immutable
class PushRegistrationRecord {
  const PushRegistrationRecord({
    required this.registrationDocId,
    required this.ownerUid,
    required this.installationId,
    required this.bindingGeneration,
    required this.active,
    required this.projectId,
    required this.androidAppId,
  });

  final String registrationDocId;
  final String ownerUid;
  final String installationId;
  final int bindingGeneration;
  final bool active;
  final String projectId;
  final String androidAppId;
}

/// Trusted registration / ownership-transfer boundary (Slice A contracts).
///
/// Flutter must **not** write `deviceRegistrations`, `pushTokenOwnership`, or
/// `pushDispatches` directly. The HTTP bridge adapter talks only to the
/// dedicated loopback bridge. App entrypoints keep
/// [UnavailablePushRegistrationBackend], which fails closed.
abstract class PushRegistrationBackend {
  /// Whether this backend may be used to enable FCM auto-init / tokens.
  bool get isConfigured;

  Future<PushRegistrationRecord> upsertAndroidRegistration({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required String registrationToken,
    required String androidAppId,
  });

  /// Best-effort deactivate for an exact binding generation (sign-out).
  Future<bool> deactivateAndroidRegistration({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required int bindingGeneration,
  });
}

/// Default production path until the trusted bridge exists.
class UnavailablePushRegistrationBackend implements PushRegistrationBackend {
  const UnavailablePushRegistrationBackend();

  @override
  bool get isConfigured => false;

  @override
  Future<PushRegistrationRecord> upsertAndroidRegistration({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required String registrationToken,
    required String androidAppId,
  }) {
    throw StateError(
      'Push registration backend is unavailable. '
      'Refusing FCM registration until a trusted endpoint is configured.',
    );
  }

  @override
  Future<bool> deactivateAndroidRegistration({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required int bindingGeneration,
  }) async {
    return false;
  }
}

@immutable
class FakeRegistrationEntry {
  const FakeRegistrationEntry({required this.record, required this.token});

  final PushRegistrationRecord record;
  final String token;

  FakeRegistrationEntry copyWith({
    PushRegistrationRecord? record,
    String? token,
  }) {
    return FakeRegistrationEntry(
      record: record ?? this.record,
      token: token ?? this.token,
    );
  }
}

/// In-memory fake that models Slice A ownership / generation semantics for tests.
class FakePushRegistrationBackend implements PushRegistrationBackend {
  FakePushRegistrationBackend({this.configured = true});

  bool configured;
  bool failUpserts = false;
  bool failDeactivate = false;

  /// Test hook: upsert waits here before mutating registration state.
  Future<void>? upsertGate;

  final Map<String, FakeRegistrationEntry> byInstallKey =
      <String, FakeRegistrationEntry>{};
  final Map<String, String> tokenToInstallKey = <String, String>{};

  int upsertCalls = 0;
  int deactivateCalls = 0;
  final List<Map<String, Object?>> upsertLog = <Map<String, Object?>>[];
  final List<Map<String, Object?>> deactivateLog = <Map<String, Object?>>[];

  String _key(String ownerUid, String installationId) =>
      '$ownerUid|$installationId';

  @override
  bool get isConfigured => configured;

  @override
  Future<PushRegistrationRecord> upsertAndroidRegistration({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required String registrationToken,
    required String androidAppId,
  }) async {
    upsertCalls += 1;
    final gate = upsertGate;
    if (gate != null) {
      await gate;
    }
    upsertLog.add({
      'projectId': projectId,
      'ownerUid': ownerUid,
      'installationId': installationId,
      'registrationToken': registrationToken,
      'androidAppId': androidAppId,
    });
    if (!configured) {
      throw StateError('Fake backend not configured.');
    }
    if (failUpserts) {
      throw StateError('Injected upsert failure.');
    }

    final priorKey = tokenToInstallKey[registrationToken];
    if (priorKey != null && priorKey != _key(ownerUid, installationId)) {
      final prior = byInstallKey[priorKey];
      if (prior != null && prior.record.active) {
        byInstallKey[priorKey] = prior.copyWith(
          record: PushRegistrationRecord(
            registrationDocId: prior.record.registrationDocId,
            ownerUid: prior.record.ownerUid,
            installationId: prior.record.installationId,
            bindingGeneration: prior.record.bindingGeneration,
            active: false,
            projectId: prior.record.projectId,
            androidAppId: prior.record.androidAppId,
          ),
        );
      }
    }

    final key = _key(ownerUid, installationId);
    final existing = byInstallKey[key];
    final bindingGeneration = existing == null
        ? 1
        : (existing.record.active && existing.token == registrationToken
              ? existing.record.bindingGeneration
              : existing.record.bindingGeneration + 1);

    final record = PushRegistrationRecord(
      registrationDocId: 'reg_${ownerUid}_$installationId',
      ownerUid: ownerUid,
      installationId: installationId,
      bindingGeneration: bindingGeneration,
      active: true,
      projectId: projectId,
      androidAppId: androidAppId,
    );
    byInstallKey[key] = FakeRegistrationEntry(
      record: record,
      token: registrationToken,
    );
    tokenToInstallKey[registrationToken] = key;
    return record;
  }

  @override
  Future<bool> deactivateAndroidRegistration({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required int bindingGeneration,
  }) async {
    deactivateCalls += 1;
    deactivateLog.add({
      'projectId': projectId,
      'ownerUid': ownerUid,
      'installationId': installationId,
      'bindingGeneration': bindingGeneration,
    });
    if (failDeactivate) {
      return false;
    }
    final key = _key(ownerUid, installationId);
    final existing = byInstallKey[key];
    if (existing == null) {
      return false;
    }
    if (existing.record.bindingGeneration != bindingGeneration) {
      return false;
    }
    if (!existing.record.active) {
      return true;
    }
    byInstallKey[key] = existing.copyWith(
      record: PushRegistrationRecord(
        registrationDocId: existing.record.registrationDocId,
        ownerUid: existing.record.ownerUid,
        installationId: existing.record.installationId,
        bindingGeneration: existing.record.bindingGeneration,
        active: false,
        projectId: existing.record.projectId,
        androidAppId: existing.record.androidAppId,
      ),
    );
    return true;
  }
}
