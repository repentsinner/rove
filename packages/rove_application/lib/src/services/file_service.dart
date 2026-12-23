import 'package:gcode_core/gcode_core.dart' as bounding_box;
import 'package:rove_domain/rove_domain.dart';

/// Application service for file operations using domain repositories
///
/// This service demonstrates the integration of domain repositories with
/// application logic, replacing direct BLoC access with clean domain interfaces.
/// This follows the DDD architecture pattern and enables gradual migration.
class FileService {
  final FileRepository _fileRepository;

  const FileService(this._fileRepository);

  /// Get file management information for UI display
  Future<FileManagerInfo> getFileManagerInfo() async {
    final files = await _fileRepository.getFiles();
    final selectedFile = await _fileRepository.getSelectedFile();
    final fileCount = await _fileRepository.getFileCount();

    return FileManagerInfo(
      files: files,
      selectedFile: selectedFile,
      fileCount: fileCount,
      hasFiles: fileCount > 0,
      hasSelection: selectedFile != null,
    );
  }

  /// Get file statistics for UI display
  Future<FileStatsInfo> getFileStats() async {
    final files = await _fileRepository.getFiles();

    if (files.isEmpty) {
      return const FileStatsInfo(
        totalFiles: 0,
        totalSize: 0,
        totalLines: 0,
        averageSize: 0,
      );
    }

    final totalSize = files.fold<int>(0, (sum, file) => sum + file.sizeBytes);
    final totalLines = files.fold<int>(0, (sum, file) => sum + file.lineCount);
    final averageSize = totalSize / files.length;

    final largestFile = files.reduce(
      (a, b) => a.sizeBytes > b.sizeBytes ? a : b,
    );

    return FileStatsInfo(
      totalFiles: files.length,
      totalSize: totalSize,
      totalLines: totalLines,
      averageSize: averageSize.round(),
      largestFile: largestFile,
    );
  }

  /// Check if a specific file is ready for processing
  Future<bool> isFileReady(GCodeFile file) async {
    final isSelected = await _fileRepository.isFileSelected(file);

    return isSelected &&
        file.status == GCodeFileStatus.ready &&
        file.isValidGCodeFile &&
        file.lineCount > 0;
  }

  /// Get file processing information
  Future<FileProcessingInfo?> getProcessingInfo() async {
    final selectedFile = await _fileRepository.getSelectedFile();
    if (selectedFile == null) return null;

    final isReady = await isFileReady(selectedFile);

    return FileProcessingInfo(
      file: selectedFile,
      isReady: isReady,
      estimatedTime: selectedFile.estimatedTime,
      lineCount: selectedFile.lineCount,
      boundingBox: selectedFile.boundingBox,
      canProcess: isReady && selectedFile.lineCount > 0,
    );
  }

  /// Stream of file manager changes
  Stream<FileManagerInfo> getFileManagerStream() {
    return _fileRepository.getFileStateStream().asyncMap((_) async {
      return await getFileManagerInfo();
    });
  }

  /// Stream of selected file changes
  Stream<FileProcessingInfo?> getProcessingInfoStream() {
    return _fileRepository.getSelectedFileStream().asyncMap((_) async {
      return await getProcessingInfo();
    });
  }
}

/// File manager information for UI display
class FileManagerInfo {
  final List<GCodeFile> files;
  final GCodeFile? selectedFile;
  final int fileCount;
  final bool hasFiles;
  final bool hasSelection;

  const FileManagerInfo({
    required this.files,
    this.selectedFile,
    required this.fileCount,
    required this.hasFiles,
    required this.hasSelection,
  });

  /// Get display text for file count
  String get fileCountText {
    if (fileCount == 0) return 'No files';
    if (fileCount == 1) return '1 file';

    return '$fileCount files';
  }

  /// Get files sorted by name
  List<GCodeFile> get filesSortedByName {
    final sortedFiles = List<GCodeFile>.from(files);
    sortedFiles.sort((a, b) => a.filename.compareTo(b.filename));

    return sortedFiles;
  }

  /// Get files sorted by date (newest first)
  List<GCodeFile> get filesSortedByDate {
    final sortedFiles = List<GCodeFile>.from(files);
    sortedFiles.sort((a, b) => a.filename.compareTo(b.filename));

    return sortedFiles;
  }
}

/// File statistics information for UI display
class FileStatsInfo {
  final int totalFiles;
  final int totalSize;
  final int totalLines;
  final int averageSize;
  final GCodeFile? largestFile;

  const FileStatsInfo({
    required this.totalFiles,
    required this.totalSize,
    required this.totalLines,
    required this.averageSize,
    this.largestFile,
  });

  /// Get formatted total size
  String get formattedTotalSize {
    if (totalSize < 1024) return '$totalSize B';
    if (totalSize < 1024 * 1024) {
      return '${(totalSize / 1024).toStringAsFixed(1)} KB';
    }

    return '${(totalSize / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// Get formatted average size
  String get formattedAverageSize {
    if (averageSize < 1024) return '$averageSize B';
    if (averageSize < 1024 * 1024) {
      return '${(averageSize / 1024).toStringAsFixed(1)} KB';
    }

    return '${(averageSize / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// File processing information for UI display
class FileProcessingInfo {
  final GCodeFile file;
  final bool isReady;
  final Duration estimatedTime;
  final int lineCount;
  final bounding_box.BoundingBox boundingBox;
  final bool canProcess;

  const FileProcessingInfo({
    required this.file,
    required this.isReady,
    required this.estimatedTime,
    required this.lineCount,
    required this.boundingBox,
    required this.canProcess,
  });

  /// Get processing status text
  String get statusText {
    if (!isReady) return 'Not Ready';
    if (!canProcess) return 'Cannot Process';

    return 'Ready to Process';
  }

  /// Get status color
  String get statusColor {
    if (!isReady || !canProcess) return 'red';

    return 'green';
  }
}
