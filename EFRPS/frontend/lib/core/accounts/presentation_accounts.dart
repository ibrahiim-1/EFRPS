import 'dart:async';
import 'dart:convert';

import '../auth/auth_models.dart';
import '../push/push_bridge_transport.dart';
import '../push/push_registration_credentials.dart';
import 'account_profile_models.dart';
import 'account_profile_observation.dart';
import 'account_profile_schema.dart';
import 'account_profile_service.dart';

class PresentationAccounts extends AccountProfileService {
  PresentationAccounts(this._credentials, this._transport);

  final PushRegistrationCredentialProvider _credentials;
  final PushBridgeTransport _transport;
  static final _url = Uri.parse('http://127.0.0.1:18275/v1/demo-accounts');
  static const _timeout = Duration(seconds: 12);
  static const _maxResponseBytes = 65536;
  Completer<void>? _profileUpdated;
  int _profileRevision = 0;

  Future<Map<String, dynamic>> request(
    Map<String, Object?> body, {
    required String uid,
  }) async {
    PushAccountCredential? credential;
    var abandoned = false;
    try {
      final pending = _credentials.credentialFor(uid);
      pending.then<void>((value) {
        if (abandoned) value?.release();
      }, onError: (Object _, StackTrace _) {});
      credential = await pending.timeout(_timeout);
      final token = await credential?.bearerToken().timeout(_timeout);
      if (_credentials.currentUid != uid ||
          credential?.uid != uid ||
          token == null ||
          token.isEmpty ||
          token.length > 8192 ||
          RegExp(r'[\s\x00]').hasMatch(token)) {
        throw const PresentationAccountFailure(401);
      }
      final reply = await _transport
          .send(
            PushBridgeRequest(
              url: _url,
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $token',
              },
              body: utf8.encode(jsonEncode(body)),
              timeout: _timeout,
              maxResponseBytes: _maxResponseBytes,
            ),
          )
          .timeout(_timeout);
      if (reply.redirected ||
          reply.bodyBytes.length > _maxResponseBytes ||
          _credentials.currentUid != uid) {
        throw const PresentationAccountFailure(403);
      }
      if (reply.statusCode != 200) {
        throw PresentationAccountFailure(reply.statusCode);
      }
      final data = jsonDecode(utf8.decode(reply.bodyBytes));
      if (data is! Map<String, dynamic> ||
          data['schemaVersion'] is! int ||
          data['schemaVersion'] != 1 ||
          data['projectId'] != 'efrps-development-35b58' ||
          data['ownerUid'] != uid ||
          data['result'] is! Map<String, dynamic>) {
        throw const PresentationAccountFailure(503);
      }
      return data['result'] as Map<String, dynamic>;
    } finally {
      abandoned = true;
      credential?.release();
    }
  }

  @override
  Future<AccountProfile?> fetchOwnProfile({
    required AuthenticatedIdentity identity,
  }) async {
    final result = await request({'action': 'profile'}, uid: identity.uid);
    final data = result['profile'];
    if (data == null && result.containsKey('profile')) return null;
    final profile = parseProfile(data);
    if (profile.uid != identity.uid) {
      throw const PresentationAccountFailure(403);
    }
    return profile;
  }

  static AccountProfile parseProfile(Object? data) {
    if (data is! Map<String, dynamic> ||
        data['uid'] is! String ||
        data['displayName'] is! String) {
      throw const PresentationAccountFailure(503);
    }
    final role = AccountRole.tryParse(data['role']);
    final status = AccountStatus.tryParse(data['status']);
    if (role == null || status == null) {
      throw const PresentationAccountFailure(503);
    }
    return AccountProfile(
      uid: data['uid'] as String,
      displayName: data['displayName'] as String,
      email: data['email'] as String? ?? '',
      role: role,
      status: status,
    );
  }

  @override
  Stream<AccountProfileObservation> watchOwnProfileObservations({
    required AuthenticatedIdentity identity,
  }) async* {
    while (_credentials.currentUid == identity.uid) {
      final revision = _profileRevision;
      try {
        final profile = await fetchOwnProfile(identity: identity);
        yield profile == null
            ? const AccountProfileObservation.missing(
                isFromCache: false,
                hasPendingWrites: false,
              )
            : AccountProfileObservation.present(
                profile: profile,
                isFromCache: false,
                hasPendingWrites: false,
              );
      } catch (error, stack) {
        yield* Stream<AccountProfileObservation>.error(error, stack);
      }
      if (revision == _profileRevision) {
        final updated = _profileUpdated ??= Completer<void>();
        try {
          await updated.future.timeout(const Duration(seconds: 15));
        } on TimeoutException {
          // Periodically verify that the profile is still active.
        }
      }
    }
  }

  @override
  Stream<AccountProfile?> watchOwnProfile({
    required AuthenticatedIdentity identity,
  }) => mapOwnProfileObservations(
    watchOwnProfileObservations(identity: identity),
  );

  @override
  Future<AccountProfile> createInitialProfile({
    required AuthenticatedIdentity identity,
    required String displayName,
    required AccountRole role,
  }) async => parseProfile(
    (await request({
      'action': 'enroll',
      'role': role.wireValue,
      'displayName': displayName,
    }, uid: identity.uid))['profile'],
  );

  @override
  Future<AccountProfile> updateDisplayName({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) async {
    final result = await request({
      'action': 'update_display_name',
      'displayName': displayName,
    }, uid: identity.uid);
    final profile = parseProfile(result['profile']);
    if (profile.uid != identity.uid ||
        profile.status != AccountStatus.active ||
        (profile.role != AccountRole.patient &&
            profile.role != AccountRole.caretaker) ||
        profile.displayName != displayName.trim()) {
      throw const PresentationAccountFailure(403);
    }
    _profileRevision++;
    _profileUpdated?.complete();
    _profileUpdated = null;
    return profile;
  }
}

class PresentationAccountFailure implements Exception {
  const PresentationAccountFailure(this.status);
  final int status;
}
