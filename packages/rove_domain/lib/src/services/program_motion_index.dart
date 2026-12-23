import 'package:gcode_core/gcode_core.dart' show GCodePath;

/// A mapping from file line index (0-based) to 0-based motion command
/// index, with the program's total motion command count.
///
/// A non-motion line carries the index of the nearest preceding motion
/// command, or -1 before the first one. The execution cursor uses the
/// mapping to align a reported line with motion-command progress.
typedef MotionIndex = ({Map<int, int> byFileLine, int totalMotionCommands});

/// Builds the [MotionIndex] over every one of [lineCount] file lines.
///
/// For a controller that reports the executing file line directly. The
/// moves are [path]'s, the parse the scene draws, so a line maps to the
/// segment the scene draws for it.
MotionIndex motionIndexByFileLine(GCodePath path, int lineCount) =>
    _index(path, List.generate(lineCount, (i) => i));

/// Builds the [MotionIndex] over the executable lines only.
///
/// [fileLineIndices] gives each executable command's file line index, in
/// command order. Lines that are not commands (comments, blanks) have no
/// entry.
MotionIndex motionIndexByCommand(GCodePath path, List<int> fileLineIndices) =>
    _index(path, fileLineIndices);

MotionIndex _index(GCodePath path, List<int> fileLineIndices) {
  final commands = path.motionCommands;
  final mapping = <int, int>{};
  var motionIndex = -1;
  for (final fileLine in fileLineIndices) {
    // A command's line number is 1-based, a file line index 0-based.
    while (motionIndex + 1 < commands.length &&
        commands[motionIndex + 1].lineNumber - 1 <= fileLine) {
      motionIndex++;
    }
    mapping[fileLine] = motionIndex;
  }
  return (
    byFileLine: Map<int, int>.unmodifiable(mapping),
    totalMotionCommands: commands.length,
  );
}

/// The number of lines the controller numbers in [lines].
///
/// Drops the empty element a trailing newline appends: the controller
/// numbers lines 1..N and never reports a line after the final newline.
int reportedLineCount(List<String> lines) =>
    lines.isNotEmpty && lines.last.isEmpty ? lines.length - 1 : lines.length;
