import 'package:flutter/foundation.dart';

final RegExp _safeDocId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$');
final RegExp _sha256Hex = RegExp(r'^[a-f0-9]{64}$');

/// Strict, minimal notification data payload (opaque navigation identifiers).
@immutable
class EmergencyAlertPushPayload {
  const EmergencyAlertPushPayload({
    required this.pushDispatchId,
    required this.linkId,
    required this.fallDocumentId,
  });

  final String pushDispatchId;
  final String linkId;
  final String fallDocumentId;

  String get dedupeKey => '$pushDispatchId|$linkId|$fallDocumentId';
}

/// Parses FCM data maps. Rejects malformed IDs and arbitrary URLs/routes.
EmergencyAlertPushPayload? parseEmergencyAlertPushPayload(
  Map<String, dynamic> data,
) {
  if (data.containsKey('url') ||
      data.containsKey('route') ||
      data.containsKey('deepLink') ||
      data.containsKey('path')) {
    return null;
  }
  final pushDispatchId = _requireSafeId(data['pushDispatchId']);
  final linkId = _requireSafeId(data['linkId']);
  final fallDocumentId = _requireSafeId(data['fallDocumentId']);
  if (pushDispatchId == null || linkId == null || fallDocumentId == null) {
    return null;
  }
  // Dispatch ids are hashed (64 hex) in Slice A; also allow safe doc ids for tests.
  if (!_sha256Hex.hasMatch(pushDispatchId) &&
      !_safeDocId.hasMatch(pushDispatchId)) {
    return null;
  }
  return EmergencyAlertPushPayload(
    pushDispatchId: pushDispatchId,
    linkId: linkId,
    fallDocumentId: fallDocumentId,
  );
}

String? _requireSafeId(Object? raw) {
  if (raw is! String) {
    return null;
  }
  final value = raw.trim();
  if (value.isEmpty) {
    return null;
  }
  if (value.contains('/') ||
      value.contains('\\') ||
      value.contains('..') ||
      value.contains(':') ||
      value.contains('?') ||
      value.contains('#')) {
    return null;
  }
  if (!_safeDocId.hasMatch(value) && !_sha256Hex.hasMatch(value)) {
    return null;
  }
  return value;
}
