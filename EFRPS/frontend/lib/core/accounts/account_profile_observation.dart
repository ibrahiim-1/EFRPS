import 'package:flutter/foundation.dart';

import 'account_profile_models.dart';

/// Firestore-agnostic profile observation for account-session coordination.
///
/// Carries document presence, parsed profile (when valid), and freshness
/// signals without exposing Firebase SDK snapshot types.
@immutable
class AccountProfileObservation {
  const AccountProfileObservation._({
    required this.exists,
    required this.isFromCache,
    required this.hasPendingWrites,
    this.profile,
    this.parseError,
  });

  /// Document is absent in this snapshot.
  const AccountProfileObservation.missing({
    required bool isFromCache,
    required bool hasPendingWrites,
  }) : this._(
         exists: false,
         isFromCache: isFromCache,
         hasPendingWrites: hasPendingWrites,
       );

  /// Document exists and parsed into a valid [AccountProfile].
  const AccountProfileObservation.present({
    required AccountProfile profile,
    required bool isFromCache,
    required bool hasPendingWrites,
  }) : this._(
         exists: true,
         profile: profile,
         isFromCache: isFromCache,
         hasPendingWrites: hasPendingWrites,
       );

  /// Document exists but could not be parsed safely.
  const AccountProfileObservation.malformed({
    required Object parseError,
    required bool isFromCache,
    required bool hasPendingWrites,
  }) : this._(
         exists: true,
         parseError: parseError,
         isFromCache: isFromCache,
         hasPendingWrites: hasPendingWrites,
       );

  /// Whether a `users/{uid}` document is present in this snapshot.
  final bool exists;

  /// Parsed profile when [exists] and parsing succeeded.
  final AccountProfile? profile;

  /// Parse/mapping failure when [exists] but the document is unusable.
  final Object? parseError;

  /// `true` when the snapshot was served from the local cache.
  final bool isFromCache;

  /// `true` when local writes have not been acknowledged by the server.
  final bool hasPendingWrites;

  /// Server-confirmed snapshot with no outstanding local writes.
  ///
  /// Role-entry [Ready] requires this freshness. Cache-only or pending
  /// observations remain unverified. A cache miss is not proof the server
  /// document is missing.
  bool get isServerConfirmed => !isFromCache && !hasPendingWrites;
}
