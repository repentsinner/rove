import 'package:rove_domain/rove_domain.dart';

/// Saves an exported profile's document where the operator chooses, as a
/// save dialog does (§spec:derived-state).
///
/// The export hands the document here as it is made, so no state holds it
/// for the UI to collect. The app's UI layer provides the dialog.
abstract interface class ProfileDocumentSaver {
  /// Offers to save [document] under [filename], and returns the name it
  /// was saved under, or null when the operator cancels. Throws when the
  /// save fails.
  Future<String?> save(ProfileDocument document, String filename);
}
