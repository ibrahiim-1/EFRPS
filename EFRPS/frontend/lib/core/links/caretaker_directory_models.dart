import 'package:flutter/foundation.dart';

/// Public caretaker search projection (no email/phone/private profile fields).
@immutable
class CaretakerDirectoryEntry {
  const CaretakerDirectoryEntry({
    required this.caretakerId,
    required this.displayName,
    required this.nameKey,
    required this.disambiguator,
    required this.status,
    this.createdAt,
    this.updatedAt,
  });

  final String caretakerId;
  final String displayName;
  final String nameKey;
  final String disambiguator;
  final String status;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Label that distinguishes duplicate display names without exposing email.
  String get selectionLabel => '$displayName ($disambiguator)';

  @override
  bool operator ==(Object other) {
    return other is CaretakerDirectoryEntry &&
        other.caretakerId == caretakerId &&
        other.displayName == displayName &&
        other.nameKey == nameKey &&
        other.disambiguator == disambiguator &&
        other.status == status &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    caretakerId,
    displayName,
    nameKey,
    disambiguator,
    status,
    createdAt,
    updatedAt,
  );
}

enum CaretakerDirectoryFailureCode {
  validationFailed,
  permissionDenied,
  unavailable,
  unexpected,
}

class CaretakerDirectoryException implements Exception {
  const CaretakerDirectoryException(this.code, this.message, {this.cause});

  final CaretakerDirectoryFailureCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'CaretakerDirectoryException($code): $message';
}
