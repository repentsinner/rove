import 'package:rove_domain/rove_domain.dart';

/// Implementation of GCodeProcessorRepository that bridges to existing GCodeProcessor
///
/// This implementation follows the Strangler Fig pattern by bridging the domain
/// repository interface to the existing GCodeProcessor singleton, maintaining
/// compatibility while providing clean domain abstractions.
class GCodeProcessorRepositoryImpl implements GCodeProcessorRepository {
  final GCodeProcessingService _processor;

  GCodeProcessorRepositoryImpl(this._processor);

  @override
  Future<bool> processFile(GCodeFile file) async {
    try {
      await _processor.processFile(file);

      return true;
    } on Exception catch (_) {
      // Log error but return false instead of throwing
      return false;
    }
  }

  @override
  Future<bool> clearCurrentFile() async {
    try {
      _processor.clearCurrentFile();

      return true;
    } on Exception catch (_) {
      // Log error but return false instead of throwing
      return false;
    }
  }

  @override
  Future<GCodeFile?> getCurrentFile() async {
    return _processor.currentFile;
  }

  @override
  Future<bool> isProcessing() async {
    return _processor.isProcessing;
  }

  @override
  Future<double?> getProcessingProgress() async {
    // The existing processor doesn't provide progress tracking
    // Return null to indicate progress is not available
    return null;
  }

  @override
  Stream<bool> getProcessingStateStream() {
    return _processor.events
        .map(
          (event) =>
              event is GCodeProcessingStarted ||
              event is GCodeProcessingParsing,
        )
        .distinct();
  }

  @override
  Stream<GCodeFile?> getCurrentFileStream() {
    return _processor.events.map((event) {
      // A parse a newer one superseded names no current file.
      if (event case GCodeProcessingCompleted(
        :final key,
      ) when key == _processor.currentParseKey) {
        return key.program;
      } else if (event is GCodeProcessingCleared) {
        return null;
      }

      return _processor.currentFile;
    }).distinct();
  }

  bool get hasValidFile => _processor.hasValidFile;

  GCodeFile? get currentFile => _processor.currentFile;
}
