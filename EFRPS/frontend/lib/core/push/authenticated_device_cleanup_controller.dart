import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../accounts/account_session_controller.dart';
import 'authenticated_enrollment_controller.dart';
import 'emergency_alert_push_feature.dart';
import 'http_proof_of_receipt_enrollment_backend.dart';
import 'proof_of_receipt_enrollment_backend.dart';
import 'push_bridge_transport.dart';
import 'push_registration_credentials.dart';

class DeviceCleanupFailure implements Exception {
  const DeviceCleanupFailure();
  @override
  String toString() => 'DeviceCleanupFailure(unconfirmed)';
}

class OwnedDeviceBinding {
  const OwnedDeviceBinding({
    required this.ownerUid,
    required this.installationId,
    required this.generation,
    required this.active,
  });
  final String ownerUid, installationId;
  final int generation;
  final bool active;
}

abstract class OwnedDeviceBindingLookup {
  Future<OwnedDeviceBinding?> read({
    required PushAccountCredential credential,
    required String installationId,
  });
}

class HttpOwnedDeviceBindingLookup implements OwnedDeviceBindingLookup {
  HttpOwnedDeviceBindingLookup({
    required this.base,
    required this.credentials,
    required this.transport,
  }) {
    if (base.scheme != 'http' ||
        base.host != '127.0.0.1' ||
        !base.hasPort ||
        base.port != 18273 ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        (base.path.isNotEmpty && base.path != '/')) {
      throw const DeviceCleanupFailure();
    }
  }
  final Uri base;
  final PushRegistrationCredentialProvider credentials;
  final PushBridgeTransport transport;

  @override
  Future<OwnedDeviceBinding?> read({
    required PushAccountCredential credential,
    required String installationId,
  }) async {
    try {
      final watch = Stopwatch()..start();
      Duration remaining() {
        final left = const Duration(seconds: 12) - watch.elapsed;
        if (left <= Duration.zero || credentials.currentUid != credential.uid) {
          throw const DeviceCleanupFailure();
        }
        return left;
      }

      final token = await credential.bearerToken().timeout(remaining());
      remaining();
      if (token == null ||
          token.isEmpty ||
          token.length > 8192 ||
          RegExp(r'[\s\x00]').hasMatch(token)) {
        throw const DeviceCleanupFailure();
      }
      final response = await transport
          .send(
            PushBridgeRequest(
              url: base.replace(path: '/v1/device-registrations:read'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: utf8.encode(
                jsonEncode({
                  'projectId': kEnrollmentHttpProjectId,
                  'androidAppId': kEmergencyAlertPushAndroidAppId,
                  'installationId': installationId,
                }),
              ),
              timeout: remaining(),
              maxResponseBytes: 4096,
            ),
          )
          .timeout(remaining());
      remaining();
      if (response.redirected ||
          response.statusCode != 200 ||
          response.bodyBytes.length > 4096) {
        throw const DeviceCleanupFailure();
      }
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      const keys = {
        'schemaVersion',
        'projectId',
        'androidAppId',
        'ownerUid',
        'installationId',
        'registration',
      };
      if (value is! Map<String, dynamic> ||
          value.length != keys.length ||
          value.keys.any((key) => !keys.contains(key)) ||
          value['schemaVersion'] is! int ||
          value['schemaVersion'] != 1 ||
          value['projectId'] != kEnrollmentHttpProjectId ||
          value['androidAppId'] != kEmergencyAlertPushAndroidAppId ||
          value['ownerUid'] != credential.uid ||
          value['installationId'] != installationId) {
        throw const DeviceCleanupFailure();
      }
      final registration = value['registration'];
      if (registration == null) return null;
      if (registration is! Map<String, dynamic> ||
          registration.length != 3 ||
          registration['registrationDocId'] is! String ||
          !RegExp(
            r'^[a-f0-9]{64}$',
          ).hasMatch(registration['registrationDocId'] as String) ||
          registration['bindingGeneration'] is! int ||
          registration['bindingGeneration'] < 1 ||
          registration['active'] is! bool) {
        throw const DeviceCleanupFailure();
      }
      return OwnedDeviceBinding(
        ownerUid: credential.uid,
        installationId: installationId,
        generation: registration['bindingGeneration'] as int,
        active: registration['active'] as bool,
      );
    } catch (_) {
      throw const DeviceCleanupFailure();
    }
  }
}

enum DeviceCleanupPhase {
  idle,
  checking,
  found,
  missing,
  deactivating,
  confirmed,
  changed,
  failed,
}

/// Two explicit actions: read this owner's binding, then deactivate exactly
/// that displayed generation using a fresh credential. Never re-enrolls.
class AuthenticatedDeviceCleanupController extends ChangeNotifier {
  AuthenticatedDeviceCleanupController({
    required this.accountSession,
    required this.credentials,
    required this.lookup,
    required this.backend,
    required this.enrollment,
    required this.installationId,
    this.timeout = const Duration(seconds: 12),
  }) {
    if (timeout <= Duration.zero) {
      throw ArgumentError('Positive timeout required.');
    }
    _owner = accountSession.currentIdentity?.uid;
    accountSession.addListener(_onAccount);
  }
  final AccountSessionController accountSession;
  final PushRegistrationCredentialProvider credentials;
  final OwnedDeviceBindingLookup lookup;
  final ProofOfReceiptEnrollmentBackend backend;
  final AuthenticatedEnrollmentController enrollment;
  final String installationId;
  final Duration timeout;
  String? _owner;
  int _epoch = 0;
  bool _disposed = false;
  OwnedDeviceBinding? binding;
  DeviceCleanupPhase phase = DeviceCleanupPhase.idle;
  bool get busy =>
      phase == DeviceCleanupPhase.checking ||
      phase == DeviceCleanupPhase.deactivating;
  String? get _uid => accountSession.currentIdentity?.uid;

