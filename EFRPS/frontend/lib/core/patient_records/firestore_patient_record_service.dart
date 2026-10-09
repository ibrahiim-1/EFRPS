import 'package:cloud_firestore/cloud_firestore.dart';

import '../auth/auth_models.dart';
import 'assembled_activity_window_controller.dart';
import 'patient_record_errors.dart';
import 'patient_record_firestore_access.dart';
import 'patient_record_models.dart';
import 'patient_record_observation.dart';
import 'patient_record_parsing.dart';
import 'patient_record_schema.dart';
import 'patient_record_service.dart';

/// Production Firestore read adapter for patient clinical records.
///
/// LOCAL rules Stage 0: paths under `patients/{patientId}/…`. Does not write
/// records, read the parent patient document, or claim Caretaker authorization
/// from cache metadata.
class FirestorePatientRecordService implements PatientRecordService {
  FirestorePatientRecordService({
    FirebaseFirestore? firestore,
    PatientRecordFirestoreAccess? access,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _access = access ?? const PatientRecordFirestoreAccess();

  final FirebaseFirestore _firestore;
  final PatientRecordFirestoreAccess _access;

  static const String _windowsScope = 'activityWindows';
  static const String _fallsScope = 'fallEvents';

  CollectionReference<Map<String, dynamic>> _windows(String patientId) =>
      _firestore.collection(
        PatientRecordPaths.activityWindowsCollection(patientId),
      );

  CollectionReference<Map<String, dynamic>> _segments(String patientId) =>
      _firestore.collection(
        PatientRecordPaths.activitySegmentsCollection(patientId),
      );

  CollectionReference<Map<String, dynamic>> _risks(String patientId) =>
      _firestore.collection(
        PatientRecordPaths.riskSnapshotsCollection(patientId),
      );

  CollectionReference<Map<String, dynamic>> _falls(String patientId) =>
      _firestore.collection(PatientRecordPaths.fallEventsCollection(patientId));

  void _requireUid(AuthenticatedIdentity identity) {
    if (identity.uid.trim().isEmpty) {
      throw const PatientRecordException(
        PatientRecordFailureCode.permissionDenied,
        'Authenticated identity is required for patient record reads.',
      );
    }
  }

  void _requirePatientId(String patientId) {
    if (patientId.trim().isEmpty) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'patientId is required.',
      );
    }
  }

