import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../auth/auth_models.dart';
import '../../features/patient/emergency/fall_confirmation_statuses.dart';
import 'fall_response_command_write.dart';
import 'fall_response_errors.dart';
import 'fall_response_firestore_access.dart';
import 'fall_response_models.dart';
import 'fall_response_observation.dart';
import 'fall_response_parsing.dart';
import 'fall_response_schema.dart';
import 'fall_response_service.dart';

class FirestoreFallResponseService implements FallResponseService {
  FirestoreFallResponseService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    String? Function()? currentUidReader,
    FallResponseFirestoreAccess access = const FallResponseFirestoreAccess(),
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _currentUidReader =
           currentUidReader ??
           (() => (auth ?? FirebaseAuth.instance).currentUser?.uid),
       _access = access;

  final FirebaseFirestore _firestore;
  final String? Function() _currentUidReader;
  final FallResponseFirestoreAccess _access;

  CollectionReference<Map<String, dynamic>> _commands(String patientId) =>
      _firestore.collection(FallResponsePaths.commandsCollection(patientId));

  DocumentReference<Map<String, dynamic>> _workflowDoc(
    String patientId,
    String fallDocumentId,
  ) => _firestore.doc(
    FallResponsePaths.workflowDocument(patientId, fallDocumentId),
  );

  DocumentReference<Map<String, dynamic>> _commandDoc(
    String patientId,
    String commandId,
  ) => _firestore.doc(FallResponsePaths.commandDocument(patientId, commandId));

  DocumentReference<Map<String, dynamic>> _receiptDoc(
    String patientId,
    String receiptId,
  ) => _firestore.doc(FallResponsePaths.receiptDocument(patientId, receiptId));

  void _requirePatientSelf({
    required AuthenticatedIdentity identity,
    required String patientId,
  }) {
    final uid = identity.uid.trim();
    if (uid.isEmpty) {
      throw const FallResponseException(
        FallResponseFailureCode.permissionDenied,
        'Sign in is required to respond.',
      );
    }
    if (uid != patientId) {
      throw const FallResponseException(
        FallResponseFailureCode.permissionDenied,
        'Only the owning patient may submit a fall response.',
      );
    }
    final currentUid = _currentUidReader();
    if (currentUid == null || currentUid != uid) {
      throw const FallResponseException(
        FallResponseFailureCode.permissionDenied,
        'Authentication changed before the response could be sent.',
      );
    }
  }

  @override
  String allocateCommandId({required AuthenticatedIdentity identity}) {
    _requirePatientSelf(identity: identity, patientId: identity.uid);
    return _commands(identity.uid).doc().id;
  }

  @override
  Stream<FallResponseDocumentObservation<FallResponseWorkflow>> watchWorkflow({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String fallDocumentId,
  }) {
    _requirePatientSelf(identity: identity, patientId: patientId);
    return _access.watchDocument(_workflowDoc(patientId, fallDocumentId)).map((
      snapshot,
    ) {
      return _mapDocument(
        snapshot: snapshot,
        parse: (data) => parseFallResponseWorkflowDocument(
          fallDocumentId: fallDocumentId,
          expectedPatientId: patientId,
          data: data,
          requireResolvedTimestamps:
              !snapshot.metadata.isFromCache &&
              !snapshot.metadata.hasPendingWrites,
        ),
      );
    }).handleError((Object error, StackTrace _) {
      throw mapFirestoreFallResponseError(error);
    });
  }

  @override
  Stream<FallResponseDocumentObservation<FallResponseCommand>> watchCommand({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String commandId,
  }) {
    _requirePatientSelf(identity: identity, patientId: patientId);
    return _access.watchDocument(_commandDoc(patientId, commandId)).map((
      snapshot,
    ) {
      return _mapDocument(
        snapshot: snapshot,
        parse: (data) => parseFallResponseCommandDocument(
          commandId: commandId,
          expectedPatientId: patientId,
          data: data,
          requireResolvedTimestamps:
              !snapshot.metadata.isFromCache &&
              !snapshot.metadata.hasPendingWrites,
        ),
      );
    }).handleError((Object error, StackTrace _) {
      throw mapFirestoreFallResponseError(error);
    });
  }

  @override
  Stream<FallResponseDocumentObservation<FallResponseReceipt>> watchReceipt({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String receiptId,
  }) {
    _requirePatientSelf(identity: identity, patientId: patientId);
    return _access.watchDocument(_receiptDoc(patientId, receiptId)).map((
      snapshot,
    ) {
      return _mapDocument(
        snapshot: snapshot,
        parse: (data) => parseFallResponseReceiptDocument(
          receiptId: receiptId,
          expectedPatientId: patientId,
          data: data,
          requireResolvedTimestamps:
              !snapshot.metadata.isFromCache &&
              !snapshot.metadata.hasPendingWrites,
        ),
      );
    }).handleError((Object error, StackTrace _) {
      throw mapFirestoreFallResponseError(error);
    });
  }

  @override
  Future<List<FallResponseCommand>> listRecentCommands({
    required AuthenticatedIdentity identity,
    required String patientId,
  }) async {
    _requirePatientSelf(identity: identity, patientId: patientId);
    try {
      final snapshot = await _access.listQuery(
        _commands(patientId).limit(20),
      );
      final commands = <FallResponseCommand>[];
      for (final doc in snapshot.docs) {
        try {
          commands.add(
            parseFallResponseCommandDocument(
              commandId: doc.id,
              expectedPatientId: patientId,
              data: doc.data(),
              requireResolvedTimestamps: true,
            ),
          );
        } catch (_) {
          // Skip malformed command documents during reconciliation.
        }
      }
      return commands;
    } catch (error) {
      throw mapFirestoreFallResponseError(error);
    }
  }

  @override
  Future<void> submitCommand({
    required AuthenticatedIdentity identity,
    required String patientId,
    required String fallDocumentId,
    required String commandId,
    required FallConfirmationAction action,
  }) async {
    _requirePatientSelf(identity: identity, patientId: patientId);
    if (fallDocumentId.trim().isEmpty || commandId.trim().isEmpty) {
      throw const FallResponseException(
        FallResponseFailureCode.malformedProjection,
        'fallDocumentId and commandId are required.',
      );
    }
    try {
      await _commandDoc(patientId, commandId).set(
        buildFallResponseCommandCreateData(
          commandId: commandId,
          patientId: patientId,
          fallDocumentId: fallDocumentId,
          action: action,
        ),
      );
    } catch (error) {
      throw mapFirestoreFallResponseError(error);
    }
  }

  FallResponseDocumentObservation<T> _mapDocument<T>({
    required DocumentSnapshot<Map<String, dynamic>> snapshot,
    required T Function(Map<String, dynamic> data) parse,
  }) {
    final isFromCache = snapshot.metadata.isFromCache;
    final hasPendingWrites = snapshot.metadata.hasPendingWrites;
    if (!snapshot.exists || snapshot.data() == null) {
      return FallResponseDocumentObservation<T>.missing(
        isFromCache: isFromCache,
        hasPendingWrites: hasPendingWrites,
      );
    }
    try {
      return FallResponseDocumentObservation<T>(
        value: parse(snapshot.data()!),
        exists: true,
        isFromCache: isFromCache,
        hasPendingWrites: hasPendingWrites,
      );
    } catch (error) {
      return FallResponseDocumentObservation<T>(
        exists: true,
        parseError: error is FallResponseException
            ? error
            : mapFirestoreFallResponseError(error),
        isFromCache: isFromCache,
        hasPendingWrites: hasPendingWrites,
      );
    }
  }
}
