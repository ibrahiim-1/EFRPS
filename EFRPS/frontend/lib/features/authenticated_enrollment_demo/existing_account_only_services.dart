import '../../core/accounts/account_profile_models.dart';
import '../../core/accounts/account_profile_observation.dart';
import '../../core/accounts/account_profile_schema.dart';
import '../../core/accounts/account_profile_service.dart';
import '../../core/auth/auth_models.dart';
import '../../core/auth/auth_service.dart';

/// Real sign-in and optional reset without account creation.
class ExistingAccountOnlyAuthService implements AuthService {
  ExistingAccountOnlyAuthService(
    this._delegate, {
    this.allowPasswordReset = false,
  });
  final AuthService _delegate;
  final bool allowPasswordReset;

  @override
  Stream<AuthenticatedIdentity?> authStateChanges() =>
      _delegate.authStateChanges();
  @override
  AuthenticatedIdentity? get currentIdentity => _delegate.currentIdentity;
  @override
  Future<AuthenticatedIdentity> signIn({
    required String email,
    required String password,
  }) => _delegate.signIn(email: email, password: password);
  @override
  Future<void> signOut() => _delegate.signOut();
  @override
  Future<AuthenticatedIdentity> createAccount({
    required String email,
    required String password,
  }) async {
    throw const AuthException(
      AuthFailureCode.configuration,
      'Use an existing account for this enrollment test.',
    );
  }

  @override
  Future<void> requestPasswordReset({required String email}) async {
    if (allowPasswordReset) {
      return _delegate.requestPasswordReset(email: email);
    }
    throw const AuthException(
      AuthFailureCode.configuration,
      'Password reset is unavailable in this enrollment test.',
    );
  }
}

/// Keeps verified profile observations and permits only explicitly enabled edits.
class ReadOnlyEnrollmentProfileService implements AccountProfileService {
  ReadOnlyEnrollmentProfileService(
    this._delegate, {
    this.allowDisplayNameUpdates = false,
  });
  final AccountProfileService _delegate;
  final bool allowDisplayNameUpdates;

  @override
  Future<AccountProfile?> fetchOwnProfile({
    required AuthenticatedIdentity identity,
  }) => _delegate.fetchOwnProfile(identity: identity);
  @override
  Stream<AccountProfileObservation> watchOwnProfileObservations({
    required AuthenticatedIdentity identity,
  }) => _delegate.watchOwnProfileObservations(identity: identity);
  @override
  Stream<AccountProfile?> watchOwnProfile({
    required AuthenticatedIdentity identity,
  }) => _delegate.watchOwnProfile(identity: identity);
  @override
  Future<AccountProfile> createInitialProfile({
    required AuthenticatedIdentity identity,
    required String displayName,
    required AccountRole role,
  }) async {
    throw const AccountProfileException(
      AccountProfileFailureCode.permissionDenied,
      'Profile creation is unavailable in this enrollment test.',
    );
  }

  @override
  Future<AccountProfile> updateDisplayName({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) async {
    if (allowDisplayNameUpdates) {
      return _delegate.updateDisplayName(
        identity: identity,
        displayName: displayName,
      );
    }
    throw const AccountProfileException(
      AccountProfileFailureCode.permissionDenied,
      'Profile editing is unavailable in this enrollment test.',
    );
  }
}
