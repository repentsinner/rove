import 'dart:math' as math;

import 'package:cnc_scene_description/cnc_scene_description.dart';

/// The entries of one callout that labels several coincident points
/// (§spec:coincident-callouts), and the text it shows for a run's cursor.
///
/// A stack shows at most [CncLayoutConstants.calloutStackMaxLines] lines:
/// its [fixed] entries, then its [program] entries. A stack with more
/// entries ends in a line counting those left out, and the program entries
/// it shows follow the execution cursor, so its text is live.
class CalloutStack {
  const CalloutStack({
    required this.id,
    required this.fixed,
    required this.program,
  });

  /// Id of the callout that draws the stack.
  final String id;

  /// Labels of the entries that are not in the program, in the order the
  /// scene lists them.
  final List<String> fixed;

  /// The program entries in program-line order, each with its 1-based
  /// file line.
  final List<({int line, String label})> program;

  static const _maxLines = CncLayoutConstants.calloutStackMaxLines;

  /// Number of program entries an elided stack shows.
  int get _room => math.max(0, _maxLines - 1 - fixed.length);

  /// Whether the stack elides entries, so its text follows the cursor.
  bool get isLive => fixed.length + program.length > _maxLines;

  /// The text with no run: its first program entries.
  String get firstText => texts.first;

  /// Every text the stack can show, the text with no run first.
  List<String> get texts => [
    if (!isLive)
      _textFrom(0)
    else
      for (var start = 0; start <= program.length - _room; start++)
        _textFrom(start),
  ];

  /// The text with the cursor on 1-based file [line], or with no run when
  /// null: the program entries at or after [line].
  ///
  /// Once the run has passed every program entry, the stack shows its last
  /// ones.
  String textAt(int? line) {
    if (line == null) return _textFrom(0);
    final next = program.indexWhere((entry) => entry.line >= line);

    return _textFrom(next < 0 ? program.length : next);
  }

  /// The text with the program entries shown from [start], held so they
  /// never run past the last.
  String _textFrom(int start) {
    final labels = [for (final entry in program) entry.label];
    if (!isLive) return [...fixed, ...labels].join('\n');

    final shownFixed = fixed.take(_maxLines - 1);
    final first = math.min(start, program.length - _room);
    final shown = labels.skip(first).take(_room);
    final hidden =
        fixed.length + program.length - shownFixed.length - shown.length;

    return [...shownFixed, ...shown, '+$hidden more'].join('\n');
  }
}
