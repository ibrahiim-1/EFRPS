/// Firestore field names for `caretakerDirectory/{caretakerId}`.
abstract final class CaretakerDirectoryFields {
  static const caretakerId = 'caretakerId';
  static const displayName = 'displayName';
  static const nameKey = 'nameKey';
  static const disambiguator = 'disambiguator';
  static const status = 'status';
  static const createdAt = 'createdAt';
  static const updatedAt = 'updatedAt';

  static const collection = 'caretakerDirectory';
  static const activeStatus = 'active';
  static const maxSearchResults = 20;
  static const minQueryLength = 2;
}

/// Builds the public disambiguator (first 6 characters of the UID).
String caretakerDisambiguator(String caretakerId) {
  final id = caretakerId.trim();
  if (id.length <= 6) {
    return id;
  }
  return id.substring(0, 6);
}

/// Lowercased search key derived from a display name.
String caretakerNameKey(String displayName) => displayName.trim().toLowerCase();

/// Wire map for creating or updating a directory entry.
Map<String, Object?> buildCaretakerDirectoryData({
  required String caretakerId,
  required String displayName,
  required Object createdAt,
  required Object updatedAt,
}) {
  final preparedName = displayName.trim();
  return {
    CaretakerDirectoryFields.caretakerId: caretakerId,
    CaretakerDirectoryFields.displayName: preparedName,
    CaretakerDirectoryFields.nameKey: caretakerNameKey(preparedName),
    CaretakerDirectoryFields.disambiguator: caretakerDisambiguator(caretakerId),
    CaretakerDirectoryFields.status: CaretakerDirectoryFields.activeStatus,
    CaretakerDirectoryFields.createdAt: createdAt,
    CaretakerDirectoryFields.updatedAt: updatedAt,
  };
}
