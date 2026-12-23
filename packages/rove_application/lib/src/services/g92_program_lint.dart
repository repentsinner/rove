import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show GCodeComments;

/// Scan G-code content for G92 usage and return a UserTask if found.
///
/// G92 applies a global coordinate offset across all work coordinate
/// systems. Modern post-processors should use `G10 L20` instead, which
/// sets the WCS origin for a single coordinate system without side
/// effects on other slots.
///
/// Returns an informational UserTask when G92 is detected, or null
/// if the program is clean.
UserTask? lintG92Usage({required String content, String? filename}) {
  final lines = content.split('\n');
  final g92Lines = <int>[];

  for (var i = 0; i < lines.length; i++) {
    final line = GCodeComments.strip(lines[i]).toUpperCase();
    if (line.isEmpty) continue;

    // Match G92 but not G92.1 (clear) or G92.2/G92.3 (save/restore).
    // G92 followed by axis words is the coordinate offset command.
    if (_g92Pattern.hasMatch(line)) {
      g92Lines.add(i + 1); // 1-indexed for display
    }
  }

  if (g92Lines.isEmpty) return null;

  final programLabel = filename ?? 'The program';
  final lineList = g92Lines.take(5).map((n) => 'line $n').join(', ');
  final suffix = g92Lines.length > 5 ? ' and ${g92Lines.length - 5} more' : '';

  return UserTask(
    id: UserTaskIds.programLintG92Usage,
    type: UserTaskType.info,
    source: UserTaskSource.fileManager,
    title: 'G92 Usage Detected',
    description:
        '$programLabel uses G92 ($lineList$suffix). '
        'G92 applies a global offset across all work coordinate systems '
        'and persists between programs. Consider updating the '
        'post-processor to use G10 L20, which sets the WCS origin for '
        'a single coordinate system without side effects.',
    payload: ProgramLinesPayload(lineNumbers: g92Lines),
    defaultAction: dismissAction,
  );
}

/// Match G92 with optional axis words, but not G92.1, G92.2, G92.3.
final _g92Pattern = RegExp(r'\bG92\b(?!\.)');
