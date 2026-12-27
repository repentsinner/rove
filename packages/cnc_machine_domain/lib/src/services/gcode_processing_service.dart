import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

import '../entities/gcode_file.dart';

/// Domain interface for G-code file processing.
///
/// Abstracts the processing pipeline so infrastructure can depend on
/// this interface rather than the concrete application-layer processor.
abstract class GCodeProcessingService {
  GCodeFile? get currentFile;

  /// The parse of the current program in its current start modes, or null
  /// while that parse is in flight, after it failed, and with no program.
  GCodePath? get currentParsedData;

  /// Returns the key of the parse started last for the current program, or
  /// null while no program is loaded.
  ///
  /// A parse result carries the key it was started with. A result whose key
  /// differs from this one is superseded (§spec:memoized-derivations).
  GCodeParseKey? get currentParseKey;
  bool get isProcessing;
  bool get hasValidFile;
  Stream<GCodeProcessingEvent> get events;

  /// Makes [file] the current program and parses it. The future completes
  /// when the parse ends, and throws when the program could not be read. A
  /// newer program, a clear or other start modes supersede the parse, and
  /// then it reports nothing and the future completes.
  Future<void> processFile(GCodeFile file);
  void clearCurrentFile();

  /// Parses the current program again, starting in [startDistanceMode] and
  /// [startUnits], and reports the new parse as a completed processing when
  /// it ends. [currentParseKey] names the new parse from the call on.
  ///
  /// A program is parsed on load in the power-on modes. One that assumes
  /// the controller's modes is parsed again in them, so the scene and the
  /// envelope check read one parse (§spec:work-envelope-protection). Does
  /// nothing when the current parse, or the one in flight, already starts in
  /// these modes, or when the program could not be read.
  void reparse({
    required DistanceMode startDistanceMode,
    required UnitMode startUnits,
  });
}

/// The inputs a parse of a program reads: the program value and the modes
/// the parse starts in (§spec:memoized-derivations).
///
/// Keys compare the program by identity, so a program read again is another
/// key, and the start modes by value.
@immutable
final class GCodeParseKey {
  /// Names the parse of [program] starting in [startDistanceMode] and
  /// [startUnits].
  const GCodeParseKey({
    required this.program,
    required this.startDistanceMode,
    required this.startUnits,
  });

  /// The program value the parse reads.
  final GCodeFile program;

  /// The distance mode the parse starts in.
  final DistanceMode startDistanceMode;

  /// The units the parse starts in.
  final UnitMode startUnits;

  @override
  bool operator ==(Object other) =>
      other is GCodeParseKey &&
      identical(other.program, program) &&
      other.startDistanceMode == startDistanceMode &&
      other.startUnits == startUnits;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(program), startDistanceMode, startUnits);

  @override
  String toString() =>
      'GCodeParseKey(${program.filename}, '
      '${startDistanceMode.name}, ${startUnits.name})';
}

/// Events emitted during G-code processing.
sealed class GCodeProcessingEvent {
  final GCodeFile file;

  const GCodeProcessingEvent(this.file);

  factory GCodeProcessingEvent.started(GCodeFile file) = GCodeProcessingStarted;
  factory GCodeProcessingEvent.parsing(GCodeParseKey key) =
      GCodeProcessingParsing;
  factory GCodeProcessingEvent.completed(
    GCodePath parsedData, {
    required GCodeParseKey key,
  }) = GCodeProcessingCompleted;
  factory GCodeProcessingEvent.failed(GCodeFile file, String error) =
      GCodeProcessingFailed;
  factory GCodeProcessingEvent.cleared(GCodeFile file) = GCodeProcessingCleared;
}

final class GCodeProcessingStarted extends GCodeProcessingEvent {
  GCodeProcessingStarted(super.file);
}

/// A parse has started from [key]. A program is parsed on load and again
/// when its start modes change.
final class GCodeProcessingParsing extends GCodeProcessingEvent {
  GCodeProcessingParsing(this.key) : super(key.program);

  /// The inputs the parse reads.
  final GCodeParseKey key;
}

/// A parse has finished with [parsedData], read from [key].
final class GCodeProcessingCompleted extends GCodeProcessingEvent {
  final GCodePath parsedData;

  /// The inputs the parse was started with.
  final GCodeParseKey key;

  GCodeProcessingCompleted(this.parsedData, {required this.key})
    : super(key.program);
}

final class GCodeProcessingFailed extends GCodeProcessingEvent {
  final String error;

  GCodeProcessingFailed(super.file, this.error);
}

final class GCodeProcessingCleared extends GCodeProcessingEvent {
  GCodeProcessingCleared(super.file);
}
