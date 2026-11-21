import 'package:flutter/foundation.dart';

import '../auth/auth_models.dart';
import 'account_profile_models.dart';

/// Coordinated account session for authentication + account-profile readiness.
///
/// [AccountSessionReady] is account context only. It does not authorize
/// resource access, hospital membership, or dashboard routing.
@immutable
sealed class AccountSessionState {
  const AccountSessionState();
}

/// Waiting for [AuthSessionController] to leave its initial loading state.
final class AccountSessionWaitingForAuth extends AccountSessionState {
  const AccountSessionWaitingForAuth();
}

/// No authenticated user.
final class AccountSessionSignedOut extends AccountSessionState {
  const AccountSessionSignedOut();
}

/// Authenticated, but the account profile is not yet server-confirmed.
///
/// Includes cache-only hits, pending writes, and in-flight observation.
final class AccountSessionProfileUnverified extends AccountSessionState {
  const AccountSessionProfileUnverified(this.identity);

  final AuthenticatedIdentity identity;
}

/// Server-confirmed absence of `users/{uid}` for the signed-in account.
///
/// Does not create a profile automatically.
final class AccountSessionMissingProfile extends AccountSessionState {
  const AccountSessionMissingProfile(this.identity);

  final AuthenticatedIdentity identity;
}

/// Authenticated identity with a matching valid active server-confirmed profile.
final class AccountSessionReady extends AccountSessionState {
  const AccountSessionReady({required this.identity, required this.profile});

  final AuthenticatedIdentity identity;
  final AccountProfile profile;

  // Confirming the same profile again leaves the existing role session ready.
  @override
  bool operator ==(Object other) =>
      other is AccountSessionReady &&
      other.identity == identity &&
      other.profile == profile;

  @override
  int get hashCode => Object.hash(identity, profile);
}

/// Server-confirmed profile cannot be used (malformed, wrong owner, inactive).
final class AccountSessionBlocked extends AccountSessionState {
  const AccountSessionBlocked({required this.identity, required this.cause});

  final AuthenticatedIdentity identity;
  final Object cause;
}

/// Authentication failure or profile observation stream failure.
final class AccountSessionFailure extends AccountSessionState {
  const AccountSessionFailure({required this.error, this.identity});

  final Object error;
  final AuthenticatedIdentity? identity;
}
