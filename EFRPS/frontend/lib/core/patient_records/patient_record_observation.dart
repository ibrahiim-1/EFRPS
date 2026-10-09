import 'package:flutter/foundation.dart';

import 'patient_record_models.dart';

/// Document observation for a single patient record.
///
/// Cache/pending signals never prove current Caretaker authorization.
@immutable
class PatientRecordDocumentObservation<T> {
  const PatientRecordDocumentObservation({
    required this.isFromCache,
    required this.hasPendingWrites,
    this.value,
    this.exists = true,
    this.parseError,
  });

  const PatientRecordDocumentObservation.missing({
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

/// List / page observation for patient records.
@immutable
class PatientRecordListObservation<T> {
  const PatientRecordListObservation({
    required this.items,
    required this.isFromCache,
    required this.hasPendingWrites,
    this.parseError,
    this.nextCursor,
  });

  final List<T> items;
  final Object? parseError;
  final bool isFromCache;
  final bool hasPendingWrites;
  final PatientRecordPageCursor? nextCursor;

  bool get isServerConfirmed => !isFromCache && !hasPendingWrites;

  bool get isConfirmedEmpty =>
      isServerConfirmed && items.isEmpty && parseError == null;

  bool get isPopulated => items.isNotEmpty && parseError == null;
}

/// Combined window document + segments query observation.
///
/// Server-confirmed completeness requires **both** observations to be
/// server-confirmed. Cached data never proves authorization.
@immutable
class AssembledActivityWindowObservation {
  const AssembledActivityWindowObservation({
    required this.assembly,
    required this.windowIsFromCache,
    required this.windowHasPendingWrites,
    required this.segmentsIsFromCache,
    required this.segmentsHasPendingWrites,
    this.error,
  });

  final AssembledActivityWindow assembly;
  final bool windowIsFromCache;
  final bool windowHasPendingWrites;
  final bool segmentsIsFromCache;
  final bool segmentsHasPendingWrites;
  final Object? error;

  bool get isServerConfirmed =>
      !windowIsFromCache &&
      !windowHasPendingWrites &&
      !segmentsIsFromCache &&
      !segmentsHasPendingWrites;

  bool get isServerConfirmedComplete =>
      isServerConfirmed &&
      error == null &&
      assembly.status == ActivityWindowAssemblyStatus.complete;

  bool get isCachedOrUnconfirmed => !isServerConfirmed;
}
