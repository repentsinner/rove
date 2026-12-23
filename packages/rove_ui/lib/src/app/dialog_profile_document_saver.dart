import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

/// Saves an exported profile through the platform's save dialog
/// ([ProfileDocumentSaver]).
class DialogProfileDocumentSaver implements ProfileDocumentSaver {
  const DialogProfileDocumentSaver();

  @override
  Future<String?> save(ProfileDocument document, String filename) async {
    final saved = await FilePicker.saveFile(
      dialogTitle: 'Export profile',
      fileName: filename,
      bytes: utf8.encode(document.content),
      mimeType: 'application/json',
    );
    if (saved == null) return null;
    final segments = saved.pathSegments.where((s) => s.isNotEmpty);
    return segments.isEmpty ? filename : segments.last;
  }
}