  int _boundedLimit(int limit, int max) {
    if (limit < 1 || limit > max) {
      throw PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'Query limit must be between 1 and $max.',
      );
    }
    return limit;
  }

  Future<Query<Map<String, dynamic>>> _queryWithCursor({
    required CollectionReference<Map<String, dynamic>> collection,
    required String orderField,
    required bool descending,
    required int limit,
    required PatientRecordPageCursor? cursor,
    required String patientId,
    required String scope,
  }) async {
    var query = collection
        .orderBy(orderField, descending: descending)
        .limit(limit);
    if (cursor == null) {
      return query;
    }
    if (!cursor.matches(patientId: patientId, scope: scope)) {
      throw const PatientRecordException(
        PatientRecordFailureCode.invalidCursor,
        'Pagination cursor does not match this patient or query scope.',
      );
    }
    // startAfterDocument keeps equal order-field timestamps stable without a
    // documentId composite orderBy (rules-friendly single-field sort).
    final cursorSnap = await _access.getDocument(
      collection.doc(cursor.documentId),
    );
    if (!cursorSnap.exists || cursorSnap.data() == null) {
      throw const PatientRecordException(
        PatientRecordFailureCode.invalidCursor,
        'Pagination cursor document is missing.',
      );
    }
    final orderValue = cursorSnap.data()![orderField];
    if (orderValue is! String || orderValue != cursor.orderValue) {
      throw const PatientRecordException(
        PatientRecordFailureCode.invalidCursor,
        'Pagination cursor order value does not match the document.',
      );
    }
    final payloadPatientId = cursorSnap.data()![PatientRecordFields.patientId];
    if (payloadPatientId != patientId) {
      throw const PatientRecordException(
        PatientRecordFailureCode.invalidCursor,
        'Pagination cursor patientId does not match the query patient.',
      );
    }
    return query.startAfterDocument(cursorSnap);
  }

  PatientRecordPageCursor? _nextCursor({
    required String patientId,
    required String scope,
    required String orderField,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    required int limit,
  }) {
    if (docs.length < limit) {
      return null;
    }
    final last = docs.last;
    final orderValue = last.data()[orderField];
    if (orderValue is! String) {
      return null;
    }
    return PatientRecordPageCursor(
      patientId: patientId,
      scope: scope,
      documentId: last.id,
      orderValue: orderValue,
    );
  }

  @override
  Stream<PatientRecordListObservation<ActivityWindowSummary>>
  watchActivityWindows({
    required AuthenticatedIdentity identity,
    required String patientId,
    int limit = PatientRecordQueryLimits.activityWindowsMax,
    PatientRecordPageCursor? cursor,
  }) {
    _requireUid(identity);
    _requirePatientId(patientId);
    final bounded = _boundedLimit(
      limit,
      PatientRecordQueryLimits.activityWindowsMax,
    );

    return Stream.fromFuture(
          _queryWithCursor(
            collection: _windows(patientId),
            orderField: PatientRecordFields.intervalStart,
            descending: true,
            limit: bounded,
            cursor: cursor,
            patientId: patientId,
            scope: _windowsScope,
          ),
        )
        .asyncExpand(
          (query) => _access.watchQuery(query).map((snapshot) {
            final items = <ActivityWindowSummary>[];
            Object? parseError;
            for (final doc in snapshot.docs) {
              try {
                items.add(
                  parseActivityWindowDocument(
                    documentId: doc.id,
                    expectedPatientId: patientId,
                    data: doc.data(),
                  ),
                );
              } catch (error) {
                parseError ??= mapFirestorePatientRecordError(error);
              }
            }
            return PatientRecordListObservation<ActivityWindowSummary>(
              items: List.unmodifiable(items),
              isFromCache: snapshot.metadata.isFromCache,
              hasPendingWrites: snapshot.metadata.hasPendingWrites,
              parseError: parseError,
              nextCursor: _nextCursor(
                patientId: patientId,
                scope: _windowsScope,
                orderField: PatientRecordFields.intervalStart,
                docs: snapshot.docs,
                limit: bounded,
              ),
            );
          }),
        )
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestorePatientRecordError(error);
        });
  }

  @override
  Stream<AssembledActivityWindowObservation> watchAssembledActivityWindow({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String windowId,
  }) {
    _requireUid(identity);
    _requirePatientId(patientId);
    if (windowId.trim().isEmpty) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'windowId is required.',
      );
    }

    final windowRef = _windows(patientId).doc(windowId);
    final controller = AssembledActivityWindowController(
      patientId: patientId,
      windowId: windowId,
      watchWindow: () => _access
          .watchDocument(windowRef)
          .map(PatientRecordDocFrame.fromSnapshot),
      watchSegments: (fetchLimit) => _access
          .watchQuery(
            _segments(patientId)
                .where(PatientRecordFields.windowId, isEqualTo: windowId)
                .orderBy(PatientRecordFields.startTime)
                .limit(fetchLimit),
          )
          .map(PatientRecordQueryFrame.fromSnapshot),
    );
    return controller.stream;
  }

  @override
  Stream<PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>>
  watchLatestRiskSnapshot({
    required AuthenticatedIdentity identity,
    required String patientId,
  }) {
    _requireUid(identity);
    _requirePatientId(patientId);
    return _access
        .watchQuery(
          _risks(patientId)
              .orderBy(PatientRecordFields.calculatedAt, descending: true)
              .limit(PatientRecordQueryLimits.latestRiskLimit),
        )
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          if (snapshot.docs.isEmpty) {
            return PatientRecordDocumentObservation<
              AuthenticatedRiskSnapshot
            >.missing(
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          }
          final doc = snapshot.docs.first;
          try {
            final value = parseRiskSnapshotDocument(
              documentId: doc.id,
              expectedPatientId: patientId,
              data: doc.data(),
            );
            return PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>(
              value: value,
              exists: true,
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          } catch (error) {
            // Do not fall back to an older snapshot.
            return PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>(
              exists: true,
              parseError: mapFirestorePatientRecordError(error),
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          }
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestorePatientRecordError(error);
        });
  }

  @override
  Stream<PatientRecordListObservation<AuthenticatedFallEvent>> watchFallEvents({
    required AuthenticatedIdentity identity,
    required String patientId,
    int limit = PatientRecordQueryLimits.fallEventsMax,
    PatientRecordPageCursor? cursor,
  }) {
    _requireUid(identity);
    _requirePatientId(patientId);
    final bounded = _boundedLimit(
      limit,
      PatientRecordQueryLimits.fallEventsMax,
    );

    return Stream.fromFuture(
          _queryWithCursor(
            collection: _falls(patientId),
            orderField: PatientRecordFields.startedAt,
            descending: true,
            limit: bounded,
            cursor: cursor,
            patientId: patientId,
            scope: _fallsScope,
          ),
        )
        .asyncExpand(
          (query) => _access.watchQuery(query).map((snapshot) {
            final items = <AuthenticatedFallEvent>[];
            Object? parseError;
            for (final doc in snapshot.docs) {
              try {
                items.add(
                  parseFallEventDocument(
                    documentId: doc.id,
                    expectedPatientId: patientId,
                    data: doc.data(),
                  ),
                );
              } catch (error) {
                parseError ??= mapFirestorePatientRecordError(error);
              }
            }
            return PatientRecordListObservation<AuthenticatedFallEvent>(
              items: List.unmodifiable(items),
              isFromCache: snapshot.metadata.isFromCache,
              hasPendingWrites: snapshot.metadata.hasPendingWrites,
              parseError: parseError,
              nextCursor: _nextCursor(
                patientId: patientId,
                scope: _fallsScope,
                orderField: PatientRecordFields.startedAt,
                docs: snapshot.docs,
                limit: bounded,
              ),
            );
          }),
        )
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestorePatientRecordError(error);
        });
  }

  @override
  Stream<PatientRecordDocumentObservation<AuthenticatedFallEvent>>
  watchFallEvent({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String documentId,
  }) {
    _requireUid(identity);
    _requirePatientId(patientId);
    if (documentId.trim().isEmpty) {
      throw const PatientRecordException(
        PatientRecordFailureCode.malformedRecord,
        'documentId is required.',
      );
    }
    return _access
        .watchDocument(_falls(patientId).doc(documentId))
        .map((snapshot) {
          final isFromCache = snapshot.metadata.isFromCache;
          final hasPendingWrites = snapshot.metadata.hasPendingWrites;
          if (!snapshot.exists || snapshot.data() == null) {
            return PatientRecordDocumentObservation<
              AuthenticatedFallEvent
            >.missing(
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          }
          try {
            return PatientRecordDocumentObservation<AuthenticatedFallEvent>(
              value: parseFallEventDocument(
                documentId: snapshot.id,
                expectedPatientId: patientId,
                data: snapshot.data()!,
              ),
              exists: true,
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          } catch (error) {
            return PatientRecordDocumentObservation<AuthenticatedFallEvent>(
              exists: true,
              parseError: mapFirestorePatientRecordError(error),
              isFromCache: isFromCache,
              hasPendingWrites: hasPendingWrites,
            );
          }
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw mapFirestorePatientRecordError(error);
        });
  }
}
