import '../auth/auth_models.dart';
import 'caretaker_directory_models.dart';

/// Authenticated caretaker directory discovery and self-heal upserts.
///
/// Does not expose private `users/{uid}` fields. Search is prefix-on-name only.
abstract class CaretakerDirectoryService {
  /// Prefix search of active caretakers. Empty/short queries return [].
  Future<List<CaretakerDirectoryEntry>> searchCaretakers({
    required AuthenticatedIdentity identity,
    required String query,
  });

  /// Ensures the signed-in caretaker has a directory entry matching their
  /// current display name. No-op for non-caretaker callers at the workflow
  /// layer; implementations still require the caller to be the document owner.
  Future<CaretakerDirectoryEntry> ensureOwnDirectoryEntry({
    required AuthenticatedIdentity identity,
    required String displayName,
  });
}
