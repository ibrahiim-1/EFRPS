import 'dart:async';

import 'package:flutter/foundation.dart';

import 'push_registration_credentials.dart';
import 'token_fingerprint.dart';

/// FCM data `type` for a proof-of-receipt enrollment challenge.
///
/// This is not a clinical alert and it is not navigation.
const String kEnrollmentChallengeMessageType = 'efrps_enrollment_challenge';

/// Wire statuses from the registration-confirmation handler.
const String kEnrollmentStatusPending = 'pending';
const String kEnrollmentStatusDeliveryUncertain = 'delivery_uncertain';
const String kEnrollmentStatusDeliveryRejected = 'delivery_rejected';
const String kEnrollmentStatusConfirmed = 'confirmed';
const String kEnrollmentStatusExhausted = 'exhausted';
const String kEnrollmentStatusExpired = 'expired';

final RegExp _safeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$');
final RegExp _sha256Hex = RegExp(r'^[a-f0-9]{64}$');
final RegExp _proof = RegExp(r'^[A-Za-z0-9_-]{16,128}$');

const Set<String> _challengeKeys = <String>{
  'type',
  'projectId',
  'androidAppId',
  'ownerUid',
  'installationId',
  'enrollmentRequestId',
  'tokenFingerprint',
  'proof',
};

/// Server rejection for begin, status, confirm, or deactivate.
///
/// [code] is the handler's public error code. The message does not carry a
/// device token, challenge proof, or ID token.
class EnrollmentBackendException implements Exception {
  const EnrollmentBackendException(this.code, {this.statusCode = 400});

  final String code;
  final int statusCode;

  @override
  String toString() => 'EnrollmentBackendException($statusCode, $code)';
}

/// Public challenge view. It is not a device registration.
///
/// Field names match `_public_challenge`. There is no secret and no raw token.
@immutable
class EnrollmentChallengeView {
  const EnrollmentChallengeView({
    required this.enrollmentRequestId,
    required this.status,
    required this.projectId,
    required this.androidAppId,
    required this.ownerUid,
    required this.installationId,
    required this.tokenFingerprint,
    required this.challengeDigest,
    required this.expiresAt,
    required this.attemptCount,
    required this.deliveryAccepted,
    required this.policyName,
  });

  final String enrollmentRequestId;
  final String status;
  final String projectId;
  final String androidAppId;
  final String ownerUid;
  final String installationId;
  final String tokenFingerprint;
  final String challengeDigest;
  final DateTime expiresAt;
  final int attemptCount;
  final bool deliveryAccepted;
  final String policyName;

  @override
  String toString() =>
      'EnrollmentChallengeView(status: $status, '
      'enrollmentRequestId: $enrollmentRequestId, '
      'deliveryAccepted: $deliveryAccepted)';
}

/// Public registration returned only by a successful confirm.
///
/// Field names match `_public_registration`.
@immutable
class EnrollmentConfirmation {
  const EnrollmentConfirmation({
    required this.registrationDocId,
    required this.ownerUid,
    required this.projectId,
    required this.androidAppId,
    required this.installationId,
    required this.bindingGeneration,
    required this.active,
    required this.enrollmentRequestId,
    required this.duplicate,
  });

  final String registrationDocId;
  final String ownerUid;
  final String projectId;
  final String androidAppId;
  final String installationId;
  final int bindingGeneration;
  final bool active;
  final String enrollmentRequestId;
  final bool duplicate;

  @override
  String toString() =>
      'EnrollmentConfirmation(ownerUid: $ownerUid, '
      'bindingGeneration: $bindingGeneration, '
      'active: $active, duplicate: $duplicate, '
      'enrollmentRequestId: $enrollmentRequestId)';
}

/// Exact-generation deactivate result from the confirmation handler.
@immutable
class EnrollmentDeactivateResult {
  const EnrollmentDeactivateResult({
    required this.deactivated,
    required this.outcome,
    required this.bindingGeneration,
  });

  final bool deactivated;
  final String outcome;
  final int bindingGeneration;

  @override
  String toString() =>
      'EnrollmentDeactivateResult(deactivated: $deactivated, '
      'outcome: $outcome, bindingGeneration: $bindingGeneration)';
}

