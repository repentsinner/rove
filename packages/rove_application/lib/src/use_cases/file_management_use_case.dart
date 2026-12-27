import 'package:rove_domain/rove_domain.dart';

/// Use case for file management operations
///
/// This use case encapsulates the business workflow for file management,
/// replicating the existing FileManagerBloc logic exactly while providing clean
/// domain-driven interfaces. It coordinates file operations with G-code processing.
class FileManagementUseCase {
  final FileRepository _fileRepository;
  final GCodeProcessorRepository _gCodeProcessorRepository;

  FileManagementUseCase({
    required FileRepository fileRepository,
    required GCodeProcessorRepository gCodeProcessorRepository,
  }) : _fileRepository = fileRepository,
       _gCodeProcessorRepository = gCodeProcessorRepository;

  /// The program the file repository holds selected. The repository owns
  /// the selection, so the file-management state and the start gate both
  /// show this value (§spec:derived-state).
  GCodeFile? get selectedProgram => _fileRepository.selectedFile;

  /// Emits each time [selectedProgram] changes.
  Stream<GCodeFile?> get selectedProgramChanges =>
      _fileRepository.getSelectedFileStream();

  /// Add a single file to the file list
  ///
  /// This method replicates the exact logic from FileManagerBloc._onFileAdded,
  /// ensuring identical behavior while providing clean domain interfaces.
  Future<Result<AddFileResult, FileError>> addFile(
    AddFileRequest request,
  ) async {
    // Validate file before adding
    final validationError = request.validate();
    if (validationError != null) {
      return Result.failure(validationError);
    }

    // Add file to repository
    final success = await _fileRepository.addFile(request.file);
    if (!success) {
      return const Result.failure(
        FileError(
          type: .addFailed,
          message: 'Failed to add file to repository',
        ),
      );
    }

    // Get updated file count
    final totalFiles = await _fileRepository.getFileCount();

    return Result.success(
      AddFileResult(fileAdded: request.file, totalFiles: totalFiles),
    );
  }

  /// Add multiple files to the file list
  ///
  /// This method replicates the exact logic from FileManagerBloc._onFilesAdded,
  /// ensuring identical behavior while providing clean domain interfaces.
  Future<Result<AddMultipleFilesResult, FileError>> addMultipleFiles(
    AddMultipleFilesRequest request,
  ) async {
    if (request.files.isEmpty) {
      return const Result.failure(
        FileError(type: .invalidFile, message: 'No files provided to add'),
      );
    }

    // Validate and filter files
    final validFiles = <GCodeFile>[];
    final errors = <String>[];

    for (final file in request.files) {
      final addRequest = AddFileRequest(file: file);
      final validationError = addRequest.validate();

      if (validationError != null) {
        errors.add('${file.filename}: ${validationError.message}');
      } else {
        validFiles.add(file);
      }
    }

    // Add valid files to repository
    bool success = true;
    if (validFiles.isNotEmpty) {
      success = await _fileRepository.addFiles(validFiles);
    }

    if (!success) {
      return const Result.failure(
        FileError(
          type: .addFailed,
          message: 'Failed to add files to repository',
        ),
      );
    }

    // Get updated file count
    final totalFiles = await _fileRepository.getFileCount();

    return Result.success(
      AddMultipleFilesResult(
        filesAdded: validFiles,
        totalFiles: totalFiles,
        successCount: validFiles.length,
        failureCount: errors.length,
        errors: errors,
      ),
    );
  }

  /// Counts the selections and clears. A selection processes its file
  /// only while its count is the latest, so the repository and the
  /// processor end on the same program.
  int _selection = 0;

