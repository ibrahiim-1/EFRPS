import 'dart:async';

import 'patient_record_observation.dart';

/// Owned, cancellable wait for a server-confirmed list page.
///
/// Cache-only emissions are ignored until a server-confirmed observation (or
/// error) arrives. Callers must check [token] / [isCurrent] before applying.
class PatientRecordPageLoader<T> {
  StreamSubscription<PatientRecordListObservation<T>>? _sub;
  int _token = 0;

  int get token => _token;

  /// Cancels any in-flight wait and invalidates prior tokens.
  int invalidate() {
    _token += 1;
    final sub = _sub;
    _sub = null;
    unawaited(sub?.cancel());
    return _token;
  }

  Future<PatientRecordListObservation<T>> waitForServerConfirmed(
    Stream<PatientRecordListObservation<T>> stream, {
    required bool Function(int token) isCurrent,
  }) {
    final token = ++_token;
    final previous = _sub;
    _sub = null;
    unawaited(previous?.cancel());

    final completer = Completer<PatientRecordListObservation<T>>();
    _sub = stream.listen(
      (observation) {
        if (!isCurrent(token) || completer.isCompleted) {
          return;
        }
        if (!observation.isServerConfirmed) {
          return;
        }
        completer.complete(observation);
        final sub = _sub;
        _sub = null;
        unawaited(sub?.cancel());
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!isCurrent(token) || completer.isCompleted) {
          return;
        }
        completer.completeError(error, stackTrace);
        final sub = _sub;
        _sub = null;
        unawaited(sub?.cancel());
      },
      cancelOnError: false,
    );
    return completer.future;
  }

  void dispose() {
    invalidate();
  }
}

/// Merges a refreshed first page with previously appended pages.
///
/// First-page document IDs win; appended items whose IDs appear in the first
/// page are dropped. Appended pages keep their own confirmation metadata —
/// only the first page's cursor/metadata drives the live first-page slice.
List<T> mergeRecordPages<T>({
  required List<T> firstPageItems,
  required List<T> appendedItems,
  required String Function(T item) documentIdOf,
}) {
  final seen = <String>{for (final item in firstPageItems) documentIdOf(item)};
  final merged = <T>[...firstPageItems];
  for (final item in appendedItems) {
    final id = documentIdOf(item);
    if (seen.add(id)) {
      merged.add(item);
    }
  }
  return merged;
}
