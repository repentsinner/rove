import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'gcode_modal_state.dart';
import 'gcode_parser.dart';
import 'point_of_interest.dart';

/// A contiguous section of a G-code program executed with one tool.
///
/// Spans from program start (or M6 tool change) to the next M6
/// (or program end). Carries the tool number, line range, associated
/// points of interest, and cumulative time bounds.
@immutable
class ToolSection extends Equatable {
  /// Active tool number for this section.
  final int toolNumber;

  /// 1-based inclusive start line in the G-code file.
  final int startLine;

  /// 1-based inclusive end line in the G-code file.
  final int endLine;

  /// Points of interest within this section's line range.
  final List<PointOfInterest> pointsOfInterest;

  /// Cumulative machining time at the start of this section (seconds).
  final double startTimeSeconds;

  /// Cumulative machining time at the end of this section (seconds).
  final double endTimeSeconds;

  const ToolSection({
    required this.toolNumber,
    required this.startLine,
    required this.endLine,
    required this.pointsOfInterest,
    required this.startTimeSeconds,
    required this.endTimeSeconds,
  });

  /// Duration of this section in seconds.
  double get durationSeconds => endTimeSeconds - startTimeSeconds;

  /// Number of lines in this section (inclusive).
  int get lineCount => endLine - startLine + 1;

  @override
  List<Object?> get props => [
    toolNumber,
    startLine,
    endLine,
    pointsOfInterest,
    startTimeSeconds,
    endTimeSeconds,
  ];

  @override
  String toString() =>
      'ToolSection(T$toolNumber, lines $startLine..$endLine, '
      '${durationSeconds.toStringAsFixed(1)}s)';
}

/// Segment a parsed [GCodePath] into [ToolSection]s.
///
/// Each section spans from program start (or an M6 tool change line)
/// to the next M6 (or program end). The tool number comes from
/// [GCodeModalState] snapshots built from the raw lines.
///
/// [totalLines] is the total number of lines in the G-code file.
/// Required because [GCodePath] does not carry lines that produce
/// neither motion commands nor points of interest (e.g. M30).
///
/// Returns an empty list if the path has no motion commands and no
/// points of interest (empty or comment-only programs).
List<ToolSection> segmentToolSections(
  GCodePath path, {
  required int totalLines,
}) {
  if (path.motionCommands.isEmpty && path.pointsOfInterest.isEmpty) {
    return [];
  }

  final maxLine = totalLines;
  if (maxLine == 0) return [];

  // Find M6 tool-change POI line numbers.
  final m6Lines = <int>[];
  for (final poi in path.pointsOfInterest) {
    if (poi.type == PointOfInterestType.toolChange) {
      m6Lines.add(poi.lineIndex);
    }
  }

  // Build section boundaries. Each boundary is the start line of a section.
  // The first section always starts at line 1.
  final sectionStarts = <int>[1];
  for (final m6Line in m6Lines) {
    // If the M6 is on line 1, it doesn't create a preceding section.
    if (m6Line > 1 && !sectionStarts.contains(m6Line)) {
      sectionStarts.add(m6Line);
    }
  }
  sectionStarts.sort();

  // If the only content is an M6 on line 1, the section starts at 1.
  // Deduplicate: if line 1 has an M6, collapse the initial section.
  if (m6Lines.contains(1) && sectionStarts.first == 1) {
    // The M6 on line 1 means the first section starts at line 1 with
    // the tool from that M6. No preceding default-tool section.
  }

  // Build modal state snapshots to determine tool numbers.
  // We need the raw lines, but GCodePath doesn't carry them.
  // Instead, extract tool numbers from POIs: an M6 POI's tool number
  // comes from the T word on the same line. We use GCodeModalStateTracker
  // indirectly — the POIs carry the rawLine, and we can parse T words.
  //
  // Strategy: walk M6 POIs in order. Each M6 sets the tool number for
  // the section that starts at that M6's line. Sections before the first
  // M6 use tool 0 (default).

  final m6ToolNumbers = <int, int>{}; // line -> tool number
  for (final poi in path.pointsOfInterest) {
    if (poi.type == PointOfInterestType.toolChange) {
      m6ToolNumbers[poi.lineIndex] = _parseToolNumber(poi.rawLine);
    }
  }

  // Resolve tool number per section.
  // Walk sections in order. A section starting at an M6 line uses that
  // M6's tool number. Otherwise, inherit from the previous section.
  final sections = <ToolSection>[];
  int currentTool = 0;

  for (int i = 0; i < sectionStarts.length; i++) {
    final start = sectionStarts[i];
    final end = (i + 1 < sectionStarts.length)
        ? sectionStarts[i + 1] - 1
        : maxLine;

    // Update tool number if this section starts at an M6 line.
    if (m6ToolNumbers.containsKey(start)) {
      currentTool = m6ToolNumbers[start]!;
    }

    // Collect POIs within this section's line range.
    final sectionPois = path.pointsOfInterest
        .where((poi) => poi.lineIndex >= start && poi.lineIndex <= end)
        .toList();

    sections.add(
      ToolSection(
        toolNumber: currentTool,
        startLine: start,
        endLine: end,
        pointsOfInterest: sectionPois,
        // Time data not yet available from GCodePath; default to 0.
        startTimeSeconds: 0.0,
        endTimeSeconds: 0.0,
      ),
    );
  }

  return sections;
}

/// Parse the T word from a raw G-code line. Returns 0 if not found.
int _parseToolNumber(String rawLine) {
  final upper = rawLine.toUpperCase();
  final regex = RegExp(r'T(\d+)');
  final match = regex.firstMatch(upper);
  if (match != null) {
    return int.tryParse(match.group(1)!) ?? 0;
  }
  return 0;
}
