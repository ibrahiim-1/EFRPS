import 'package:firebase_auth/firebase_auth.dart';

/// Account-bound ID token held only in memory.
///
/// [bearerToken] must return a token for [uid] or null. It must not return
/// another account's token. [release] drops the retained secret.
abstract class PushAccountCredential {
  String get uid;

  Future<String?> bearerToken();

  void release();
}

/// Supplies a credential for one uid. No global Auth fallback.
abstract class PushRegistrationCredentialProvider {
  String? get currentUid;

  /// Token for [uid] only. Null when that account cannot supply one.
  ///
  /// Implementations recheck identity after the asynchronous token read and
  /// return null if the session uid changed.
  Future<PushAccountCredential?> credentialFor(String uid);
}

/// Narrow session view so tests do not need the Firebase Auth SDK.
abstract class PushAuthSession {
  PushAuthUser? get currentUser;
}

abstract class PushAuthUser {
  String get uid;

  Future<String?> idToken();
}

/// Firebase Auth session for an explicitly supplied [FirebaseAuth].
///
/// Does not call [FirebaseAuth.instance] or any production app default.
class FirebaseAuthPushSession implements PushAuthSession {
  FirebaseAuthPushSession(this._auth);

  final FirebaseAuth _auth;

  @override
  PushAuthUser? get currentUser {
    final user = _auth.currentUser;
    if (user == null) {
      return null;
    }
    return _FirebaseAuthPushUser(user);
  }
}

class _FirebaseAuthPushUser implements PushAuthUser {
  _FirebaseAuthPushUser(this._user);

  final User _user;

  @override
  String get uid => _user.uid;

  @override
  Future<String?> idToken() => _user.getIdToken();
}

/// Issues an in-memory credential from a [PushAuthSession].
///
/// The token string is copied only after the session uid still matches.
/// Later cleanup uses that retained credential, not whatever account is
/// current at deactivate time.
class SessionPushCredentialProvider
    implements PushRegistrationCredentialProvider {
  SessionPushCredentialProvider(this._session);

  final PushAuthSession _session;

  @override
  String? get currentUid => _session.currentUser?.uid;

  @override
  Future<PushAccountCredential?> credentialFor(String uid) async {
    final before = _session.currentUser;
    if (before == null || before.uid != uid) {
      return null;
    }
    final token = await before.idToken();
    final after = _session.currentUser;
    if (after == null ||
        after.uid != uid ||
        token == null ||
        token.isEmpty ||
        _tokenUnsafe(token)) {
      return null;
    }
    return _RetainedPushCredential(uid: uid, token: token);
  }
}

bool _tokenUnsafe(String token) =>
    token.contains(' ') ||
    token.contains('\r') ||
    token.contains('\n') ||
    token.contains('\x00');

class _RetainedPushCredential implements PushAccountCredential {
  _RetainedPushCredential({required this.uid, required String token})
    : _token = token;

  @override
  final String uid;

  String? _token;

  @override
  Future<String?> bearerToken() async {
    final token = _token;
    if (token == null || token.isEmpty || _tokenUnsafe(token)) {
      return null;
    }
    return token;
  }

  @override
  void release() {
    _token = null;
  }
}

/// Credential provider bound to one explicit Auth instance.
PushRegistrationCredentialProvider credentialsFromFirebaseAuth(
  FirebaseAuth auth,
) {
  return SessionPushCredentialProvider(FirebaseAuthPushSession(auth));
}