  /// Select a file for G-code processing
  ///
  /// This method replicates the exact logic from FileManagerBloc._onFileSelected,
  /// ensuring identical behavior while providing clean domain interfaces.
  ///
  /// A newer selection or clear made while this one waits on the repository
  /// or on the parse supersedes it: the result is [SelectFileSuperseded],
  /// and a file still waiting on the repository is not processed.
  Future<Result<SelectFileResult, FileError>> selectFile(
    SelectFileRequest request,
  ) async {
    final selection = ++_selection;
    // Select file in repository
    final success = await _fileRepository.selectFile(request.file);
    if (selection != _selection) {
      return Result.success(SelectFileSuperseded(selectedFile: request.file));
    }
    if (!success) {
      return const Result.failure(
        FileError(
          type: .selectionFailed,
          message: 'Failed to select file in repository',
        ),
      );
    }

    // Process the selected file with G-code processor
    try {
      final success = await _gCodeProcessorRepository.processFile(request.file);
      if (selection != _selection) {
        return Result.success(SelectFileSuperseded(selectedFile: request.file));
      }
      if (!success) {
        return Result.success(
          SelectFileProcessingError(
            selectedFile: request.file,
            message: 'Failed to process G-code file: ${request.file.filename}',
          ),
        );
      }
    } on Exception catch (error) {
      return Result.success(
        SelectFileProcessingError(
          selectedFile: request.file,
          message: 'G-code processing error: $error',
        ),
      );
    }

    return Result.success(SelectFileSuccess(selectedFile: request.file));
  }

  /// Remove a file from the managed list (does not delete the actual file)
  ///
  /// This method replicates the exact logic from FileManagerBloc._onFileDeleted,
  /// ensuring identical behavior while providing clean domain interfaces.
  Future<Result<DeleteFileResult, FileError>> deleteFile(
    DeleteFileRequest request,
  ) async {
    // Check if file is currently selected
    final wasSelected = await _fileRepository.isFileSelected(request.file);

    // Remove file from repository (managed list)
    final success = await _fileRepository.removeFile(request.file);
    if (!success) {
      return const Result.failure(
        FileError(
          type: .removeFailed,
          message: 'Failed to remove file from managed list',
        ),
      );
    }

    // Clear G-code processor if selected file was removed
    bool processorCleared = false;
    if (wasSelected) {
      _selection++;
      try {
        // owns: the program this use case removes, an effect of its own operation
        processorCleared = await _gCodeProcessorRepository.clearCurrentFile();
      } on Exception catch (_) {
        // Log error but don't fail the operation
        processorCleared = false;
      }
    }

    // Get remaining file count
    final remainingFiles = await _fileRepository.getFileCount();

    return Result.success(
      DeleteFileResult(
        deletedFile: request.file,
        wasSelected: wasSelected,
        processorCleared: processorCleared,
        remainingFiles: remainingFiles,
      ),
    );
  }

  /// Clear all files from the file list
  ///
  /// This method replicates the exact logic from FileManagerBloc._onFilesClearedAll,
  /// ensuring identical behavior while providing clean domain interfaces.
  Future<Result<ClearAllFilesResult, FileError>> clearAllFiles() async {
    _selection++;
    // Clear all files from repository
    final filesCleared = await _fileRepository.removeAllFiles();
    if (!filesCleared) {
      return const Result.failure(
        FileError(
          type: .clearFailed,
          message: 'Failed to clear all files from repository',
        ),
      );
    }

    // Clear G-code processor
    bool processorCleared = false;
    try {
      // owns: the program this use case removes, an effect of its own operation
      processorCleared = await _gCodeProcessorRepository.clearCurrentFile();
    } on Exception catch (_) {
      // Log error but don't fail the operation
      processorCleared = false;
    }

    return Result.success(
      ClearAllFilesResult(
        filesCleared: filesCleared,
        processorCleared: processorCleared,
      ),
    );
  }

  /// Clear file selection without deleting files
  ///
  /// This method replicates the exact logic from FileManagerBloc._onSelectionCleared,
  /// ensuring identical behavior while providing clean domain interfaces.
  Future<Result<ClearAllFilesResult, FileError>> clearSelection() async {
    _selection++;
    // Clear selection in repository
    // owns: the selection the operator asked this use case to clear
    final selectionCleared = await _fileRepository.clearSelection();
    if (!selectionCleared) {
      return const Result.failure(
        FileError(
          type: .clearFailed,
          message: 'Failed to clear file selection',
        ),
      );
    }

    // Clear G-code processor
    bool processorCleared = false;
    try {
      // owns: the program this use case removes, an effect of its own operation
      processorCleared = await _gCodeProcessorRepository.clearCurrentFile();
    } on Exception catch (_) {
      // Log error but don't fail the operation
      processorCleared = false;
    }

    return Result.success(
      ClearAllFilesResult(
        filesCleared: false, // Selection cleared, not files
        processorCleared: processorCleared,
      ),
    );
  }
}

