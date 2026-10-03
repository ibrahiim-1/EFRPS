import 'package:cloud_firestore/cloud_firestore.dart';

import '../auth/auth_models.dart';
import 'authenticated_link_parsing.dart';
import 'caretaker_directory_models.dart';
import 'caretaker_directory_schema.dart';
import 'caretaker_directory_service.dart';

/// Firestore-backed [CaretakerDirectoryService].
class FirestoreCaretakerDirectoryService implements CaretakerDirectoryService {
  FirestoreCaretakerDirectoryService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _directory =>
      _firestore.collection(CaretakerDirectoryFields.collection);

  @override
  Future<List<CaretakerDirectoryEntry>> searchCaretakers({
    required AuthenticatedIdentity identity,
    required String query,
  }) async {
    _requireUid(identity);
    final q = query.trim().toLowerCase();
    if (q.length < CaretakerDirectoryFields.minQueryLength) {
      return const [];
    }

    try {
      final end = '$q\uf8ff';
      final snapshot = await _directory
          .where(
            CaretakerDirectoryFields.status,
            isEqualTo: CaretakerDirectoryFields.activeStatus,
          )
          .where(CaretakerDirectoryFields.nameKey, isGreaterThanOrEqualTo: q)
          .where(CaretakerDirectoryFields.nameKey, isLessThanOrEqualTo: end)
          .orderBy(CaretakerDirectoryFields.nameKey)
          .limit(CaretakerDirectoryFields.maxSearchResults)
          .get();

      return snapshot.docs
          .map(
            (doc) => parseCaretakerDirectoryEntry(
              caretakerId: doc.id,
              data: doc.data(),
            ),
          )
          .toList(growable: false);
    } catch (error) {
      throw mapFirestoreDirectoryError(error);
    }
  }

  @override
  Stream<CaretakerDirectoryEntry?> watchDirectoryEntry({
    required AuthenticatedIdentity identity,
    required String caretakerId,
  }) {
    _requireUid(identity);
    final id = caretakerId.trim();
    if (id.isEmpty) {
      return Stream<CaretakerDirectoryEntry?>.value(null);
    }
    return _directory.doc(id).snapshots().map((snapshot) {
      if (!snapshot.exists || snapshot.data() == null) {
        return null;
      }
      try {
        return parseCaretakerDirectoryEntry(
          caretakerId: id,
          data: snapshot.data()!,
        );
      } catch (_) {
        return null;
      }
    });
  }

  @override
  Future<CaretakerDirectoryEntry> ensureOwnDirectoryEntry({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) async {
    _requireUid(identity);
    final prepared = displayName.trim();
    if (prepared.isEmpty) {
      throw const CaretakerDirectoryException(
        CaretakerDirectoryFailureCode.validationFailed,
        'Display name is required for the caretaker directory.',
      );
    }

    final ref = _directory.doc(identity.uid);
    try {
      await _firestore.runTransaction((transaction) async {
        final snapshot = await transaction.get(ref);
        final payload = buildCaretakerDirectoryData(
          caretakerId: identity.uid,
          displayName: prepared,
          createdAt: snapshot.exists
              ? snapshot.data()![CaretakerDirectoryFields.createdAt]
              : FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        );
        if (snapshot.exists) {
          final existing = parseCaretakerDirectoryEntry(
            caretakerId: identity.uid,
            data: snapshot.data()!,
          );
          if (existing.displayName == prepared &&
              existing.nameKey == caretakerNameKey(prepared) &&
              existing.status == CaretakerDirectoryFields.activeStatus) {
            return;
          }
          transaction.update(ref, {
            CaretakerDirectoryFields.displayName: prepared,
            CaretakerDirectoryFields.nameKey: caretakerNameKey(prepared),
            CaretakerDirectoryFields.disambiguator: caretakerDisambiguator(
              identity.uid,
            ),
            CaretakerDirectoryFields.status:
                CaretakerDirectoryFields.activeStatus,
            CaretakerDirectoryFields.updatedAt: FieldValue.serverTimestamp(),
          });
        } else {
          transaction.set(ref, payload);
        }
      });

      final saved = await ref.get();
      if (!saved.exists || saved.data() == null) {
        throw const CaretakerDirectoryException(
          CaretakerDirectoryFailureCode.unexpected,
          'Directory upsert completed without a readable document.',
        );
      }
      return parseCaretakerDirectoryEntry(
        caretakerId: identity.uid,
        data: saved.data()!,
      );
    } catch (error) {
      throw mapFirestoreDirectoryError(error);
    }
  }

  void _requireUid(AuthenticatedIdentity identity) {
    if (identity.uid.trim().isEmpty) {
      throw const CaretakerDirectoryException(
        CaretakerDirectoryFailureCode.validationFailed,
        'Authenticated UID is required.',
      );
    }
  }
}
