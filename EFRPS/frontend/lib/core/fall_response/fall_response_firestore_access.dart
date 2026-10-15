import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// Narrow Firestore read boundary for fall-response adapters.
@immutable
class FallResponseFirestoreAccess {
  const FallResponseFirestoreAccess({
    this.watchDocumentOverride,
    this.getDocumentOverride,
    this.listQueryOverride,
  });

  final Stream<DocumentSnapshot<Map<String, dynamic>>> Function(
    DocumentReference<Map<String, dynamic>> ref,
  )?
  watchDocumentOverride;

  final Future<DocumentSnapshot<Map<String, dynamic>>> Function(
    DocumentReference<Map<String, dynamic>> ref,
  )?
  getDocumentOverride;

  final Future<QuerySnapshot<Map<String, dynamic>>> Function(
    Query<Map<String, dynamic>> query,
  )?
  listQueryOverride;

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchDocument(
    DocumentReference<Map<String, dynamic>> ref,
  ) {
    return watchDocumentOverride?.call(ref) ??
        ref.snapshots(includeMetadataChanges: true);
  }

  Future<DocumentSnapshot<Map<String, dynamic>>> getDocument(
    DocumentReference<Map<String, dynamic>> ref,
  ) {
    return getDocumentOverride?.call(ref) ?? ref.get();
  }

  Future<QuerySnapshot<Map<String, dynamic>>> listQuery(
    Query<Map<String, dynamic>> query,
  ) {
    return listQueryOverride?.call(query) ?? query.get();
  }
}
