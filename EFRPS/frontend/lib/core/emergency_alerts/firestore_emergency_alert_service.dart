import 'package:cloud_firestore/cloud_firestore.dart';

import '../auth/auth_models.dart';
import '../patient_records/patient_record_firestore_access.dart';
import '../patient_records/patient_record_parsing.dart';
import 'emergency_alert_errors.dart';
import 'emergency_alert_models.dart';
import 'emergency_alert_observation.dart';
import 'emergency_alert_parsing.dart';
import 'emergency_alert_schema.dart';
import 'emergency_alert_service.dart';

/// Firestore read adapter for caretaker emergency alerts (emulator Stage 2).
class FirestoreEmergencyAlertService implements EmergencyAlertService {
  FirestoreEmergencyAlertService({
    FirebaseFirestore? firestore,
    PatientRecordFirestoreAccess? access,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _access = access ?? const PatientRecordFirestoreAccess();

  final FirebaseFirestore _firestore;
  final PatientRecordFirestoreAccess _access;

  CollectionReference<Map<String, dynamic>> _collection(String linkId) =>
      _firestore.collection(EmergencyAlertPaths.alertsCollection(linkId));

  void _requireUid(AuthenticatedIdentity identity) {
    if (identity.uid.trim().isEmpty) {
      throw const EmergencyAlertException(
        EmergencyAlertFailureCode.permissionDenied,
        'Authenticated identity is required for emergency alert reads.',
      );
    }
  }

  @override
  Stream<EmergencyAlertListObservation> watchLatestAlerts({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String caretakerId,
    required String linkId,
    int limit = EmergencyAlertFields.listLimit,
  }) {
    _requireUid(identity);
    if (identity.uid != caretakerId) {
      throw const EmergencyAlertException(
        EmergencyAlertFailureCode.permissionDenied,
        'Emergency alert reads require the signed-in caretaker UID.',
      );
    }
    if (patientId.trim().isEmpty ||
        caretakerId.trim().isEmpty ||
        linkId.trim().isEmpty) {
      throw const EmergencyAlertException(
        EmergencyAlertFailureCode.malformedAlert,
        'patientId, caretakerId, and linkId are required.',
      );
    }
    if (limit < 1 || limit > EmergencyAlertFields.listLimit) {
      throw EmergencyAlertException(
        EmergencyAlertFailureCode.malformedAlert,
        'Alert list limit must be between 1 and '
        '${EmergencyAlertFields.listLimit}.',
      );
    }

    final query = _collection(
      linkId,
    ).orderBy(EmergencyAlertFields.createdAt, descending: true).limit(limit);

    return _access
        .watchQuery(query)
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          final alerts = <EmergencyAlert>[];
          Object? parseError;
          for (final doc in snapshot.docs) {
            try {
              final data = stringKeyedMap(doc.data());
              alerts.add(
                parseEmergencyAlertDocument(
                  documentId: doc.id,
                  expectedPatientId: patientId,
                  expectedCaretakerId: caretakerId,
                  expectedLinkId: linkId,
                  data: data,
                ),
              );
            } catch (error) {
              parseError = error is EmergencyAlertException
                  ? error
                  : EmergencyAlertException(
                      EmergencyAlertFailureCode.malformedAlert,
                      'Malformed emergency alert document ${doc.id}.',
                      cause: error,
                    );
              break;
            }
          }
          return EmergencyAlertListObservation(
            alerts: parseError == null ? alerts : const [],
            isFromCache: isFromCache,
            hasPendingWrites: hasPendingWrites,
            parseError: parseError,
          );
        })
        .handleError((Object error, StackTrace _) {
          throw mapFirestoreEmergencyAlertError(error);
        });
  }

  @override
  Future<EmergencyAlertDocumentObservation?> fetchAlertForCaretaker({
    required AuthenticatedIdentity identity,
    required String linkId,
    required String fallDocumentId,
  }) async {
    _requireUid(identity);
    if (linkId.trim().isEmpty || fallDocumentId.trim().isEmpty) {
      throw const EmergencyAlertException(
        EmergencyAlertFailureCode.malformedAlert,
        'linkId and fallDocumentId are required.',
      );
    }
    try {
      final snap = await _access.getDocument(
        _collection(linkId).doc(fallDocumentId),
      );
      if (!snap.exists || snap.data() == null) {
        return null;
      }
      final data = stringKeyedMap(snap.data()!);
      final patientId = (data[EmergencyAlertFields.patientId] ?? '').toString();
      final alert = parseEmergencyAlertDocument(
        documentId: snap.id,
        expectedPatientId: patientId,
        expectedCaretakerId: identity.uid,
        expectedLinkId: linkId,
        data: data,
      );
      return EmergencyAlertDocumentObservation(
        alert: alert,
        isFromCache: snap.metadata.isFromCache,
        hasPendingWrites: snap.metadata.hasPendingWrites,
      );
    } on EmergencyAlertException {
      rethrow;
    } catch (error) {
      throw mapFirestoreEmergencyAlertError(error);
    }
  }
}
