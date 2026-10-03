import 'package:cloud_firestore/cloud_firestore.dart';

import '../auth/auth_models.dart';
import '../links/caretaker_directory_schema.dart';
import 'account_profile_models.dart';
import 'account_profile_observation.dart';
import 'account_profile_parsing.dart';
import 'account_profile_schema.dart';
import 'account_profile_service.dart';

/// Firestore-backed [AccountProfileService] for `users/{uid}`.
///
/// Client provisioning is limited to Patient/Caretaker + active status.
/// Admin/Hospital documents may be read by their owner when present, but
/// privilege changes are not performed here.
class FirestoreAccountProfileService implements AccountProfileService {
  FirestoreAccountProfileService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _users =>
      _firestore.collection('users');

  @override
  Future<AccountProfile?> fetchOwnProfile({
    required AuthenticatedIdentity identity,
  }) async {
    try {
      final snapshot = await _users.doc(identity.uid).get();
      if (!snapshot.exists || snapshot.data() == null) {
        return null;
      }
      return parseAccountProfileDocument(
        uid: identity.uid,
        data: snapshot.data()!,
      );
    } catch (error) {
      throw mapFirestoreAccountError(error);
    }
  }

  @override
  Stream<AccountProfileObservation> watchOwnProfileObservations({
    required AuthenticatedIdentity identity,
  }) {
    return _users
        .doc(identity.uid)
        .snapshots(includeMetadataChanges: true)
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          if (!snapshot.exists || snapshot.data() == null) {
            return AccountProfileObservation.missing(
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          }
          try {
            final profile = parseAccountProfileDocument(
              uid: identity.uid,
              data: snapshot.data()!,
            );
            return AccountProfileObservation.present(
              profile: profile,
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          } catch (error) {
            return AccountProfileObservation.malformed(
              parseError: mapFirestoreAccountError(error),
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          }
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestoreAccountError(error);
        });
  }

  @override
  Stream<AccountProfile?> watchOwnProfile({
    required AuthenticatedIdentity identity,
  }) {
    return mapOwnProfileObservations(
      watchOwnProfileObservations(identity: identity),
    );
  }

  @override
  Future<AccountProfile> createInitialProfile({
    required AuthenticatedIdentity identity,
    required String displayName,
    required AccountRole role,
  }) async {
    final preparedName = prepareDisplayName(displayName);
    final email = identity.email?.trim() ?? '';
    _validateCreateInput(
      identity: identity,
      displayName: preparedName,
      email: email,
      role: role,
    );

    final ref = _users.doc(identity.uid);

    try {
      final existingOrNull = await _firestore.runTransaction((
        transaction,
      ) async {
        final snapshot = await transaction.get(ref);
        if (snapshot.exists && snapshot.data() != null) {
          final existing = parseAccountProfileDocument(
            uid: identity.uid,
            data: snapshot.data()!,
          );
          if (matchesInitialProfileCreate(
            existing: existing,
            displayName: preparedName,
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

        transaction.set(ref, {
          AccountProfileFields.displayName: preparedName,
          AccountProfileFields.email: email,
          AccountProfileFields.role: role.wireValue,
          AccountProfileFields.status: AccountStatus.active.wireValue,
          AccountProfileFields.createdAt: FieldValue.serverTimestamp(),
          AccountProfileFields.updatedAt: FieldValue.serverTimestamp(),
        });
        if (role == AccountRole.caretaker) {
          transaction.set(
            _firestore
                .collection(CaretakerDirectoryFields.collection)
                .doc(identity.uid),
            buildCaretakerDirectoryData(
              caretakerId: identity.uid,
              displayName: preparedName,
              createdAt: FieldValue.serverTimestamp(),
              updatedAt: FieldValue.serverTimestamp(),
            ),
          );
        }
        return null;
      });

      if (existingOrNull != null) {
        return existingOrNull;
      }

      final created = await ref.get();
      if (!created.exists || created.data() == null) {
        throw const AccountProfileException(
          AccountProfileFailureCode.unexpected,
          'Account profile create completed without a readable document.',
        );
      }
      return parseAccountProfileDocument(
        uid: identity.uid,
        data: created.data()!,
      );
    } catch (error) {
      throw mapFirestoreAccountError(error);
    }
  }

  @override
  Future<AccountProfile> updateDisplayName({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) async {
    final preparedName = prepareDisplayName(displayName);
    if (preparedName.isEmpty) {
      throw const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Display name is required.',
      );
    }

    final ref = _users.doc(identity.uid);
    try {
      await _firestore.runTransaction((transaction) async {
        final snapshot = await transaction.get(ref);
        if (!snapshot.exists || snapshot.data() == null) {
          throw const AccountProfileException(
            AccountProfileFailureCode.missingProfile,
            'Account profile does not exist.',
          );
        }
        // Ensure the stored document is still well-formed before updating.
        final existing = parseAccountProfileDocument(
          uid: identity.uid,
          data: snapshot.data()!,
        );

        // Firestore requires every transactional read before any write.
        final directoryRef = existing.role == AccountRole.caretaker
            ? _firestore
                  .collection(CaretakerDirectoryFields.collection)
                  .doc(identity.uid)
            : null;
        final directorySnap = directoryRef == null
            ? null
            : await transaction.get(directoryRef);

        transaction.update(ref, {
          AccountProfileFields.displayName: preparedName,
          AccountProfileFields.updatedAt: FieldValue.serverTimestamp(),
        });
        if (directoryRef != null) {
          if (directorySnap != null && directorySnap.exists) {
            transaction.update(directoryRef, {
              CaretakerDirectoryFields.displayName: preparedName,
              CaretakerDirectoryFields.nameKey: caretakerNameKey(preparedName),
              CaretakerDirectoryFields.disambiguator: caretakerDisambiguator(
                identity.uid,
              ),
              CaretakerDirectoryFields.status:
                  CaretakerDirectoryFields.activeStatus,
              CaretakerDirectoryFields.updatedAt: FieldValue.serverTimestamp(),
            });
          } else {
            transaction.set(
              directoryRef,
              buildCaretakerDirectoryData(
                caretakerId: identity.uid,
                displayName: preparedName,
                createdAt: FieldValue.serverTimestamp(),
                updatedAt: FieldValue.serverTimestamp(),
              ),
            );
          }
        }
      });

      final updated = await ref.get();
      if (!updated.exists || updated.data() == null) {
        throw const AccountProfileException(
          AccountProfileFailureCode.missingProfile,
          'Account profile does not exist.',
        );
      }
      return parseAccountProfileDocument(
        uid: identity.uid,
        data: updated.data()!,
      );
    } catch (error) {
      throw mapFirestoreAccountError(error);
    }
  }

  void _validateCreateInput({
    required AuthenticatedIdentity identity,
    required String displayName,
    required String email,
    required AccountRole role,
  }) {
    if (identity.uid.trim().isEmpty) {
      throw const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Authenticated UID is required.',
      );
    }
    if (displayName.isEmpty) {
      throw const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Display name is required.',
      );
    }
    if (email.isEmpty) {
      throw const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Authenticated email is required.',
      );
    }
    if (!AccountRole.clientProvisionable.contains(role)) {
      throw const AccountProfileException(
        AccountProfileFailureCode.validationFailed,
        'Only Patient or Caretaker profiles can be created by the client.',
      );
    }
  }
}
