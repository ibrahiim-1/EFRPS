import 'dart:async';

import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/accounts/account_profile_observation.dart';
import 'package:efrps_mobile/core/accounts/account_profile_parsing.dart';
import 'package:efrps_mobile/core/accounts/account_profile_schema.dart';
import 'package:efrps_mobile/core/accounts/account_profile_service.dart';
import 'package:efrps_mobile/core/auth/auth_models.dart';

class FakeAccountProfileService implements AccountProfileService {
  final Map<String, AccountProfile> profiles = {};
  int createInitialProfileCount = 0;
  int updateDisplayNameCount = 0;
  bool failNextCreate = false;
  Object? failNextCreateWith;
  bool failNextUpdate = false;
  Object? failNextUpdateWith;
  bool pendingWriteOnUpdate = false;
  Duration? updateDelay;
  String? lastUpdatedDisplayName;
  String? lastUpdatedUid;
  final _controllers = <String, StreamController<AccountProfileObservation>>{};

  @override
  Future<AccountProfile?> fetchOwnProfile({
    required AuthenticatedIdentity identity,
  }) async {
    return profiles[identity.uid];
  }

  @override
  Stream<AccountProfileObservation> watchOwnProfileObservations({
    required AuthenticatedIdentity identity,
  }) {
    final controller = _controllers.putIfAbsent(
      identity.uid,
      () => StreamController<AccountProfileObservation>.broadcast(),
    );
    scheduleMicrotask(
      () =>
          controller.add(_observationFor(identity.uid, serverConfirmed: true)),
    );
    return controller.stream;
  }

  @override
  Stream<AccountProfile?> watchOwnProfile({
    required AuthenticatedIdentity identity,
  }) {
    return mapOwnProfileObservations(
      watchOwnProfileObservations(identity: identity),
    );
  }

  void emitObservation(String uid, AccountProfileObservation observation) {
    final controller = _controllers.putIfAbsent(
      uid,
      () => StreamController<AccountProfileObservation>.broadcast(),
    );
    controller.add(observation);
  }

  void emitError(String uid, Object error) {
    final controller = _controllers.putIfAbsent(
      uid,
      () => StreamController<AccountProfileObservation>.broadcast(),
    );
    controller.addError(error);
  }

  AccountProfileObservation _observationFor(
    String uid, {
    required bool serverConfirmed,
  }) {
    final profile = profiles[uid];
    if (profile == null) {
      return AccountProfileObservation.missing(
        isFromCache: !serverConfirmed,
        hasPendingWrites: false,
      );
    }
    return AccountProfileObservation.present(
      profile: profile,
      isFromCache: !serverConfirmed,
      hasPendingWrites: false,
    );
  }

  @override
  Future<AccountProfile> createInitialProfile({
    required AuthenticatedIdentity identity,
    required String displayName,
    required AccountRole role,
  }) async {
    createInitialProfileCount += 1;
    if (failNextCreate) {
      failNextCreate = false;
      throw failNextCreateWith ??
          const AccountProfileException(
            AccountProfileFailureCode.networkFailure,
            'Profile create failed.',
          );
    }
    final prepared = prepareDisplayName(displayName);
    final email = identity.email?.trim() ?? '';
    if (prepared.isEmpty || email.isEmpty) {
      throw const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Display name and email are required.',
      );
    }
    if (!AccountRole.clientProvisionable.contains(role)) {
      throw const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Only Patient or Caretaker profiles can be created by the client.',
      );
    }

    final existing = profiles[identity.uid];
    if (existing != null) {
      if (matchesInitialProfileCreate(
        existing: existing,
        displayName: prepared,
        email: email,
        role: role,
      )) {
        return existing;
      }
      throw const AccountProfileException(
        AccountProfileFailureCode.conflictingProfile,
        'An account profile already exists with different details.',
      );
    }

    final now = DateTime.utc(2026, 9, 26, 1, 0);
    final created = AccountProfile(
      uid: identity.uid,
      displayName: prepared,
      email: email,
      role: role,
      status: AccountStatus.active,
      createdAt: now,
      updatedAt: now,
    );
    profiles[identity.uid] = created;
    emitObservation(
      identity.uid,
      AccountProfileObservation.present(
        profile: created,
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    return created;
  }

  @override
  Future<AccountProfile> updateDisplayName({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) async {
    updateDisplayNameCount += 1;
    lastUpdatedUid = identity.uid;
    final prepared = prepareDisplayName(displayName);
    lastUpdatedDisplayName = prepared;
    final delay = updateDelay;
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    if (failNextUpdateWith != null) {
      final error = failNextUpdateWith!;
      failNextUpdateWith = null;
      throw error;
    }
    if (failNextUpdate) {
      failNextUpdate = false;
      throw const AccountProfileException(
        AccountProfileFailureCode.permissionDenied,
        'Missing or insufficient permissions.',
      );
    }
    if (prepared.isEmpty) {
      throw const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Display name is required.',
      );
    }
    final existing = profiles[identity.uid];
    if (existing == null) {
      throw const AccountProfileException(
        AccountProfileFailureCode.missingProfile,
        'Account profile does not exist.',
      );
    }
    final updated = AccountProfile(
      uid: existing.uid,
      displayName: prepared,
      email: existing.email,
      role: existing.role,
      status: existing.status,
      createdAt: existing.createdAt,
      updatedAt: DateTime.utc(2026, 9, 26, 2, 0),
    );
    profiles[identity.uid] = updated;

    if (pendingWriteOnUpdate) {
      emitObservation(
        identity.uid,
        AccountProfileObservation.present(
          profile: updated,
          isFromCache: true,
          hasPendingWrites: true,
        ),
      );
      scheduleMicrotask(() {
        emitObservation(
          identity.uid,
          AccountProfileObservation.present(
            profile: updated,
            isFromCache: false,
            hasPendingWrites: false,
          ),
        );
      });
    } else {
      emitObservation(
        identity.uid,
        AccountProfileObservation.present(
          profile: updated,
          isFromCache: false,
          hasPendingWrites: false,
        ),
      );
    }
    return updated;
  }

  Future<void> dispose() async {
    for (final controller in _controllers.values) {
      await controller.close();
    }
  }
}
