import 'dart:async';
import 'dart:convert';

import 'emergency_alert_push_feature.dart';
import 'push_bridge_transport.dart';
import 'push_registration_backend.dart';
import 'push_registration_credentials.dart';
import 'push_registration_failure.dart';

/// Dedicated demo project accepted by the registration bridge.
const String kPushRegistrationBridgeProjectId = 'demo-efrps-accounts';

const String kPushRegistrationBridgeUpsertPath =
    '/v1/device-registrations:upsert';
const String kPushRegistrationBridgeDeactivatePath =
    '/v1/device-registrations:deactivate';

const int kPushRegistrationMaxBodyBytes = 8192;
const int kPushRegistrationMaxTokenChars = 4096;

const Set<String> _loopbackHosts = {'127.0.0.1', 'localhost', '::1'};

/// Auth and Firestore emulator ports this client must not treat as the bridge.
const Set<int> kPushRegistrationForbiddenBridgePorts = {
  8080,
  8088,
  8200,
  8210,
  8220,
  8230,
  8240,
  8250,
  8260,
  9099,
  9200,
  9210,
  9230,
  9250,
  9260,
};

final RegExp _registrationDocId = RegExp(r'^[a-f0-9]{64}$');
final RegExp _safeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$');
final RegExp _bridgeErrorCode = RegExp(r'^[a-z_]{1,40}$');

/// Loopback bridge address for [kPushRegistrationBridgeProjectId] only.
class EmulatorPushBridgeConfig {
  EmulatorPushBridgeConfig._({
    required this.projectId,
    required this.baseUri,
    required this.androidAppId,
  });

  final String projectId;
  final Uri baseUri;
  final String androidAppId;

  factory EmulatorPushBridgeConfig.parse({
    required String projectId,
    required Uri baseUri,
    String androidAppId = kEmergencyAlertPushAndroidAppId,
  }) {
    final project = projectId.trim();
    if (project != kPushRegistrationBridgeProjectId) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidConfiguration,
      );
    }
    if (androidAppId != kEmergencyAlertPushAndroidAppId) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidConfiguration,
      );
    }
    if (baseUri.scheme != 'http' || !baseUri.hasPort) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidConfiguration,
      );
    }
    if (baseUri.userInfo.isNotEmpty ||
        baseUri.hasQuery ||
        baseUri.hasFragment ||
        (baseUri.path.isNotEmpty && baseUri.path != '/')) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidConfiguration,
      );
    }
    final host = _normalizeHost(baseUri.host);
    if (!_loopbackHosts.contains(host)) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidConfiguration,
      );
    }
    final port = baseUri.port;
    if (port <= 0 ||
        port > 65535 ||
        kPushRegistrationForbiddenBridgePorts.contains(port)) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidConfiguration,
      );
    }
    return EmulatorPushBridgeConfig._(
      projectId: project,
      baseUri: Uri(scheme: 'http', host: host, port: port),
      androidAppId: androidAppId,
    );
  }

  Uri resolve(String path) => baseUri.replace(path: path);
}

String _normalizeHost(String host) {
  final trimmed = host.trim().toLowerCase();
  if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
    return trimmed.substring(1, trimmed.length - 1);
  }
  return trimmed;
}

class _CleanupContext {
  _CleanupContext({
    required this.credential,
    required this.ownerUid,
    required this.installationId,
    required this.bindingGeneration,
  });

  final PushAccountCredential credential;
  final String ownerUid;
  final String installationId;
  final int bindingGeneration;
  bool released = false;

  void release() {
    if (released) {
      return;
    }
    released = true;
    credential.release();
  }
}

/// HTTP client for the emulator registration bridge.
///
/// Does not write registration, ownership, or dispatch documents. Does not
/// read [FirebaseAuth.instance]. Invalid configuration throws before any
/// credential or HTTP call. In-flight upserts keep the initiating account's
/// credential so a later exact-generation deactivate does not use the next
/// account's token.
class HttpPushRegistrationBackend implements PushRegistrationBackend {
  HttpPushRegistrationBackend({
    required EmulatorPushBridgeConfig config,
    required PushRegistrationCredentialProvider credentials,
    required PushBridgeTransport transport,
    this.timeout = const Duration(seconds: 8),
    this.maxResponseBytes = kPushRegistrationMaxBodyBytes,
  }) : _config = config,
       _credentials = credentials,
       _transport = transport;

