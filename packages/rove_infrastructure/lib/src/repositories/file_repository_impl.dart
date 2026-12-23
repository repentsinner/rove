import 'dart:async';
import 'package:rove_domain/rove_domain.dart';

/// Self-contained implementation of FileRepository with in-memory storage
///
/// This implementation follows proper DDD principles by managing its own
/// state without depending on any BLoCs. It provides a clean data storage
/// layer that can be easily tested and replaced.
class FileRepositoryImpl implements FileRepository {
  // Internal state management
  final List<GCodeFile> _files = [];
  GCodeFile? _selectedFile;

  // Stream controllers for reactive updates
  final StreamController<List<GCodeFile>> _filesController =
      StreamController<List<GCodeFile>>.broadcast();
  final StreamController<GCodeFile?> _selectedFileController =
      StreamController<GCodeFile?>.broadcast();

  FileRepositoryImpl();

  @override
  Future<List<GCodeFile>> getFiles() async {
    return List.unmodifiable(_files);
  }

  @override
  Future<GCodeFile?> getSelectedFile() async {
    return _selectedFile;
  }

  @override
  GCodeFile? get selectedFile => _selectedFile;

  @override
  Stream<List<GCodeFile>> getFileStateStream() {
    return _filesController.stream;
  }

  @override
  Stream<GCodeFile?> getSelectedFileStream() {
    return _selectedFileController.stream;
  }

  @override
  Future<bool> isFileSelected(GCodeFile file) async {
    return _selectedFile == file;
  }

  @override
  Future<int> getFileCount() async {
    return _files.length;
  }

  @override
  Future<bool> addFile(GCodeFile file) async {
    try {
      // Check if file already exists
      if (_files.any((f) => f.filename == file.filename)) {
        return false; // Duplicate file
      }

      _files.add(file);
      _filesController.add(List.unmodifiable(_files));

      return true;
    } on Exception catch (_) {
      return false;
    }
  }

  @override
  Future<bool> addFiles(List<GCodeFile> files) async {
    try {
      int addedCount = 0;

      for (final file in files) {
        // Check if file already exists
        if (!_files.any((f) => f.filename == file.filename)) {
          _files.add(file);
          addedCount++;
        }
      }

      if (addedCount > 0) {
        _filesController.add(List.unmodifiable(_files));
      }

      return addedCount > 0;
    } on Exception catch (_) {
      return false;
    }
  }

  @override
  Future<bool> selectFile(GCodeFile file) async {
    try {
      // Adopt the file into the managed list before selecting. The
      // directory-backed Explorer (§spec:program-library) fetches and selects
      // in one step, so the file is not pre-added; replace any stale same-name
      // copy so the run flow reads the just-fetched bytes. (The legacy
      // pick-list added before selecting; adopting is a superset of that.)
      _files.removeWhere((f) => f.filename == file.filename);
      _files.add(file);
      _filesController.add(List.unmodifiable(_files));

      _selectedFile = file;
      _selectedFileController.add(_selectedFile);

      return true;
    } on Exception catch (_) {
      return false;
    }
  }

  @override
  Future<bool> removeFile(GCodeFile file) async {
    try {
      final removed = _files.remove(file);

      if (removed) {
        // Clear selection if the selected file was deleted
        if (_selectedFile == file) {
          _selectedFile = null;
          _selectedFileController.add(_selectedFile);
        }

        _filesController.add(List.unmodifiable(_files));

        return true;
      }

      return false;
    } on Exception catch (_) {
      return false;
    }
  }

  @override
  Future<bool> removeAllFiles() async {
    try {
      _files.clear();
      _selectedFile = null;

      _filesController.add(List.unmodifiable(_files));
      _selectedFileController.add(_selectedFile);

      return true;
    } on Exception catch (_) {
      return false;
    }
  }

  @override
  Future<bool> clearSelection() async {
    try {
      _selectedFile = null;
      _selectedFileController.add(_selectedFile);

      return true;
    } on Exception catch (_) {
      return false;
    }
  }

  /// Clean up resources when repository is disposed
  void dispose() {
    _filesController.close();
    _selectedFileController.close();
  }
}
