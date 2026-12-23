import '../entities/gcode_file.dart';

/// Repository interface for G-code processing operations
///
/// This interface defines contracts for processing G-code files and managing
/// the current processing state without coupling to infrastructure concerns.
abstract class GCodeProcessorRepository {
  /// Process a G-code file for visualization and analysis
  ///
  /// [file] The G-code file to process
  /// Returns true if processing was successful, false otherwise
  Future<bool> processFile(GCodeFile file);

  /// Clear the currently processed file
  ///
  /// Returns true if the current file was cleared successfully, false otherwise
  Future<bool> clearCurrentFile();

  /// Get the currently processed file
  ///
  /// Returns the currently processed file or null if none is processed
  Future<GCodeFile?> getCurrentFile();

  /// Check if a file is currently being processed
  ///
  /// Returns true if processing is in progress, false otherwise
  Future<bool> isProcessing();

  /// Get processing progress for the current file
  ///
  /// Returns a value between 0.0 and 1.0 representing progress,
  /// or null if no file is being processed
  Future<double?> getProcessingProgress();

  /// Stream of processing state changes
  ///
  /// Provides updates when processing state changes
  Stream<bool> getProcessingStateStream();

  /// Stream of currently processed file changes
  ///
  /// Provides updates when the processed file changes
  Stream<GCodeFile?> getCurrentFileStream();
}
