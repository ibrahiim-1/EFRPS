import 'dart:async';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_models.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_schema.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_service.dart';

/// In-memory [CaretakerDirectoryService] for widget/unit tests.
class FakeCaretakerDirectoryService implements CaretakerDirectoryService {
  final Map<String, CaretakerDirectoryEntry> entries = {};
  final Map<String, StreamController<CaretakerDirectoryEntry?>>
  _watchControllers = {};

  Object? failNextEnsureWith;
  Object? failNextSearchWith;
  Duration? ensureDelay;
  int ensureCallCount = 0;

  @override
  Future<List<CaretakerDirectoryEntry>> searchCaretakers({
    required AuthenticatedIdentity identity,
    required String query,
  }) async {
    if (failNextSearchWith != null) {
      final error = failNextSearchWith!;
      failNextSearchWith = null;
      throw error;
    }
    final q = query.trim().toLowerCase();
    if (q.length < CaretakerDirectoryFields.minQueryLength) {
      return const [];
    }
    final matches = entries.values
        .where(
          (entry) =>
              entry.status == CaretakerDirectoryFields.activeStatus &&
              entry.nameKey.startsWith(q),
        )
        .take(CaretakerDirectoryFields.maxSearchResults)
        .toList(growable: false);
    return matches;
  }

  @override
  Stream<CaretakerDirectoryEntry?> watchDirectoryEntry({
    required AuthenticatedIdentity identity,
    required String caretakerId,
  }) {
    final id = caretakerId.trim();
    final controller = _watchControllers.putIfAbsent(
      id,
      () => StreamController<CaretakerDirectoryEntry?>.broadcast(),
    );
    scheduleMicrotask(() {
      if (!controller.isClosed) {
        controller.add(entries[id]);
      }
    });
    return controller.stream;
  }

  @override
  Future<CaretakerDirectoryEntry> ensureOwnDirectoryEntry({
    required AuthenticatedIdentity identity,
    required String displayName,
  }) async {
    ensureCallCount += 1;
    final delay = ensureDelay;
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    if (failNextEnsureWith != null) {
      final error = failNextEnsureWith!;
      failNextEnsureWith = null;
      throw error;
    }
    final prepared = displayName.trim();
    final entry = CaretakerDirectoryEntry(
      caretakerId: identity.uid,
      displayName: prepared,
      nameKey: caretakerNameKey(prepared),
      disambiguator: caretakerDisambiguator(identity.uid),
      status: CaretakerDirectoryFields.activeStatus,
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 2),
    );
    seed(entry);
    return entry;
  }

  void seed(CaretakerDirectoryEntry entry) {
    entries[entry.caretakerId] = entry;
    final controller = _watchControllers[entry.caretakerId];
    if (controller != null && !controller.isClosed) {
      controller.add(entry);
    }
  }
}