/// In-process begin / status / confirm / exact-generation deactivate.
///
/// Identity is the authenticated [PushAccountCredential]. A request-body
/// owner uid is not a separate argument; an HTTP adapter may copy [uid]
/// into the body so the handler can reject a mismatch. This interface does
/// not open a socket. [HttpProofOfReceiptEnrollmentBackend] is not a
/// production listener. The debug enrollment FCM demo is the only app
/// target that constructs it.
///
/// [begin] and [status] return a challenge view. [deliveryAccepted] on that
/// view is not a registration. Only [confirm] returns [EnrollmentConfirmation].
abstract class ProofOfReceiptEnrollmentBackend {
  Future<EnrollmentChallengeView> begin({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
  });

  Future<EnrollmentChallengeView> status({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String enrollmentRequestId,
  });

  Future<EnrollmentConfirmation> confirm({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
    required String proof,
  });

  Future<EnrollmentDeactivateResult> deactivate({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required int bindingGeneration,
  });
}

/// Parsed enrollment-challenge data message.
///
/// [proof] is omitted from [toString]. Callers must not log the instance's
/// proof field.
@immutable
class EnrollmentChallengeMessage {
  const EnrollmentChallengeMessage({
    required this.projectId,
    required this.androidAppId,
    required this.ownerUid,
    required this.installationId,
    required this.enrollmentRequestId,
    required this.tokenFingerprint,
    required this.proof,
  });

  final String projectId;
  final String androidAppId;
  final String ownerUid;
  final String installationId;
  final String enrollmentRequestId;
  final String tokenFingerprint;
  final String proof;

  @override
  String toString() =>
      'EnrollmentChallengeMessage(enrollmentRequestId: $enrollmentRequestId, '
      'ownerUid: $ownerUid, installationId: $installationId, '
      'tokenFingerprint: $tokenFingerprint, proof: omitted)';
}

/// Accepts one enrollment-challenge data map.
///
/// Returns null for clinical payloads, navigation keys, malformed ids, and
/// anything that is not [kEnrollmentChallengeMessageType]. Parsing does not
/// create an enrollment and does not choose a screen.
EnrollmentChallengeMessage? parseEnrollmentChallengeMessage(
  Map<String, dynamic> data,
) {
  if (data.containsKey('url') ||
      data.containsKey('route') ||
      data.containsKey('deepLink') ||
      data.containsKey('path')) {
    return null;
  }
  if (data.length != _challengeKeys.length) {
    return null;
  }
  for (final key in data.keys) {
    if (!_challengeKeys.contains(key)) {
      return null;
    }
  }
  if (data['type'] != kEnrollmentChallengeMessageType) {
    return null;
  }
  final projectId = _safe(data['projectId']);
  final androidAppId = _safe(data['androidAppId']);
  final ownerUid = _safe(data['ownerUid']);
  final installationId = _safe(data['installationId']);
  final enrollmentRequestId = _safe(data['enrollmentRequestId']);
  final fingerprint = data['tokenFingerprint'];
  final proof = data['proof'];
  if (projectId == null ||
      androidAppId == null ||
      ownerUid == null ||
      installationId == null ||
      enrollmentRequestId == null ||
      fingerprint is! String ||
      !_sha256Hex.hasMatch(fingerprint) ||
      proof is! String ||
      !_proof.hasMatch(proof)) {
    return null;
  }
  return EnrollmentChallengeMessage(
    projectId: projectId,
    androidAppId: androidAppId,
    ownerUid: ownerUid,
    installationId: installationId,
    enrollmentRequestId: enrollmentRequestId,
    tokenFingerprint: fingerprint,
    proof: proof,
  );
}

String? _safe(Object? raw) {
  if (raw is! String || !_safeId.hasMatch(raw)) {
    return null;
  }
  return raw;
}

bool enrollmentSafeId(String value) => _safeId.hasMatch(value);

/// One scripted exact-generation deactivate for the in-memory backend.
@visibleForTesting
class FakeDeactivateStep {
  FakeDeactivateStep({this.gate, this.error, this.result});

  final Completer<void>? gate;
  final EnrollmentBackendException? error;
  final EnrollmentDeactivateResult? result;
}

