import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// Narrow Firestore read boundary for patient records.
///
/// Production uses live SDK snapshots. Tests inject controllable streams
/// without replacing pagination or query construction.
@immutable
class PatientRecordFirestoreAccess {
  const PatientRecordFirestoreAccess({
    this.watchDocumentOverride,
    this.watchQueryOverride,
    this.getDocumentOverride,
  });

  /// When set, used instead of [DocumentReference.snapshots].
  final Stream<DocumentSnapshot<Map<String, dynamic>>> Function(
    DocumentReference<Map<String, dynamic>> ref,
  )?
  watchDocumentOverride;

  /// When set, used instead of [Query.snapshots].
  final Stream<QuerySnapshot<Map<String, dynamic>>> Function(
    Query<Map<String, dynamic>> query,
  )?
  watchQueryOverride;

  /// When set, used instead of [DocumentReference.get].
  final Future<DocumentSnapshot<Map<String, dynamic>>> Function(
    DocumentReference<Map<String, dynamic>> ref,
  )?
  getDocumentOverride;

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchDocument(
    DocumentReference<Map<String, dynamic>> ref,
  ) {
    return watchDocumentOverride?.call(ref) ??
        ref.snapshots(includeMetadataChanges: true);
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchQuery(
    Query<Map<String, dynamic>> query,
  ) {
    return watchQueryOverride?.call(query) ??
        query.snapshots(includeMetadataChanges: true);
  }

  Future<DocumentSnapshot<Map<String, dynamic>>> getDocument(
    DocumentReference<Map<String, dynamic>> ref,
  ) {
    return getDocumentOverride?.call(ref) ?? ref.get();
  }
}

/// SDK-agnostic document frame for assembled-window orchestration tests.
@immutable
class PatientRecordDocFrame {
  const PatientRecordDocFrame({
    required this.id,
    required this.exists,
    required this.isFromCache,
    required this.hasPendingWrites,
    this.data,
  });

  factory PatientRecordDocFrame.fromSnapshot(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    return PatientRecordDocFrame(
      id: snapshot.id,
      exists: snapshot.exists && snapshot.data() != null,
      data: snapshot.data(),
      isFromCache: snapshot.metadata.isFromCache,
      hasPendingWrites: snapshot.metadata.hasPendingWrites,
    );
  }

  final String id;
  final bool exists;
  final Map<String, dynamic>? data;
  final bool isFromCache;
  final bool hasPendingWrites;
}

/// SDK-agnostic query frame for segment snapshots.
@immutable
class PatientRecordQueryFrame {
  const PatientRecordQueryFrame({
    required this.docs,
    required this.isFromCache,
    required this.hasPendingWrites,
  });

  factory PatientRecordQueryFrame.fromSnapshot(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) {
    return PatientRecordQueryFrame(
      docs: [
        for (final doc in snapshot.docs)
          PatientRecordDocFrame(
            id: doc.id,
            exists: true,
            data: doc.data(),
            isFromCache: snapshot.metadata.isFromCache,
            hasPendingWrites: snapshot.metadata.hasPendingWrites,
          ),
      ],
      isFromCache: snapshot.metadata.isFromCache,
      hasPendingWrites: snapshot.metadata.hasPendingWrites,
    );
  }

  final List<PatientRecordDocFrame> docs;
  final bool isFromCache;
  final bool hasPendingWrites;
}