  final EmulatorPushBridgeConfig _config;
  final PushRegistrationCredentialProvider _credentials;
  final PushBridgeTransport _transport;
  final Duration timeout;
  final int maxResponseBytes;

  final Map<String, _CleanupContext> _cleanup = <String, _CleanupContext>{};
  Future<void> _queue = Future<void>.value();

  @override
  bool get isConfigured => true;

  @override
  Future<PushRegistrationRecord> upsertAndroidRegistration({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required String registrationToken,
    required String androidAppId,
  }) {
    return _exclusive((deadline) async {
      _requireBinding(
        projectId: projectId,
        ownerUid: ownerUid,
        installationId: installationId,
        androidAppId: androidAppId,
      );
      _requireToken(registrationToken);
      final credential = await _credentialForOperation(ownerUid, deadline);
      try {
        final payload = await _post(
          deadline: deadline,
          path: kPushRegistrationBridgeUpsertPath,
          credential: credential,
          ownerUid: ownerUid,
          body: <String, Object?>{
            'projectId': projectId,
            'androidAppId': androidAppId,
            'installationId': installationId,
            'registrationToken': registrationToken,
            'ownerUid': ownerUid,
          },
        );
        final record = _recordFromUpsert(
          payload,
          projectId: projectId,
          ownerUid: ownerUid,
          installationId: installationId,
          androidAppId: androidAppId,
        );
        _retainCleanup(
          credential: credential,
          ownerUid: ownerUid,
          installationId: installationId,
          bindingGeneration: record.bindingGeneration,
        );
        return record;
      } catch (_) {
        credential.release();
        rethrow;
      }
    });
  }

  @override
  Future<bool> deactivateAndroidRegistration({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required int bindingGeneration,
  }) {
    return _exclusive((deadline) async {
      _requireBinding(
        projectId: projectId,
        ownerUid: ownerUid,
        installationId: installationId,
        androidAppId: _config.androidAppId,
      );
      if (bindingGeneration < 1) {
        throw const PushRegistrationFailure(
          PushRegistrationFailureCode.invalidArgument,
        );
      }
      final context = _cleanup[_key(ownerUid, installationId)];
      if (context == null ||
          context.released ||
          context.ownerUid != ownerUid ||
          context.installationId != installationId ||
          context.bindingGeneration != bindingGeneration) {
        throw const PushRegistrationFailure(
          PushRegistrationFailureCode.cleanupUnavailable,
        );
      }
      final String? token;
      try {
        token = await _bearerWithin(
          context.credential.bearerToken(),
          deadline,
          context.credential,
          ownerUid,
        );
      } on PushRegistrationFailure {
        _dropCleanup(ownerUid, installationId);
        rethrow;
      }
      if (token == null) {
        _dropCleanup(ownerUid, installationId);
        throw const PushRegistrationFailure(
          PushRegistrationFailureCode.cleanupUnavailable,
        );
      }
      try {
        final payload = await _post(
          deadline: deadline,
          path: kPushRegistrationBridgeDeactivatePath,
          credential: context.credential,
          ownerUid: ownerUid,
          body: <String, Object?>{
            'projectId': projectId,
            'androidAppId': _config.androidAppId,
            'installationId': installationId,
            'bindingGeneration': bindingGeneration,
            'ownerUid': ownerUid,
          },
        );
        final deactivated = _deactivatedFromResponse(
          payload,
          bindingGeneration: bindingGeneration,
        );
        if (deactivated || _outcome(payload) == 'not_found') {
          context.release();
          _cleanup.remove(_key(ownerUid, installationId));
        }
        return deactivated;
      } on PushRegistrationFailure catch (error) {
        if (error.code == PushRegistrationFailureCode.unauthenticated) {
          context.release();
          _cleanup.remove(_key(ownerUid, installationId));
        }
        rethrow;
      }
    });
  }

