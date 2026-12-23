import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

// Re-export domain event types for existing consumers
export 'package:rove_domain/rove_domain.dart'
    show
        GCodeProcessingEvent,
        GCodeProcessingStarted,
        GCodeProcessingParsing,
        GCodeProcessingCompleted,
        GCodeProcessingFailed,
        GCodeProcessingCleared,
        GCodeParseKey;

/// Central G-code processing engine that manages the pipeline between
/// file selection and various consumers (scene manager, CNC connection, etc.)
final _log = Logger('GCodeProcessor');

/// Reads a program's text into its toolpath, starting in
/// [startDistanceMode] and [startUnits].
typedef GCodeParse =
    GCodePath Function(
      String content,
      DistanceMode startDistanceMode,
      UnitMode startUnits,
    );

/// A failed read: what went wrong and where.
typedef _Failure = ({Object error, StackTrace stackTrace});

class GCodeProcessor implements GCodeProcessingService {
  /// [parse] reads a program's text into its toolpath, starting in the
  /// given distance mode and units. It defaults to [GCodeParser]; a test
  /// hands in a parser that fails.
  GCodeProcessor({GCodeParse? parse}) : _parse = parse ?? _parseWithParser;

  final GCodeParse _parse;

  static GCodePath _parseWithParser(
    String content,
    DistanceMode startDistanceMode,
    UnitMode startUnits,
  ) => GCodeParser(
    startDistanceMode: startDistanceMode,
    startUnits: startUnits,
  ).parseString(content);

  /// The modes a controller holds after power-on, which a load parses in.
  static const _powerOn = GCodeModalState();

  // Current processing state
  GCodeFile? _currentFile;
  GCodePath? _currentParsedData;
  bool _isProcessing = false;

  /// The modes [_currentParsedData] starts in.
  DistanceMode _startDistanceMode = _powerOn.distanceMode;
  UnitMode _startUnits = _powerOn.units;

  // Stream controllers for notifying consumers
  final StreamController<GCodeProcessingEvent> _eventController =
      StreamController<GCodeProcessingEvent>.broadcast();

  // Getters for current state
  @override
  GCodeFile? get currentFile => _currentFile;
  @override
  GCodePath? get currentParsedData => _currentParsedData;
  @override
  GCodeParseKey? get currentParseKey => switch (_currentFile) {
    null => null,
    final file => GCodeParseKey(
      program: file,
      startDistanceMode: _startDistanceMode,
      startUnits: _startUnits,
    ),
  };
  @override
  bool get isProcessing => _isProcessing;
  @override
  Stream<GCodeProcessingEvent> get events => _eventController.stream;

  /// Process a selected G-code file
  @override
  Future<void> processFile(GCodeFile file) async {
    if (_isProcessing) {
      _log.warning('G-code processor is already processing a file');

      return;
    }

    _isProcessing = true;
    _currentFile = file;
    _startDistanceMode = _powerOn.distanceMode;
    _startUnits = _powerOn.units;

    _eventController.add(GCodeProcessingEvent.started(file));
    _log.info('Starting G-code processing for: ${file.filename}');

    final _Failure? failure;
    try {
      if (file.content.isEmpty) {
        final error = GCodeProcessingException(
          'No content available for: ${file.filename}',
        );
        _log.severe('G-code processing failed', error);
        failure = _fail(file, error, StackTrace.current);
      } else {
        _log.info('Parsing G-code content: ${file.filename}');
        failure = _parseAndReport(file);
      }
    } finally {
      _isProcessing = false;
    }

    switch (failure) {
      case null:
        return;
      case (error: final Exception error, :final stackTrace):
        Error.throwWithStackTrace(error, stackTrace);
      case (:final error, stackTrace: _):
        throw GCodeProcessingException('G-code parser fault: $error');
    }
  }

  @override
  void reparse({
    required DistanceMode startDistanceMode,
    required UnitMode startUnits,
  }) {
    final file = _currentFile;
    if (_isProcessing || file == null || _currentParsedData == null) return;
    if (startDistanceMode == _startDistanceMode && startUnits == _startUnits) {
      return;
    }

    _startDistanceMode = startDistanceMode;
    _startUnits = startUnits;
    _log.info(
      'G-code parsed again in the controller modes: '
      '${startDistanceMode.name} ${startUnits.name}',
    );
    _parseAndReport(file);
  }

  /// Parses [file] in the current start modes and reports the parse as a
  /// completed processing, or the failure as a failed one. Both the start
  /// and the result carry the parse's key, so a consumer can tell a result
  /// a newer parse superseded (§spec:memoized-derivations).
  _Failure? _parseAndReport(GCodeFile file) {
    final key = GCodeParseKey(
      program: file,
      startDistanceMode: _startDistanceMode,
      startUnits: _startUnits,
    );
    _eventController.add(GCodeProcessingEvent.parsing(key));
    try {
      final parsedData = _parse(file.content, _startDistanceMode, _startUnits);
      _currentParsedData = parsedData;

      _log.info('G-code parsing completed:');
      _log.info('- Total operations: ${parsedData.totalOperations}');
      _log.info(
        '- Bounds: ${parsedData.bounds.minBounds} to ${parsedData.bounds.maxBounds}',
      );

      if (parsedData.totalOperations == 0) {
        throw const GCodeProcessingException(
          'No valid G-code operations found in file',
        );
      }

      _eventController.add(
        GCodeProcessingEvent.completed(parsedData, key: key),
      );
      _log.info('G-code processing completed successfully');
      return null;
    } on Exception catch (error, stackTrace) {
      _log.severe('G-code processing failed', error);
      return _fail(file, error, stackTrace);
    } on Object catch (error, stackTrace) {
      // A parser fault leaves a program that cannot be read. Reporting it
      // as a failed read keeps validation and the start gate on the file.
      _log.severe('G-code parser fault', error, stackTrace);
      return _fail(file, error, stackTrace);
    }
  }

  _Failure _fail(GCodeFile file, Object error, StackTrace stackTrace) {
    _currentParsedData = null;
    _eventController.add(GCodeProcessingEvent.failed(file, '$error'));
    return (error: error, stackTrace: stackTrace);
  }

  /// Clear the current file and parsed data
  @override
  void clearCurrentFile() {
    if (_isProcessing) {
      _log.warning('Cannot clear file while processing');

      return;
    }

    final previousFile = _currentFile;
    _currentFile = null;
    _currentParsedData = null;

    if (previousFile != null) {
      _eventController.add(GCodeProcessingEvent.cleared(previousFile));
      _log.info('Cleared current G-code file: ${previousFile.filename}');
    }
  }

  /// Get estimated processing time for visualization
  Duration getEstimatedVisualizationTime() {
    final parsedData = _currentParsedData;
    if (parsedData == null) return Duration.zero;

    // Rough estimate: 1ms per operation for visualization generation
    final operations = parsedData.totalOperations;

    return Duration(milliseconds: operations);
  }

  /// Check if the processor has a valid file ready for consumption
  @override
  bool get hasValidFile =>
      _currentFile != null && _currentParsedData != null && !_isProcessing;

  /// Dispose of resources
  void dispose() {
    _eventController.close();
  }
}

/// Exception thrown during G-code processing
class GCodeProcessingException implements Exception {
  final String message;

  const GCodeProcessingException(this.message);

  @override
  String toString() => 'GCodeProcessingException: $message';
}