/// File error types
enum FileErrorType {
  invalidFile('Invalid or corrupted file format'),
  addFailed('Failed to add file to collection'),
  selectionFailed('Failed to select the specified file'),
  removeFailed('Failed to remove file from collection'),
  clearFailed('Failed to clear file collection'),
  processingFailed('Failed to process file content');

  const FileErrorType(this.defaultMessage);

  /// Default error message for this error type
  final String defaultMessage;
}

/// File error with detailed information
class FileError {
  final FileErrorType type;
  final String message;
  final Map<String, dynamic>? details;

  const FileError({required this.type, required this.message, this.details});

  @override
  String toString() => 'FileError($type): $message';
}

/// Request for adding a single file
class AddFileRequest {
  final GCodeFile file;

  const AddFileRequest({required this.file});

  /// Validate file before adding
  FileError? validate() {
    if (file.content.isEmpty) {
      return const FileError(
        type: .invalidFile,
        message: 'File content cannot be empty',
      );
    }

    if (file.lineCount <= 0) {
      return const FileError(
        type: .invalidFile,
        message: 'File must contain at least one line',
      );
    }

    if (file.filename.isEmpty) {
      return const FileError(
        type: .invalidFile,
        message: 'File must have a valid filename',
      );
    }

    return null;
  }
}

/// Request for adding multiple files
class AddMultipleFilesRequest {
  final List<GCodeFile> files;

  const AddMultipleFilesRequest({required this.files});
}

/// Request for selecting a file
class SelectFileRequest {
  final GCodeFile file;

  const SelectFileRequest({required this.file});
}

/// Request for removing a file from the managed list (does not delete the actual file)
class DeleteFileRequest {
  final GCodeFile file;

  const DeleteFileRequest({required this.file});
}

/// Result of adding a single file
class AddFileResult {
  final GCodeFile fileAdded;
  final int totalFiles;

  const AddFileResult({required this.fileAdded, required this.totalFiles});
}

/// Result of adding multiple files
class AddMultipleFilesResult {
  final List<GCodeFile> filesAdded;
  final int totalFiles;
  final int successCount;
  final int failureCount;
  final List<String> errors;

  const AddMultipleFilesResult({
    required this.filesAdded,
    required this.totalFiles,
    required this.successCount,
    required this.failureCount,
    required this.errors,
  });
}

/// Result of selecting a file.
sealed class SelectFileResult {
  final GCodeFile selectedFile;

  const SelectFileResult({required this.selectedFile});
}

/// File selected and G-code processing succeeded.
final class SelectFileSuccess extends SelectFileResult {
  const SelectFileSuccess({required super.selectedFile});
}

/// File selected but G-code processing failed.
final class SelectFileProcessingError extends SelectFileResult {
  final String message;

  const SelectFileProcessingError({
    required super.selectedFile,
    required this.message,
  });
}

/// File selected, and a newer selection or clear superseded it before it
/// was processed.
final class SelectFileSuperseded extends SelectFileResult {
  const SelectFileSuperseded({required super.selectedFile});
}

/// Result of removing a file from the managed list
class DeleteFileResult {
  final GCodeFile deletedFile;
  final bool wasSelected;
  final bool processorCleared;
  final int remainingFiles;

  const DeleteFileResult({
    required this.deletedFile,
    required this.wasSelected,
    required this.processorCleared,
    required this.remainingFiles,
  });
}

/// Result of clearing all files
class ClearAllFilesResult {
  final bool filesCleared;
  final bool processorCleared;

  const ClearAllFilesResult({
    required this.filesCleared,
    required this.processorCleared,
  });
}
