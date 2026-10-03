import 'package:flutter/foundation.dart';

import 'authenticated_link_models.dart';

@immutable
class DocumentObservation<T> {
  const DocumentObservation({
    required this.isFromCache,
    required this.hasPendingWrites,
    this.value,
    this.parseError,
    this.exists = true,
  });

  final T? value;
  final bool exists;
  final Object? parseError;
  final bool isFromCache;
  final bool hasPendingWrites;

  bool get isServerConfirmed => !isFromCache && !hasPendingWrites;
}

@immutable
class ListObservation<T> {
  const ListObservation({
    required this.items,
    required this.isFromCache,
    required this.hasPendingWrites,
    this.parseError,
  });

  final List<T> items;
  final Object? parseError;
  final bool isFromCache;
  final bool hasPendingWrites;

  bool get isServerConfirmed => !isFromCache && !hasPendingWrites;
}

typedef PatientLinkStateObservation = DocumentObservation<PatientLinkState>;
typedef LinkRequestListObservation = ListObservation<AuthenticatedLinkRequest>;
typedef RelationshipListObservation =
    ListObservation<AuthenticatedRelationship>;
typedef UnlinkRequestListObservation =
    ListObservation<AuthenticatedUnlinkRequest>;
