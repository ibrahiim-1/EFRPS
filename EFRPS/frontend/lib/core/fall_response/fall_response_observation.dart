import 'package:flutter/foundation.dart';

/// Document observation for fall-response Firestore reads.
@immutable
class FallResponseDocumentObservation<T> {
  const FallResponseDocumentObservation({
    required this.isFromCache,
    required this.hasPendingWrites,
    this.value,
    this.exists = true,
    this.parseError,
  });

  const FallResponseDocumentObservation.missing({
    required bool isFromCache,
    required bool hasPendingWrites,
  }) : this(
         exists: false,
         isFromCache: isFromCache,
         hasPendingWrites: hasPendingWrites,
       );

  final T? value;
  final bool exists;
  final Object? parseError;
  final bool isFromCache;
  final bool hasPendingWrites;

  bool get isServerConfirmed => !isFromCache && !hasPendingWrites;

  bool get isConfirmedMissing =>
      isServerConfirmed && !exists && parseError == null;

  bool get isConfirmedPresent =>
      isServerConfirmed && exists && value != null && parseError == null;

  bool get isMalformed => exists && parseError != null;
}
