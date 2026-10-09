import 'dart:async';

import 'package:efrps_mobile/core/patient_records/patient_record_observation.dart';
import 'package:efrps_mobile/core/patient_records/patient_record_page_loader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('waits through cache-only until server-confirmed', () async {
    final loader = PatientRecordPageLoader<String>();
    final controller = StreamController<PatientRecordListObservation<String>>();

    final future = loader.waitForServerConfirmed(
      controller.stream,
      isCurrent: (token) => token == loader.token,
    );

    var completed = false;
    unawaited(future.then((_) => completed = true));

    controller.add(
      const PatientRecordListObservation(
        items: ['cache'],
        isFromCache: true,
        hasPendingWrites: false,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);

    controller.add(
      const PatientRecordListObservation(
        items: ['server'],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    final result = await future;
    expect(completed, isTrue);
    expect(result.items, ['server']);
    expect(result.isServerConfirmed, isTrue);
    await controller.close();
    loader.dispose();
  });

  test('invalidate drops in-flight wait', () async {
    final loader = PatientRecordPageLoader<String>();
    final controller = StreamController<PatientRecordListObservation<String>>();
    var completed = false;

    final future = loader.waitForServerConfirmed(
      controller.stream,
      isCurrent: (token) => token == loader.token,
    );
    unawaited(
      future.then((_) => completed = true).catchError((_) => completed = true),
    );

    loader.invalidate();
    controller.add(
      const PatientRecordListObservation(
        items: ['server'],
        isFromCache: false,
        hasPendingWrites: false,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    await controller.close();
    loader.dispose();
  });

  test('mergeRecordPages dedupes by document id', () {
    final merged = mergeRecordPages<String>(
      firstPageItems: const ['a', 'b'],
      appendedItems: const ['b', 'c'],
      documentIdOf: (item) => item,
    );
    expect(merged, ['a', 'b', 'c']);
  });
}