  Future<PushAccountCredential> _credentialForOperation(
    String ownerUid,
    DateTime deadline,
  ) async {
    final before = _credentials.currentUid;
    if (before == null) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.unauthenticated,
      );
    }
    if (before != ownerUid) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.identityChanged,
      );
    }
    final Future<PushAccountCredential?> credentialFuture;
    try {
      credentialFuture = _credentials.credentialFor(ownerUid);
    } catch (_) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.unavailable,
      );
    }
    final PushAccountCredential? credential;
    try {
      credential = await credentialFuture.timeout(_remaining(deadline));
    } on TimeoutException {
      _releaseCredentialLater(credentialFuture);
      throw const PushRegistrationFailure(PushRegistrationFailureCode.timeout);
    } on PushRegistrationFailure {
      _releaseCredentialLater(credentialFuture);
      rethrow;
    } catch (_) {
      _releaseCredentialLater(credentialFuture);
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.unavailable,
      );
    }
    if (!_deadlineOpen(deadline)) {
      credential?.release();
      throw const PushRegistrationFailure(PushRegistrationFailureCode.timeout);
    }
    final after = _credentials.currentUid;
    if (credential == null ||
        credential.uid != ownerUid ||
        after == null ||
        after != ownerUid) {
      credential?.release();
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.identityChanged,
      );
    }
    final token = await _bearerWithin(
      credential.bearerToken(),
      deadline,
      credential,
      ownerUid,
    );
    if (token == null || _credentials.currentUid != ownerUid) {
      credential.release();
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.identityChanged,
      );
    }
    return credential;
  }

  /// A credential future that outlives the deadline is released and never used.
  void _releaseCredentialLater(Future<PushAccountCredential?> future) {
    unawaited(
      future.then<void>((credential) {
        credential?.release();
      }, onError: (Object _, StackTrace _) {}),
    );
  }

  Future<String?> _bearerWithin(
    Future<String?> pending,
    DateTime deadline,
    PushAccountCredential credential,
    String ownerUid,
  ) async {
    final String? token;
    try {
      token = await pending.timeout(_remaining(deadline));
    } on TimeoutException {
      credential.release();
      unawaited(
        pending.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      throw const PushRegistrationFailure(PushRegistrationFailureCode.timeout);
    } on PushRegistrationFailure {
      credential.release();
      rethrow;
    } catch (_) {
      credential.release();
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.unavailable,
      );
    }
    if (!_deadlineOpen(deadline)) {
      credential.release();
      throw const PushRegistrationFailure(PushRegistrationFailureCode.timeout);
    }
    if (credential.uid != ownerUid) {
      credential.release();
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.identityChanged,
      );
    }
    return token;
  }

  Duration _remaining(DateTime deadline) {
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      throw const PushRegistrationFailure(PushRegistrationFailureCode.timeout);
    }
    return remaining;
  }

  bool _deadlineOpen(DateTime deadline) => DateTime.now().isBefore(deadline);

  void _dropCleanup(String ownerUid, String installationId) {
    final key = _key(ownerUid, installationId);
    _cleanup.remove(key)?.release();
  }

  void _retainCleanup({
    required PushAccountCredential credential,
    required String ownerUid,
    required String installationId,
    required int bindingGeneration,
  }) {
    final key = _key(ownerUid, installationId);
    final previous = _cleanup.remove(key);
    if (previous != null && !identical(previous.credential, credential)) {
      previous.release();
    }
    _cleanup[key] = _CleanupContext(
      credential: credential,
      ownerUid: ownerUid,
      installationId: installationId,
      bindingGeneration: bindingGeneration,
    );
  }

  Future<Map<String, Object?>> _post({
    required DateTime deadline,
    required String path,
    required PushAccountCredential credential,
    required String ownerUid,
    required Map<String, Object?> body,
  }) async {
    if (!_deadlineOpen(deadline)) {
      throw const PushRegistrationFailure(PushRegistrationFailureCode.timeout);
    }
    if (credential.uid != ownerUid) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.identityChanged,
      );
    }
    final token = await _bearerWithin(
      credential.bearerToken(),
      deadline,
      credential,
      ownerUid,
    );
    if (token == null || credential.uid != ownerUid) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.cleanupUnavailable,
      );
    }
    final encoded = utf8.encode(jsonEncode(body));
    if (encoded.length > kPushRegistrationMaxBodyBytes) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidArgument,
      );
    }
    // Stopping this wait does not cancel a request the transport already
    // wrote. A timeout is not retried and does not claim the server write
    // was undone. A response that arrives after the deadline is ignored.
    final responseFuture = _transport.send(
      PushBridgeRequest(
        url: _config.resolve(path),
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: encoded,
        timeout: _remaining(deadline),
        maxResponseBytes: maxResponseBytes,
      ),
    );
    final PushBridgeResponse response;
    try {
      response = await responseFuture.timeout(_remaining(deadline));
    } on PushRegistrationFailure {
      unawaited(
        responseFuture.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      rethrow;
    } on TimeoutException {
      unawaited(
        responseFuture.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      throw const PushRegistrationFailure(PushRegistrationFailureCode.timeout);
    } catch (_) {
      unawaited(
        responseFuture.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.unavailable,
      );
    }
    if (!_deadlineOpen(deadline)) {
      throw const PushRegistrationFailure(PushRegistrationFailureCode.timeout);
    }
    if (response.redirected ||
        (response.statusCode >= 300 && response.statusCode < 400)) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.redirectRefused,
      );
    }
    if (response.bodyBytes.length > maxResponseBytes) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.malformedResponse,
      );
    }
    final decoded = _decodeObject(response.bodyBytes);
    if (response.statusCode == 200) {
      return decoded;
    }
    throw _failureForStatus(response.statusCode, decoded);
  }

  Map<String, Object?> _decodeObject(List<int> bytes) {
    try {
      final text = utf8.decode(bytes);
      final value = jsonDecode(text);
      if (value is! Map) {
        throw const PushRegistrationFailure(
          PushRegistrationFailureCode.malformedResponse,
        );
      }
      return value.map((key, item) => MapEntry(key.toString(), item));
    } on PushRegistrationFailure {
      rethrow;
    } catch (_) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.malformedResponse,
      );
    }
  }

  PushRegistrationFailure _failureForStatus(
    int status,
    Map<String, Object?> body,
  ) {
    final raw = body['error'];
    final code = raw is String && _bridgeErrorCode.hasMatch(raw) ? raw : '';
    switch (status) {
      case 401:
        return const PushRegistrationFailure(
          PushRegistrationFailureCode.unauthenticated,
        );
      case 403:
        if (code == 'profile_ineligible') {
          return const PushRegistrationFailure(
            PushRegistrationFailureCode.profileIneligible,
          );
        }
        return const PushRegistrationFailure(
          PushRegistrationFailureCode.identityChanged,
        );
      case 409:
        if (code == 'ownership_conflict') {
          return const PushRegistrationFailure(
            PushRegistrationFailureCode.ownershipConflict,
          );
        }
        if (code == 'conflict') {
          return const PushRegistrationFailure(
            PushRegistrationFailureCode.versionConflict,
          );
        }
        return const PushRegistrationFailure(
          PushRegistrationFailureCode.malformedResponse,
        );
      case 408:
        return const PushRegistrationFailure(
          PushRegistrationFailureCode.timeout,
        );
      default:
        if (status == 503 || status == 502 || status == 504) {
          return const PushRegistrationFailure(
            PushRegistrationFailureCode.unavailable,
          );
        }
        return const PushRegistrationFailure(
          PushRegistrationFailureCode.malformedResponse,
        );
    }
  }

  PushRegistrationRecord _recordFromUpsert(
    Map<String, Object?> payload, {
    required String projectId,
    required String ownerUid,
    required String installationId,
    required String androidAppId,
  }) {
    if (payload.containsKey('registrationToken') ||
        payload.containsKey('Authorization')) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.malformedResponse,
      );
    }
    final docId = payload['registrationDocId'];
    final generation = payload['bindingGeneration'];
    if (payload['ownerUid'] != ownerUid ||
        payload['installationId'] != installationId ||
        payload['projectId'] != projectId ||
        payload['androidAppId'] != androidAppId ||
        payload['active'] != true ||
        docId is! String ||
        !_registrationDocId.hasMatch(docId) ||
        generation is! int ||
        generation < 1) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.malformedResponse,
      );
    }
    return PushRegistrationRecord(
      registrationDocId: docId,
      ownerUid: ownerUid,
      installationId: installationId,
      bindingGeneration: generation,
      active: true,
      projectId: projectId,
      androidAppId: androidAppId,
    );
  }

  bool _deactivatedFromResponse(
    Map<String, Object?> payload, {
    required int bindingGeneration,
  }) {
    if (payload.containsKey('registrationToken') ||
        payload.containsKey('Authorization')) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.malformedResponse,
      );
    }
    final outcome = _outcome(payload);
    final deactivated = payload['deactivated'];
    final generation = payload['bindingGeneration'];
    if (deactivated is! bool || generation != bindingGeneration) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.malformedResponse,
      );
    }
    if (outcome == 'deactivated' || outcome == 'already_inactive') {
      if (!deactivated) {
        throw const PushRegistrationFailure(
          PushRegistrationFailureCode.malformedResponse,
        );
      }
      return true;
    }
    if (outcome == 'not_found' ||
        outcome == 'generation_mismatch' ||
        outcome == 'conflict') {
      if (deactivated) {
        throw const PushRegistrationFailure(
          PushRegistrationFailureCode.malformedResponse,
        );
      }
      return false;
    }
    throw const PushRegistrationFailure(
      PushRegistrationFailureCode.malformedResponse,
    );
  }

  String _outcome(Map<String, Object?> payload) {
    final outcome = payload['outcome'];
    if (outcome is! String) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.malformedResponse,
      );
    }
    return outcome;
  }

  void _requireBinding({
    required String projectId,
    required String ownerUid,
    required String installationId,
    required String androidAppId,
  }) {
    if (projectId != _config.projectId ||
        androidAppId != _config.androidAppId) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidConfiguration,
      );
    }
    if (!_safe(ownerUid) || !_safe(installationId)) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidArgument,
      );
    }
  }

  void _requireToken(String token) {
    if (token.isEmpty ||
        token.length > kPushRegistrationMaxTokenChars ||
        token.contains('\r') ||
        token.contains('\n') ||
        token.contains('\x00')) {
      throw const PushRegistrationFailure(
        PushRegistrationFailureCode.invalidArgument,
      );
    }
  }

  bool _safe(String value) =>
      _safeId.hasMatch(value) &&
      !value.contains('..') &&
      !value.contains('/') &&
      !value.contains('\\');

  String _key(String ownerUid, String installationId) =>
      '$ownerUid|$installationId';

  /// One deadline covers queue wait, credentials, and HTTP.
  ///
  /// The returned future fails when that deadline passes, including while the
  /// operation is still queued. Expired work does not start after the queue
  /// moves. The queue slot itself is released when this operation finishes or
  /// skips, so a stalled credential cannot hold later work past this deadline.
  Future<T> _exclusive<T>(Future<T> Function(DateTime deadline) action) {
    final deadline = DateTime.now().add(timeout);
    final previous = _queue;
    final gate = Completer<void>();
    _queue = gate.future;
    final result = Completer<T>();
    var opened = false;
    final timer = Timer(timeout, () {
      if (opened || result.isCompleted) {
        return;
      }
      result.completeError(
        const PushRegistrationFailure(PushRegistrationFailureCode.timeout),
      );
    });
    unawaited(() async {
      try {
        await previous;
        // A few milliseconds is not enough to acquire credentials and talk
        // to the bridge. Skip instead of starting work that is already late.
        if (result.isCompleted ||
            deadline.difference(DateTime.now()) <
                const Duration(milliseconds: 15)) {
          if (!result.isCompleted) {
            result.completeError(
              const PushRegistrationFailure(
                PushRegistrationFailureCode.timeout,
              ),
            );
          }
          return;
        }
        opened = true;
        timer.cancel();
        try {
          final value = await action(deadline);
          if (!result.isCompleted) {
            result.complete(value);
          }
        } catch (error, stack) {
          if (!result.isCompleted) {
            result.completeError(error, stack);
          }
        }
      } catch (error, stack) {
        if (!result.isCompleted) {
          result.completeError(error, stack);
        }
      } finally {
        timer.cancel();
        if (!gate.isCompleted) {
          gate.complete();
        }
      }
    }());
    return result.future;
  }
}
