import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

/// Processing status of a G-code file.
///
/// Derived from parsed file state: files start [ready], transition to
/// [processing] during parse/validation, and reach [completed] after
/// successful execution.
enum GCodeFileStatus {
  ready,
  processing,
  completed;

  /// Display label for UI rendering.
  String get label => name;
}

/// G-code file entity representing a loaded G-code program
@immutable
class GCodeFile extends Equatable {
  final String filename;
  final String content;
  final int lineCount;
  final Duration estimatedTime;
  final BoundingBox boundingBox;
  final int sizeBytes;
  final String? checksum;
  final String? path; // File system path for compatibility

  /// The controller-absolute path of the program the controller reported
  /// open when these bytes were fetched for it, or null for a file the
  /// operator picked or read locally. A controller-paced run is projected
  /// onto these bytes only while the controller reports this path open
  /// (§spec:execution-pacing).
  final String? controllerPath;
  final GCodeFileStatus status;

  GCodeFile({
    String? filename,
    String? content,
    int? lineCount,
    Duration? estimatedTime,
    BoundingBox? boundingBox,
    int? sizeBytes,
    this.checksum,
    this.path,
    this.controllerPath,
    GCodeFileStatus? status,
  }) : filename = filename ?? 'unknown.gcode',
       content = content ?? '',
       lineCount = lineCount ?? 0,
       estimatedTime = estimatedTime ?? Duration.zero,
       boundingBox = boundingBox ?? BoundingBox.empty(),
       sizeBytes = sizeBytes ?? 0,
       status = status ?? GCodeFileStatus.ready;

  @override
  List<Object?> get props => [
    filename,
    content,
    lineCount,
    estimatedTime,
    boundingBox,
    sizeBytes,
    checksum,
    path,
    controllerPath,
    status,
  ];

  /// Create a copy with modified values
  GCodeFile copyWith({
    String? filename,
    String? content,
    int? lineCount,
    Duration? estimatedTime,
    BoundingBox? boundingBox,
    int? sizeBytes,
    String? checksum,
    String? path,
    String? controllerPath,
    GCodeFileStatus? status,
  }) {
    return GCodeFile(
      filename: filename ?? this.filename,
      content: content ?? this.content,
      lineCount: lineCount ?? this.lineCount,
      estimatedTime: estimatedTime ?? this.estimatedTime,
      boundingBox: boundingBox ?? this.boundingBox,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      checksum: checksum ?? this.checksum,
      path: path ?? this.path,
      controllerPath: controllerPath ?? this.controllerPath,
      status: status ?? this.status,
    );
  }

  /// Get formatted file size string
  String get formattedSize {
    if (sizeBytes < 1024) {
      return '$sizeBytes B';
    }
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }

    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// Get formatted creation date
  String get formattedDate {
    return 'N/A';
  }

  /// Get formatted estimated time
  String get formattedTime {
    if (estimatedTime == Duration.zero) return 'Unknown';
    final minutes = estimatedTime.inMinutes;
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final remainingMinutes = minutes % 60;

    return '${hours}h ${remainingMinutes}min';
  }

  /// Check if file has been modified since creation
  bool get isModified => false;

  /// Get file extension
  String get extension {
    final dotIndex = filename.lastIndexOf('.');
    if (dotIndex == -1) return '';

    return filename.substring(dotIndex + 1).toLowerCase();
  }

  /// Check if this is a valid G-code file based on extension
  bool get isValidGCodeFile {
    const validExtensions = ['nc', 'gcode', 'tap', 'txt'];

    return validExtensions.contains(extension);
  }

  /// Whether [other] is this program: its name and its bytes. A
  /// controller-paced run opens its own copy, so the paths, the checksum
  /// and the status are left out.
  bool isSameProgramAs(GCodeFile other) =>
      filename.split('/').last == other.filename.split('/').last &&
      content == other.content;

  /// Get the base filename without extension
  String get baseName {
    final dotIndex = filename.lastIndexOf('.');
    if (dotIndex == -1) return filename;

    return filename.substring(0, dotIndex);
  }

  /// Calculate lines per minute for execution time estimation
  double get linesPerMinute {
    if (estimatedTime.inMinutes == 0) return 0;

    return lineCount / estimatedTime.inMinutes;
  }

  /// Factory method to create from file content
  static GCodeFile fromContent({
    required String filename,
    required String content,
    BoundingBox? boundingBox,
    Duration? estimatedTime,
    String? checksum,
    String? path,
    GCodeFileStatus? status,
  }) {
    final lines = content.split('\n');
    final nonEmptyLines = lines
        .where((line) => GCodeComments.strip(line).isNotEmpty)
        .length;

    return GCodeFile(
      filename: filename,
      content: content,
      lineCount: nonEmptyLines,
      estimatedTime: estimatedTime ?? Duration.zero,
      boundingBox:
          boundingBox ??
          BoundingBox.fromCoordinates(
            minX: 0,
            maxX: 0,
            minY: 0,
            maxY: 0,
            minZ: 0,
            maxZ: 0,
          ),
      sizeBytes: content.length,
      checksum: checksum,
      path: path,
      status: status ?? GCodeFileStatus.ready,
    );
  }

  @override
  String toString() {
    return 'GCodeFile($filename, $formattedSize, $lineCount lines, $formattedTime)';
  }
}
