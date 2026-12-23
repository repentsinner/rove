import '../entities/gcode_file.dart';

/// Repository interface for file list management operations
///
/// This interface defines contracts for managing a list of G-code files without
/// coupling to infrastructure concerns. Operations manage the file list, not
/// actual file system operations. Implementations bridge to existing
/// BLoCs while maintaining clean architecture principles.
abstract class FileRepository {
  /// Add a single file to the file list
  ///
  /// [file] The G-code file to add
  /// Returns true if the file was added successfully, false otherwise
  Future<bool> addFile(GCodeFile file);

  /// Add multiple files to the file list
  ///
  /// [files] The list of G-code files to add
  /// Returns true if all files were added successfully, false otherwise
  Future<bool> addFiles(List<GCodeFile> files);

  /// Select a file for processing
  ///
  /// [file] The G-code file to select
  /// Returns true if the file was selected successfully, false otherwise
  Future<bool> selectFile(GCodeFile file);

  /// Remove a file from the managed list (does not delete the actual file)
  ///
  /// [file] The G-code file to remove from the list
  /// Returns true if the file was removed successfully, false otherwise
  Future<bool> removeFile(GCodeFile file);

  /// Clear all files from the managed list (does not delete actual files)
  ///
  /// Returns true if all files were cleared successfully, false otherwise
  Future<bool> removeAllFiles();

  /// Clear file selection without removing files from list
  ///
  /// Returns true if selection was cleared successfully, false otherwise
  Future<bool> clearSelection();

  /// Get all files in the file list
  ///
  /// Returns the current list of G-code files
  Future<List<GCodeFile>> getFiles();

  /// Get the currently selected file
  ///
  /// Returns the selected file or null if no file is selected
  Future<GCodeFile?> getSelectedFile();

  /// The currently selected file, or null when none is selected.
  ///
  /// The start gate reads the selection in the same synchronous step that
  /// decides the start, so a selection made while the start waits cannot
  /// slip past it.
  GCodeFile? get selectedFile;

  /// Get the total number of files
  ///
  /// Returns the count of files in the file list
  Future<int> getFileCount();

  /// Check if a specific file is selected
  ///
  /// [file] The file to check
  /// Returns true if the file is currently selected, false otherwise
  Future<bool> isFileSelected(GCodeFile file);

  /// Stream of file state changes
  ///
  /// Provides real-time updates when the file list changes
  Stream<List<GCodeFile>> getFileStateStream();

  /// Stream of selected file changes
  ///
  /// Provides updates when the selected file changes
  Stream<GCodeFile?> getSelectedFileStream();
}
