import 'package:flutter/foundation.dart';

import '../profile/patient_profile_models.dart';

/// Firestore-agnostic observation of a patient's emergency-contact collection.
///
/// Carries parsed contacts (when valid) and cache/pending freshness without
/// exposing Firebase SDK snapshot types. A cache-only empty list is **not**
/// proof the server has no contacts. Pending writes are not confirmed saves.
@immutable
class EmergencyContactListObservation {
  const EmergencyContactListObservation({
    required this.contacts,
    required this.isFromCache,
    required this.hasPendingWrites,
    this.parseError,
  });

  /// Successfully parsed contacts from this snapshot (immutable).
  final List<EmergencyContact> contacts;

  /// Set when one or more documents could not be parsed.
  ///
  /// Present on confirmed snapshots that contain unusable documents. Pending
  /// snapshots may omit timestamps without setting this error.
  final Object? parseError;

  /// `true` when the snapshot was served from the local cache.
  final bool isFromCache;

  /// `true` when local writes have not been acknowledged by the server.
  final bool hasPendingWrites;

  /// Server-confirmed snapshot with no outstanding local writes.
  bool get isServerConfirmed => !isFromCache && !hasPendingWrites;

  /// Whether this observation may be treated as a confirmed empty listing.
  bool get isConfirmedEmpty =>
      isServerConfirmed && contacts.isEmpty && parseError == null;
}