  void _onAccount() {
    if (_disposed || _owner == _uid) return;
    _epoch++;
    _owner = _uid;
    binding = null;
    phase = DeviceCleanupPhase.idle;
    notifyListeners();
  }

  Future<void> check() async {
    if (_disposed || busy) return;
    binding = null;
    await _action(DeviceCleanupPhase.checking, (credential) async {
      final observed = await lookup.read(
        credential: credential,
        installationId: installationId,
      );
      if (observed != null &&
          (observed.ownerUid != credential.uid ||
              observed.installationId != installationId ||
              observed.generation < 1)) {
        throw const DeviceCleanupFailure();
      }
      return () {
        binding = observed;
        phase = observed == null
            ? DeviceCleanupPhase.missing
            : DeviceCleanupPhase.found;
      };
    });
  }

  Future<void> deactivateDisplayedGeneration() async {
    final observed = binding;
    if (_disposed ||
        busy ||
        phase != DeviceCleanupPhase.found ||
        observed == null ||
        observed.ownerUid != _uid ||
        observed.installationId != installationId) {
      return;
    }
    await _action(DeviceCleanupPhase.deactivating, (credential) async {
      final result = await backend.deactivate(
        credential: credential,
        projectId: kEnrollmentHttpProjectId,
        androidAppId: kEmergencyAlertPushAndroidAppId,
        installationId: installationId,
        bindingGeneration: observed.generation,
      );
      if (result.bindingGeneration != observed.generation ||
          !(result.deactivated &&
                  const {
                    'deactivated',
                    'already_inactive',
                  }.contains(result.outcome) ||
              !result.deactivated &&
                  const {
                    'not_found',
                    'generation_mismatch',
                  }.contains(result.outcome))) {
        throw const DeviceCleanupFailure();
      }
      return () {
        enrollment.reconcileVerifiedCleanup(
          ownerUid: credential.uid,
          projectId: kEnrollmentHttpProjectId,
          androidAppId: kEmergencyAlertPushAndroidAppId,
          installationId: installationId,
          bindingGeneration: observed.generation,
          result: result,
        );
        phase = result.outcome == 'generation_mismatch'
            ? DeviceCleanupPhase.changed
            : DeviceCleanupPhase.confirmed;
        binding = null;
      };
    });
  }

  Future<void> _action(
    DeviceCleanupPhase pendingPhase,
    Future<void Function()> Function(PushAccountCredential) action,
  ) async {
    final uid = _uid;
    if (uid == null || credentials.currentUid != uid) return;
    final epoch = _epoch;
    phase = pendingPhase;
    notifyListeners();
    final watch = Stopwatch()..start();
    bool current() =>
        !_disposed &&
        epoch == _epoch &&
        _uid == uid &&
        credentials.currentUid == uid;
    Duration remaining() {
      final left = timeout - watch.elapsed;
      if (!current() || left <= Duration.zero) {
        throw const DeviceCleanupFailure();
      }
      return left;
    }

    PushAccountCredential? credential;
    var abandoned = false;
    try {
      final future = credentials.credentialFor(uid);
      future.then<void>((value) {
        if (abandoned) value?.release();
      }, onError: (Object _, StackTrace _) {});
      credential = await future.timeout(remaining());
      if (credential == null || credential.uid != uid) {
        throw const DeviceCleanupFailure();
      }
      remaining();
      final apply = await action(credential).timeout(remaining());
      if (current()) apply();
    } catch (_) {
      if (current()) {
        binding = null;
        phase = DeviceCleanupPhase.failed;
      }
    } finally {
      abandoned = true;
      credential?.release();
      if (current()) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    accountSession.removeListener(_onAccount);
    binding = null;
    super.dispose();
  }
}
