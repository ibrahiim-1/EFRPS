import 'package:cloud_firestore/cloud_firestore.dart';

import '../auth/auth_models.dart';
import 'emergency_contact_models.dart';
import 'emergency_contact_observation.dart';
import 'emergency_contact_parsing.dart';
import 'emergency_contact_schema.dart';
import 'emergency_contact_service.dart';
import 'emergency_contact_write.dart';

/// Firestore-backed [EmergencyContactService].
///
/// Path: `users/{uid}/emergencyContacts/{contactId}`. Does not create Auth
/// users, caretaker links, or notifications.
class FirestoreEmergencyContactService implements EmergencyContactService {
  FirestoreEmergencyContactService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> _contacts(String uid) =>
      _firestore.collection(EmergencyContactPaths.collection(uid));

  DocumentReference<Map<String, dynamic>> _contactDoc(
    String uid,
    String contactId,
  ) => _firestore.doc(EmergencyContactPaths.document(uid, contactId));

  @override
  String allocateContactId({required AuthenticatedIdentity identity}) {
    _requireUid(identity);
    return _contacts(identity.uid).doc().id;
  }

  @override
  Stream<EmergencyContactListObservation> watchOwnContacts({
    required AuthenticatedIdentity identity,
  }) {
    _requireUid(identity);
    return _contacts(identity.uid)
        .snapshots(includeMetadataChanges: true)
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          final requireResolvedTimestamps = !isFromCache && !hasPendingWrites;
          final contacts = <EmergencyContact>[];
          Object? parseError;

          for (final doc in snapshot.docs) {
            try {
              contacts.add(
                parseEmergencyContactDocument(
                  contactId: doc.id,
                  expectedPatientId: identity.uid,
                  data: doc.data(),
                  requireResolvedTimestamps: requireResolvedTimestamps,
                ),
              );
            } catch (error) {
              parseError ??= mapFirestoreEmergencyContactError(error);
            }
          }

          return EmergencyContactListObservation(
            contacts: List.unmodifiable(contacts),
            isFromCache: isFromCache,
            hasPendingWrites: hasPendingWrites,
            parseError: parseError,
          );
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestoreEmergencyContactError(error);
        });
  }

  @override
  Future<EmergencyContact> createContact({
    required AuthenticatedIdentity identity,
    required String fullName,
    required String contactNumber,
    String? contactId,
  }) async {
    _requireUid(identity);
    final preparedName = requireEmergencyContactName(fullName);
    final preparedNumber = requireEmergencyContactNumber(contactNumber);
    final ref = contactId == null || contactId.trim().isEmpty
        ? _contacts(identity.uid).doc()
        : _contactDoc(identity.uid, contactId.trim());

    try {
      final existingOrNull = await _firestore.runTransaction((
        transaction,
      ) async {
        final snapshot = await transaction.get(ref);
        if (snapshot.exists && snapshot.data() != null) {
          final existing = parseEmergencyContactDocument(
            contactId: ref.id,
            expectedPatientId: identity.uid,
            data: snapshot.data()!,
          );
          if (matchesEmergencyContactCreate(
            existing: existing,
            fullName: preparedName,
            contactNumber: preparedNumber,
            patientId: identity.uid,
          )) {
            return existing;
          }
          throw const EmergencyContactException(
            EmergencyContactFailureCode.conflictingContact,
            'An emergency contact already exists with different details.',
          );
        }

        transaction.set(
          ref,
          buildEmergencyContactCreateData(
            patientId: identity.uid,
            fullName: preparedName,
            contactNumber: preparedNumber,
          ),
        );
        return null;
      });

      if (existingOrNull != null) {
        return existingOrNull;
      }

      final created = await ref.get();
      if (!created.exists || created.data() == null) {
        throw const EmergencyContactException(
          EmergencyContactFailureCode.unexpected,
          'Emergency contact create completed without a readable document.',
        );
      }
      return parseEmergencyContactDocument(
        contactId: ref.id,
        expectedPatientId: identity.uid,
        data: created.data()!,
      );
    } on EmergencyContactValidationException catch (error) {
      throw mapFirestoreEmergencyContactError(error);
    } catch (error) {
      throw mapFirestoreEmergencyContactError(error);
    }
  }

  @override
  Future<EmergencyContact> updateContact({
    required AuthenticatedIdentity identity,
    required String contactId,
    required String fullName,
    required String contactNumber,
  }) async {
    _requireUid(identity);
    final preparedName = requireEmergencyContactName(fullName);
    final preparedNumber = requireEmergencyContactNumber(contactNumber);
    final id = contactId.trim();
    if (id.isEmpty) {
      throw const EmergencyContactException(
        EmergencyContactFailureCode.validationFailed,
        'Contact id is required.',
      );
    }
    final ref = _contactDoc(identity.uid, id);

    try {
      await _firestore.runTransaction((transaction) async {
        final snapshot = await transaction.get(ref);
        if (!snapshot.exists || snapshot.data() == null) {
          throw const EmergencyContactException(
            EmergencyContactFailureCode.missingContact,
            'Emergency contact does not exist.',
          );
        }
        parseEmergencyContactDocument(
          contactId: id,
          expectedPatientId: identity.uid,
          data: snapshot.data()!,
        );
        transaction.update(
          ref,
          buildEmergencyContactUpdateData(
            fullName: preparedName,
            contactNumber: preparedNumber,
          ),
        );
      });

      final updated = await ref.get();
      if (!updated.exists || updated.data() == null) {
        throw const EmergencyContactException(
          EmergencyContactFailureCode.missingContact,
          'Emergency contact does not exist.',
        );
      }
      return parseEmergencyContactDocument(
        contactId: id,
        expectedPatientId: identity.uid,
        data: updated.data()!,
      );
    } on EmergencyContactValidationException catch (error) {
      throw mapFirestoreEmergencyContactError(error);
    } catch (error) {
      throw mapFirestoreEmergencyContactError(error);
    }
  }

  @override
  Future<void> removeContact({
    required AuthenticatedIdentity identity,
    required String contactId,
  }) async {
    _requireUid(identity);
    final id = contactId.trim();
    if (id.isEmpty) {
      throw const EmergencyContactException(
        EmergencyContactFailureCode.validationFailed,
        'Contact id is required.',
      );
    }
    final ref = _contactDoc(identity.uid, id);
    try {
      final snapshot = await ref.get();
      if (!snapshot.exists || snapshot.data() == null) {
        throw const EmergencyContactException(
          EmergencyContactFailureCode.missingContact,
          'Emergency contact does not exist.',
        );
      }
      parseEmergencyContactDocument(
        contactId: id,
        expectedPatientId: identity.uid,
        data: snapshot.data()!,
      );
      await ref.delete();
    } catch (error) {
      throw mapFirestoreEmergencyContactError(error);
    }
  }

  void _requireUid(AuthenticatedIdentity identity) {
    if (identity.uid.trim().isEmpty) {
      throw const EmergencyContactException(
        EmergencyContactFailureCode.validationFailed,
        'Authenticated UID is required.',
      );
    }
  }
}