/// One confirmed registration the fake can replay.
///
/// The proof is kept only so a later confirm can require the same proof.
/// [toString] does not include it.
class _RememberedConfirmation {
  _RememberedConfirmation({
    required this.ownerUid,
    required this.projectId,
    required this.androidAppId,
    required this.installationId,
    required this.fingerprint,
    required this.enrollmentRequestId,
    required this.proof,
    required this.bindingGeneration,
    required this.registrationDocId,
  });

  final String ownerUid;
  final String projectId;
  final String androidAppId;
  final String installationId;
  final String fingerprint;
  final String enrollmentRequestId;
  final String proof;
  final int bindingGeneration;
  final String registrationDocId;
  bool active = true;

  @override
  String toString() =>
      'RememberedConfirmation(request: $enrollmentRequestId, '
      'generation: $bindingGeneration, active: $active)';
}

/// In-memory stand-in for the confirmation handler.
///
/// Records account uids, request ids, fingerprints, and generations.
/// [toString] does not print device tokens, proofs, or ID tokens. A confirmed
/// challenge can be replayed with the same proof after its expiry time, while
/// that binding is still active. An unconfirmed challenge past expiry is
/// `challenge_expired` and does not return a generation. Transport acceptance
/// is a challenge view, never a confirmation.
@visibleForTesting
class FakeProofOfReceiptEnrollmentBackend
    implements ProofOfReceiptEnrollmentBackend {
  FakeProofOfReceiptEnrollmentBackend({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  Completer<void>? beginGate;
  Completer<void>? confirmGate;
  Completer<void>? deactivateGate;
  void Function()? onBeginEntered;

  EnrollmentBackendException? beginError;
  EnrollmentBackendException? confirmError;
  EnrollmentBackendException? deactivateError;
  Object? confirmTransportError;
  bool confirmCommitted = false;
  EnrollmentConfirmation? confirmOverride;
  final List<FakeDeactivateStep> deactivateSteps = <FakeDeactivateStep>[];
  String beginStatus = kEnrollmentStatusPending;
  bool beginDeliveryAccepted = true;
  Duration beginLifetime = const Duration(seconds: 30);
  int confirmationBindingGeneration = 1;
  bool confirmationDuplicate = false;
  EnrollmentDeactivateResult? deactivateResult;

  /// When set, an unconfirmed confirm past [begin]'s expiry is rejected.
  /// A remembered confirmed binding still replays after that time.
  bool enforceConfirmExpiry = false;

  /// When false, [confirmTransportError] drops the response without recording
  /// a confirmed binding. The default records one, because a lost response
  /// may already have activated the registration.
  bool commitLostConfirmation = true;

  /// The confirm call reached the simulated server and then the client
  /// transport failed before that server operation finished. [completeDeferredConfirmation]
  /// performs the later activation. Status stays [beginStatus] until then.
  bool deferLostConfirmation = false;

  /// Set once confirm has passed local validation and reached server handling.
  bool serverConfirmEntered = false;

  _RememberedConfirmation? _deferred;

  /// Replay of a remembered confirmation returns `challenge_consumed`.
  bool bindingReplaced = false;

  DateTime? _challengeExpiresAt;
  _RememberedConfirmation? _remembered;

  int beginCalls = 0;
  int statusCalls = 0;
  int confirmCalls = 0;
  int deactivateCalls = 0;
  final List<String> beginCredentialUids = <String>[];
  final List<String> beginRequestIds = <String>[];
  final List<String> beginFingerprints = <String>[];
  final List<String> confirmCredentialUids = <String>[];
  final List<String> confirmRequestIds = <String>[];
  final List<String> deactivateCredentialUids = <String>[];
  final List<int> deactivateGenerations = <int>[];

  void releaseGates() {
    _complete(beginGate);
    _complete(confirmGate);
    _complete(deactivateGate);
  }

  void _complete(Completer<void>? gate) {
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  @override
  Future<EnrollmentChallengeView> begin({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
  }) async {
    beginCalls += 1;
    beginCredentialUids.add(credential.uid);
    beginRequestIds.add(enrollmentRequestId);
    final fingerprint = tokenFingerprint(registrationToken);
    beginFingerprints.add(fingerprint);
    final gate = beginGate;
    onBeginEntered?.call();
    final bearer = await credential.bearerToken();
    if (bearer == null || bearer.isEmpty) {
      throw const EnrollmentBackendException(
        'unauthenticated',
        statusCode: 401,
      );
    }
    if (gate != null) {
      await gate.future;
    }
    final error = beginError;
    if (error != null) {
      throw error;
    }
    final expiresAt = _clock().toUtc().add(beginLifetime);
    _challengeExpiresAt = expiresAt;
    return EnrollmentChallengeView(
      enrollmentRequestId: enrollmentRequestId,
      status: beginStatus,
      projectId: projectId,
      androidAppId: androidAppId,
      ownerUid: credential.uid,
      installationId: installationId,
      tokenFingerprint: fingerprint,
      challengeDigest: 'ab' * 32,
      expiresAt: expiresAt,
      attemptCount: 0,
      deliveryAccepted: beginDeliveryAccepted,
      policyName: 'test',
    );
  }

  @override
  Future<EnrollmentChallengeView> status({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String enrollmentRequestId,
  }) async {
    statusCalls += 1;
    final bearer = await credential.bearerToken();
    if (bearer == null || bearer.isEmpty) {
      throw const EnrollmentBackendException(
        'unauthenticated',
        statusCode: 401,
      );
    }
    final remembered = _remembered;
    final status =
        remembered != null &&
            remembered.enrollmentRequestId == enrollmentRequestId
        ? kEnrollmentStatusConfirmed
        : beginStatus;
    return EnrollmentChallengeView(
      enrollmentRequestId: enrollmentRequestId,
      status: status,
      projectId: projectId,
      androidAppId: androidAppId,
      ownerUid: credential.uid,
      installationId: installationId,
      tokenFingerprint: beginFingerprints.isEmpty
          ? 'cd' * 32
          : beginFingerprints.last,
      challengeDigest: 'ab' * 32,
      expiresAt: _clock().toUtc().add(beginLifetime),
      attemptCount: 0,
      deliveryAccepted: beginDeliveryAccepted,
      policyName: 'test',
    );
  }

  @override
  Future<EnrollmentConfirmation> confirm({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
    required String proof,
  }) async {
    confirmCalls += 1;
    confirmCredentialUids.add(credential.uid);
    confirmRequestIds.add(enrollmentRequestId);
    final gate = confirmGate;
    final bearer = await credential.bearerToken();
    if (bearer == null || bearer.isEmpty) {
      throw const EnrollmentBackendException(
        'unauthenticated',
        statusCode: 401,
      );
    }
    tokenFingerprint(registrationToken);
    if (!_proof.hasMatch(proof)) {
      throw const EnrollmentBackendException('invalid_proof', statusCode: 403);
    }
    if (gate != null) {
      await gate.future;
    }
    final remembered = _remembered;
    if (remembered != null &&
        remembered.enrollmentRequestId == enrollmentRequestId) {
      return _replay(
        remembered,
        credential: credential,
        installationId: installationId,
        registrationToken: registrationToken,
        proof: proof,
      );
    }
    if (_unconfirmedExpired()) {
      throw const EnrollmentBackendException(
        'challenge_expired',
        statusCode: 403,
      );
    }
    serverConfirmEntered = true;
    final transportError = confirmTransportError;
    if (transportError != null) {
      if (commitLostConfirmation) {
        _remember(
          credential: credential,
          projectId: projectId,
          androidAppId: androidAppId,
          installationId: installationId,
          registrationToken: registrationToken,
          enrollmentRequestId: enrollmentRequestId,
          proof: proof,
        );
      } else if (deferLostConfirmation) {
        _deferred = _RememberedConfirmation(
          ownerUid: credential.uid,
          projectId: projectId,
          androidAppId: androidAppId,
          installationId: installationId,
          fingerprint: tokenFingerprint(registrationToken),
          enrollmentRequestId: enrollmentRequestId,
          proof: proof,
          bindingGeneration: confirmationBindingGeneration,
          registrationDocId: 'reg_$confirmationBindingGeneration',
        );
      }
      throw transportError;
    }
    final error = confirmError;
    if (error != null) {
      throw error;
    }
    final override = confirmOverride;
    if (override != null) {
      confirmCommitted = true;
      return override;
    }
    _remember(
      credential: credential,
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      registrationToken: registrationToken,
      enrollmentRequestId: enrollmentRequestId,
      proof: proof,
    );
    return EnrollmentConfirmation(
      registrationDocId: 'reg_$confirmationBindingGeneration',
      ownerUid: credential.uid,
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      bindingGeneration: confirmationBindingGeneration,
      active: true,
      enrollmentRequestId: enrollmentRequestId,
      duplicate: confirmationDuplicate,
    );
  }

  /// Finishes a confirm that already reached the server after the client lost
  /// the response. Until this runs, status still reports the pre-commit view.
  void completeDeferredConfirmation() {
    final deferred = _deferred;
    if (deferred == null) {
      return;
    }
    _remembered = deferred;
    _deferred = null;
    confirmCommitted = true;
  }

  bool _unconfirmedExpired() {
    if (!enforceConfirmExpiry || _remembered != null) {
      return false;
    }
    final expiresAt = _challengeExpiresAt;
    if (expiresAt == null) {
      return false;
    }
    return !_clock().toUtc().isBefore(expiresAt);
  }

  void _remember({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required String registrationToken,
    required String enrollmentRequestId,
    required String proof,
  }) {
    confirmCommitted = true;
    _remembered = _RememberedConfirmation(
      ownerUid: credential.uid,
      projectId: projectId,
      androidAppId: androidAppId,
      installationId: installationId,
      fingerprint: tokenFingerprint(registrationToken),
      enrollmentRequestId: enrollmentRequestId,
      proof: proof,
      bindingGeneration: confirmationBindingGeneration,
      registrationDocId: 'reg_$confirmationBindingGeneration',
    );
  }

  EnrollmentConfirmation _replay(
    _RememberedConfirmation remembered, {
    required PushAccountCredential credential,
    required String installationId,
    required String registrationToken,
    required String proof,
  }) {
    if (proof != remembered.proof) {
      throw const EnrollmentBackendException('invalid_proof', statusCode: 403);
    }
    final fingerprint = tokenFingerprint(registrationToken);
    if (!remembered.active ||
        bindingReplaced ||
        remembered.ownerUid != credential.uid ||
        remembered.installationId != installationId ||
        remembered.fingerprint != fingerprint) {
      throw const EnrollmentBackendException(
        'challenge_consumed',
        statusCode: 409,
      );
    }
    final transportError = confirmTransportError;
    if (transportError != null) {
      throw transportError;
    }
    final override = confirmOverride;
    if (override != null) {
      return override;
    }
    confirmCommitted = true;
    return EnrollmentConfirmation(
      registrationDocId: remembered.registrationDocId,
      ownerUid: remembered.ownerUid,
      projectId: remembered.projectId,
      androidAppId: remembered.androidAppId,
      installationId: remembered.installationId,
      bindingGeneration: remembered.bindingGeneration,
      active: true,
      enrollmentRequestId: remembered.enrollmentRequestId,
      duplicate: true,
    );
  }

  @override
  Future<EnrollmentDeactivateResult> deactivate({
    required PushAccountCredential credential,
    required String projectId,
    required String androidAppId,
    required String installationId,
    required int bindingGeneration,
  }) async {
    deactivateCalls += 1;
    deactivateCredentialUids.add(credential.uid);
    deactivateGenerations.add(bindingGeneration);
    final step = deactivateSteps.isNotEmpty ? deactivateSteps.removeAt(0) : null;
    final gate = step?.gate ?? deactivateGate;
    final bearer = await credential.bearerToken();
    if (bearer == null || bearer.isEmpty) {
      throw const EnrollmentBackendException(
        'unauthenticated',
        statusCode: 401,
      );
    }
    if (gate != null) {
      await gate.future;
    }
    final error = step?.error ?? deactivateError;
    if (error != null) {
      throw error;
    }
    final result =
        step?.result ??
        deactivateResult ??
        EnrollmentDeactivateResult(
          deactivated: true,
          outcome: 'deactivated',
          bindingGeneration: bindingGeneration,
        );
    if ((result.deactivated || result.outcome == 'already_inactive') &&
        _remembered != null &&
        _remembered!.bindingGeneration == bindingGeneration &&
        _remembered!.installationId == installationId) {
      _remembered!.active = false;
    }
    return result;
  }

  @override
  String toString() =>
      'FakeProofOfReceiptEnrollmentBackend(begin: $beginCalls, '
      'status: $statusCalls, confirm: $confirmCalls, '
      'deactivate: $deactivateCalls)';
}
