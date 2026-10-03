import 'dart:async';

import 'package:efrps_mobile/core/auth/auth_models.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_models.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_observation.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_schema.dart';
import 'package:efrps_mobile/core/emergency_contacts/emergency_contact_service.dart';

/// In-memory [EmergencyContactService] for widget/unit tests.
class FakeEmergencyContactService implements EmergencyContactService {
  final Map<String, List<EmergencyContact>> contactsByUid = {};
  final _controllers =
      <String, StreamController<EmergencyContactListObservation>>{};

  bool failNextCreate = false;
  Object? failNextCreateWith;
  bool failNextUpdate = false;
  Object? failNextUpdateWith;
  bool failNextRemove = false;
  Object? failNextRemoveWith;
  bool pendingWriteOnCreate = false;
  bool pendingWriteOnUpdate = false;
  bool pendingWriteOnRemove = false;

  /// When false, pending writes stay pending until a later confirmed emit.
  bool autoConfirmPendingWrites = true;
  Duration? createDelay;
  Duration? updateDelay;
  Duration? removeDelay;
  int createCount = 0;
  int updateCount = 0;
  int removeCount = 0;
  int allocateCount = 0;
  String? lastCreatedContactId;
  String? lastAllocatedContactId;

  @override
  String allocateContactId({required AuthenticatedIdentity identity}) {
    allocateCount += 1;
    lastAllocatedContactId = 'allocated-$allocateCount';
    return lastAllocatedContactId!;
  }

  @override
  Stream<EmergencyContactListObservation> watchOwnContacts({
    required AuthenticatedIdentity identity,
  }) {
    final controller = _controllers.putIfAbsent(
      identity.uid,
      () => StreamController<EmergencyContactListObservation>.broadcast(),
    );
    scheduleMicrotask(
      () =>
          controller.add(_observationFor(identity.uid, serverConfirmed: true)),
    );
    return controller.stream;
  }

  void emitObservation(
    String uid,
    EmergencyContactListObservation observation,
  ) {
    final controller = _controllers.putIfAbsent(
      uid,
      () => StreamController<EmergencyContactListObservation>.broadcast(),
    );
    controller.add(observation);
  }

  void emitError(String uid, Object error) {
    final controller = _controllers.putIfAbsent(
      uid,
      () => StreamController<EmergencyContactListObservation>.broadcast(),
    );
    controller.addError(error);
  }

  EmergencyContactListObservation _observationFor(
    String uid, {
    required bool serverConfirmed,
    bool hasPendingWrites = false,
    Object? parseError,
  }) {
    final contacts = List<EmergencyContact>.unmodifiable(
      contactsByUid[uid] ?? const <EmergencyContact>[],
    );
    return EmergencyContactListObservation(
      contacts: contacts,
      isFromCache: !serverConfirmed,
      hasPendingWrites: hasPendingWrites,
      parseError: parseError,
    );
  }

  void _emitConfirmed(String uid) {
    emitObservation(uid, _observationFor(uid, serverConfirmed: true));
  }

  void _emitPendingThenConfirmed(String uid) {
    final list = contactsByUid[uid] ?? const <EmergencyContact>[];
    emitObservation(
      uid,
      EmergencyContactListObservation(
        contacts: List.unmodifiable(list),
        isFromCache: true,
        hasPendingWrites: true,
      ),
    );
    if (autoConfirmPendingWrites) {
      scheduleMicrotask(() => _emitConfirmed(uid));
    }
  }

  @override
  Future<EmergencyContact> createContact({
    required AuthenticatedIdentity identity,
    required String fullName,
    required String contactNumber,
    String? contactId,
  }) async {
    createCount += 1;
    final preparedName = requireEmergencyContactName(fullName);
    final preparedNumber = requireEmergencyContactNumber(contactNumber);
    final id = (contactId == null || contactId.trim().isEmpty)
        ? 'contact-$createCount'
        : contactId.trim();
    lastCreatedContactId = id;
    if (createDelay != null) {
      await Future<void>.delayed(createDelay!);
    }
    if (failNextCreate) {
      failNextCreate = false;
      throw failNextCreateWith ??
          const EmergencyContactException(
            EmergencyContactFailureCode.unavailable,
            'Emergency contact service is unavailable.',
          );
    }
    final existingList = contactsByUid.putIfAbsent(identity.uid, () => []);
    final existingIndex = existingList.indexWhere((c) => c.contactId == id);
    if (existingIndex >= 0) {
      final existing = existingList[existingIndex];
      if (existing.fullName == preparedName &&
          existing.contactNumber == preparedNumber &&
          existing.patientId == identity.uid) {
        _emitConfirmed(identity.uid);
        return existing;
      }
      throw const EmergencyContactException(
        EmergencyContactFailureCode.conflictingContact,
        'An emergency contact already exists with different details.',
      );
    }

    final created = EmergencyContact(
      contactId: id,
      patientId: identity.uid,
      fullName: preparedName,
      contactNumber: preparedNumber,
      createdAt: DateTime.utc(2026, 10, 3),
      updatedAt: DateTime.utc(2026, 10, 3),
    );
    existingList.add(created);

    if (pendingWriteOnCreate) {
      _emitPendingThenConfirmed(identity.uid);
    } else {
      _emitConfirmed(identity.uid);
    }
    return created;
  }

  @override
  Future<EmergencyContact> updateContact({
    required AuthenticatedIdentity identity,
    required String contactId,
    required String fullName,
    required String contactNumber,
  }) async {
    updateCount += 1;
    final preparedName = requireEmergencyContactName(fullName);
    final preparedNumber = requireEmergencyContactNumber(contactNumber);
    if (updateDelay != null) {
      await Future<void>.delayed(updateDelay!);
    }
    if (failNextUpdate) {
      failNextUpdate = false;
      throw failNextUpdateWith ??
          const EmergencyContactException(
            EmergencyContactFailureCode.unavailable,
            'Emergency contact service is unavailable.',
          );
    }
    final list = contactsByUid[identity.uid] ?? [];
    final index = list.indexWhere((c) => c.contactId == contactId);
    if (index < 0) {
      throw const EmergencyContactException(
        EmergencyContactFailureCode.missingContact,
        'Emergency contact does not exist.',
      );
    }
    final updated = list[index].copyWith(
      fullName: preparedName,
      contactNumber: preparedNumber,
      updatedAt: DateTime.utc(2026, 10, 3, 1),
    );
    list[index] = updated;
    if (pendingWriteOnUpdate) {
      _emitPendingThenConfirmed(identity.uid);
    } else {
      _emitConfirmed(identity.uid);
    }
    return updated;
  }

  @override
  Future<void> removeContact({
    required AuthenticatedIdentity identity,
    required String contactId,
  }) async {
    removeCount += 1;
    if (removeDelay != null) {
      await Future<void>.delayed(removeDelay!);
    }
    if (failNextRemove) {
      failNextRemove = false;
      throw failNextRemoveWith ??
          const EmergencyContactException(
            EmergencyContactFailureCode.unavailable,
            'Emergency contact service is unavailable.',
          );
    }
    final list = contactsByUid[identity.uid] ?? [];
    final before = list.length;
    list.removeWhere((c) => c.contactId == contactId);
    if (list.length == before) {
      throw const EmergencyContactException(
        EmergencyContactFailureCode.missingContact,
        'Emergency contact does not exist.',
      );
    }
    if (pendingWriteOnRemove) {
      _emitPendingThenConfirmed(identity.uid);
    } else {
      _emitConfirmed(identity.uid);
    }
  }

  Future<void> dispose() async {
    for (final controller in _controllers.values) {
      await controller.close();
    }
  }
}
