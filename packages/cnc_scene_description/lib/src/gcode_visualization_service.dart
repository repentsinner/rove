import 'dart:math';

import 'package:gcode_core/gcode_core.dart';
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'frame_signature.dart';
import 'scene_layout_constants.dart';
import 'scene_theme.dart';
import 'semantic_types.dart';
import 'spindle_visualization_mode.dart';
import 'toolpath_segment_key.dart';

/// Map parser-layer [SpindleMode] to visualization-layer
/// [SpindleVisualizationMode] at the package boundary.
SpindleVisualizationMode? _toVisualization(SpindleMode? mode) => switch (mode) {
  null => null,
  SpindleMode.off => SpindleVisualizationMode.off,
  SpindleMode.clockwise => SpindleVisualizationMode.clockwise,
  SpindleMode.counterClockwise => SpindleVisualizationMode.counterClockwise,
};

/// Converts a G-code path to toolpath [LinePrimitive]s for rendering.
///
/// Each build reads the [ToolpathStyle] it is given and nothing else, so
/// two builds in one isolate with different styles do not affect each
/// other. Without a theme, lines take the [CncLayoutConstants] widths and
/// carry no color.
class GCodeVisualizationService {
  // ==================== Per-vertex color resolution ====================

  /// Minimum normalized feedrate (prevents invisible segments).
  static const _minNormalizedFeedRate = 0.1;

  /// Opacity for spindle-off segments.
  static const _spindleOffOpacity = 0.3;

  /// Minimum opacity for spindle-on segments.
  static const _minSpindleOnOpacity = 0.5;

  /// Resolve per-vertex color for a toolpath segment.
  ///
  /// Priority: violation → through-cut → feedrate/spindle encoding → the
  /// category's theme color. Returns null only when no theme is set (the
  /// renderer then uses the batch color).
  ///
  /// Every segment gets a color once a theme is set, so a batch that mixes
  /// in violation colors keeps its other segments' color, and a violation
  /// change rewrites colors without changing how the batch blends them.
  static SceneColor? _resolveVertexColor(
    ToolpathStyle style, {
    required LineCategory category,
    required bool isViolation,
    double? feedRate,
    SpindleVisualizationMode? spindleMode,
    double? spindleSpeed,
  }) {
    final theme = style.theme;
    if (theme == null) return null;

    if (isViolation) {
      return theme.colorOf(LineCategory.jobEnvelopeViolation);
    }

    if (category == LineCategory.throughCut) {
      return theme.colorOf(LineCategory.throughCut);
    }

    final ToolpathStyle(:maxFeedRate, :maxSpindleSpeed) = style;
    final feedrateActive = maxFeedRate > 0;
    final spindleActive = maxSpindleSpeed > 0;

    if (feedrateActive || spindleActive) {
      final (r, g, b) = feedrateActive
          ? _mapFeedRateColor(feedRate, maxFeedRate)
          : (1.0, 1.0, 1.0);
      final alpha = spindleActive
          ? _mapSpindleOpacity(spindleMode, spindleSpeed, maxSpindleSpeed)
          : 1.0;
      return SceneColor(r, g, b, alpha);
    }

    return theme.colorOf(category);
  }

  /// Map feedrate to a 4-stop perceptually ordered color ramp.
  ///
  /// Blue (slow) → Green → Yellow → Red (fast).
  /// Normalized feedrate = segment F / machine max velocity.
  static (double r, double g, double b) _mapFeedRateColor(
    double? feedRate,
    double maxFeedRate,
  ) {
    if (feedRate == null || maxFeedRate <= 0) return (1.0, 1.0, 1.0);

    final normalized = (feedRate / maxFeedRate).clamp(
      _minNormalizedFeedRate,
      1.0,
    );
    final t =
        (normalized - _minNormalizedFeedRate) / (1.0 - _minNormalizedFeedRate);

    double r, g, b;
    if (t < 0.333) {
      final s = t / 0.333;
      r = 0.0;
      g = s;
      b = 1.0 - s;
    } else if (t < 0.667) {
      final s = (t - 0.333) / 0.334;
      r = s;
      g = 1.0;
      b = 0.0;
    } else {
      final s = (t - 0.667) / 0.333;
      r = 1.0;
      g = 1.0 - s;
      b = 0.0;
    }

    return (r.clamp(0.0, 1.0), g.clamp(0.0, 1.0), b.clamp(0.0, 1.0));
  }

  /// Map spindle mode and speed to opacity.
  ///
  /// Off → 0.3, On → [0.5, 1.0] scaled by speed/maxSpeed.
  static double _mapSpindleOpacity(
    SpindleVisualizationMode? spindleMode,
    double? spindleSpeed,
    double maxSpindleSpeed,
  ) {
    if (spindleMode == null) return 1.0;
    if (spindleMode == SpindleVisualizationMode.off) return _spindleOffOpacity;
    if (maxSpindleSpeed <= 0 || spindleSpeed == null || spindleSpeed <= 0) {
      return 1.0;
    }
    final normalized = (spindleSpeed / maxSpindleSpeed).clamp(0.0, 1.0);
    return _minSpindleOnOpacity + normalized * (1.0 - _minSpindleOnOpacity);
  }

  /// Convert a G-code path to toolpath lines with command-index progress.
  ///
  /// Each line's [ToolpathSegmentKey.progressEnd] stores normalized
  /// command-index progress `(commandIndex + 1) / totalCommands` ∈ [0, 1].
  /// This matches the domain of the execution-progress uniform the caller
  /// supplies, so the shader can compare vertex progress against the cursor
  /// directly.
  ///
  /// When [violatingMotionIndices] is non-empty, segments whose motion
  /// command index is in the set have [ToolpathSegmentKey.isViolation] set.
  /// The renderer uses this to override per-vertex color with a violation
  /// tint.
  ///
  /// Only the segments whose two ends have [signature] are drawn, each
  /// axis in its own frame's coordinates (§spec:reference-frame-transforms).
  /// [frameSegments] sorts the segments by signature, and
  /// [generateFrameLines] draws the ones that span two.
  ///
  /// [style] gives the lines their widths and colors.
  static List<LinePrimitive> generateToolpathLines(
    GCodePath gcodePath, {
    ToolpathStyle style = const ToolpathStyle(),
    ThroughCutResult? throughCutResult,
    Set<int> violatingMotionIndices = const {},
    FrameSignature signature = FrameSignature.work,
  }) => _linesFrom(
    _generateSegments(
      gcodePath,
      throughCutResult,
      signature,
      _LineWidths(style.theme),
    ),
    gcodePath.motionCommands.length,
    violatingMotionIndices,
    style,
  );

  /// Sorts the segments the work frame does not draw by the frame
  /// signatures of their ends (§spec:reference-frame-transforms). A
  /// segment is named by the index of the motion command it ends at.
  ///
  /// A segment with an end at an unknown position is in no list, so it is
  /// not drawn.
  static ToolpathFrameSegments frameSegments(GCodePath gcodePath) {
    final machine = <int>[];
    final signatures = <FrameSignature, List<int>>{};
    final spanning = <int>[];
    var spansStart = false;
    final commands = gcodePath.motionCommands;
    for (var i = 1; i < commands.length; i++) {
      final start = FrameSignature.of(commands[i - 1]);
      final end = FrameSignature.of(commands[i]);
      if (!start.isKnown || !end.isKnown) continue;
      if (start != end) {
        spanning.add(i);
        spansStart =
            spansStart || start.hasStartRelative || end.hasStartRelative;
      } else if (start == FrameSignature.machine) {
        machine.add(i);
      } else if (start != FrameSignature.work) {
        (signatures[start] ??= []).add(i);
      }
    }
    for (final poi in gcodePath.pointsOfInterest) {
      for (final frames in [
        poi.frames,
        if (poi.intermediatePoint != null) poi.intermediateFrames,
      ]) {
        final signature = FrameSignature.placing(frames);
        if (signature != FrameSignature.work &&
            signature != FrameSignature.machine) {
          signatures[signature] ??= [];
        }
      }
    }

    return ToolpathFrameSegments(
      machine: machine,
      signatures: signatures,
      spanning: spanning,
      spansStart: spansStart,
    );
  }

  /// Converts the segments ending at the motion commands [commandIndices]
  /// to lines in machine coordinates. An axis in work coordinates is
  /// placed by [workOffset] and a start-relative axis by [startPosition];
  /// an axis `G53` named stays where it is.
  ///
  /// Each line carries the progress and violation tint of its command,
  /// like [generateToolpathLines], and the widths and colors of [style].
  static List<LinePrimitive> generateFrameLines(
    GCodePath gcodePath,
    Iterable<int> commandIndices, {
    ToolpathStyle style = const ToolpathStyle(),
    vm.Vector3? workOffset,
    vm.Vector3? startPosition,
    Set<int> violatingMotionIndices = const {},
  }) {
    final work = workOffset ?? vm.Vector3.zero();
    final start = startPosition ?? vm.Vector3.zero();
    final commands = gcodePath.motionCommands;
    final widths = _LineWidths(style.theme);
    vm.Vector3 placed(GCodeParserCommand command) =>
        command.position +
        FrameSignature.of(command).translation(workOffset: work, start: start);
    final segments = <GCodeSegment>[
      for (final i in commandIndices)
        ?_createSegmentFromCommand(
          commands[i],
          placed(commands[i - 1]),
          i,
          widths,
          end: placed(commands[i]),
        ),
    ];

    return _linesFrom(segments, commands.length, violatingMotionIndices, style);
  }

  /// The lines of [rawSegments], keyed for a program of [totalCommands]
  /// motion commands and colored in [style].
  static List<LinePrimitive> _linesFrom(
    List<GCodeSegment> rawSegments,
    int totalCommands,
    Set<int> violatingMotionIndices,
    ToolpathStyle style,
  ) {
    final lines = <LinePrimitive>[];

    // Join consecutive short segments to reduce visual artifacts and improve performance
    final segments = _joinShortSegments(rawSegments);

    for (final segment in segments) {
      // Command-index normalized progress for the execution cursor.
      final endProgress = totalCommands > 0
          ? ((segment.commandIndex + 1) / totalCommands).clamp(0.0, 1.0)
          : 0.0;
      final startProgress = totalCommands > 0
          ? (segment.commandIndex / totalCommands).clamp(0.0, 1.0)
          : 0.0;

      final isViolation = violatingMotionIndices.contains(segment.commandIndex);
      final color = _resolveVertexColor(
        style,
        category: segment.category,
        isViolation: isViolation,
        feedRate: segment.feedRate,
        spindleMode: _toVisualization(segment.spindleMode),
        spindleSpeed: segment.spindleSpeed,
      );

      if (segment.type == .line || segment.type == .rapidMove) {
        lines.add(
          LinePrimitive(
            start: segment.start,
            end: segment.end,
            widthPixels: segment.thickness,
            key: ToolpathSegmentKey(
              category: segment.category,
              progressStart: startProgress,
              progressEnd: endProgress,
              color: color,
              isViolation: isViolation,
            ),
          ),
        );
      } else if (segment.type == .arc) {
        // All sub-segments of one arc get the same progress value
        // (one command → one cursor step), so start and end are identical.
        final key = ToolpathSegmentKey(
          category: segment.category,
          progressEnd: endProgress,
          color: color,
          isViolation: isViolation,
        );
        for (final (start, end) in _tessellateArc(segment)) {
          lines.add(
            LinePrimitive(
              start: start,
              end: end,
              widthPixels: segment.thickness,
              key: key,
            ),
          );
        }
      }
    }

    return lines;
  }

  /// Generate path segments from G-code commands.
  ///
  /// When [throughCut] is provided, segments whose command index falls
  /// within the through-cut band receive [LineCategory.throughCut] instead
  /// of their default motion category. Only segments whose two ends have
  /// [signature] are generated, each as wide as [widths] gives its move.
  static List<GCodeSegment> _generateSegments(
    GCodePath gcodePath,
    ThroughCutResult? throughCut,
    FrameSignature signature,
    _LineWidths widths,
  ) {
    final segments = <GCodeSegment>[];
    GCodeParserCommand? previous;

    for (int i = 0; i < gcodePath.motionCommands.length; i++) {
      final command = gcodePath.motionCommands[i];

      if (previous != null &&
          signature.matches(previous) &&
          signature.matches(command)) {
        final isThroughCut =
            throughCut != null && throughCut.containsCommand(i);
        final segment = _createSegmentFromCommand(
          command,
          previous.position,
          i,
          widths,
          throughCut: isThroughCut,
        );
        if (segment != null) segments.add(segment);
      }

      previous = command;
    }

    return segments;
  }

  /// Create a segment from a G-code command.
  ///
  /// When [throughCut] is true, the segment receives [LineCategory.throughCut]
  /// regardless of its motion type (§spec:through-cut-depth-correction).
  /// [end] replaces the command's position for a segment placed in machine
  /// space.
  static GCodeSegment? _createSegmentFromCommand(
    GCodeParserCommand command,
    vm.Vector3 start,
    int index,
    _LineWidths widths, {
    bool throughCut = false,
    vm.Vector3? end,
  }) {
    final (moveCategory, segmentType) = switch (command.type) {
      .rapidMove => (LineCategory.rapidMove, GCodeSegmentType.rapidMove),
      .linearMove => (LineCategory.linearMove, GCodeSegmentType.line),
      .clockwiseArc => (LineCategory.clockwiseArc, GCodeSegmentType.arc),
      .counterClockwiseArc => (
        LineCategory.counterClockwiseArc,
        GCodeSegmentType.arc,
      ),
    };
    // A through-cut recolors the move but keeps its move's width.
    final thickness = widths.of(moveCategory);
    final segmentCategory = throughCut ? LineCategory.throughCut : moveCategory;

    final cmdCenter = command.center;

    return GCodeSegment(
      type: segmentType,
      start: start,
      end: end ?? command.position,
      center: cmdCenter != null ? start + cmdCenter : null,
      clockwise: command.type == .clockwiseArc,
      category: segmentCategory,
      thickness: thickness,
      id: 'gcode_segment_$index',
      commandIndex: index,
      feedRate: command.feedRate > 0 ? command.feedRate : null,
      spindleMode: command.spindleMode,
      spindleSpeed: command.spindleSpeed > 0 ? command.spindleSpeed : null,
    );
  }

  /// Tessellate an arc into multiple line segments
  static List<(vm.Vector3, vm.Vector3)> _tessellateArc(
    GCodeSegment arcSegment,
  ) {
    final center = arcSegment.center;
    if (center == null) return [];
    final startVector = arcSegment.start - center;
    final endVector = arcSegment.end - center;
    final radius = startVector.length;

    // Calculate arc angle
    final startAngle = atan2(startVector.y, startVector.x);
    double endAngle = atan2(endVector.y, endVector.x);

    // Handle angle wrapping for arc direction
    double totalAngle;
    if (arcSegment.clockwise) {
      if (endAngle > startAngle) endAngle -= 2 * pi;
      totalAngle = startAngle - endAngle;
    } else {
      if (endAngle < startAngle) endAngle += 2 * pi;
      totalAngle = endAngle - startAngle;
    }

    // Tessellate arc based on angle and radius
    final segments = max(8, (totalAngle.abs() * radius * 10).round());
    final angleStep = totalAngle / segments;

    final lineObjects = <(vm.Vector3, vm.Vector3)>[];

    for (int i = 0; i < segments; i++) {
      final currentAngle =
          startAngle + (arcSegment.clockwise ? -angleStep * i : angleStep * i);
      final nextAngle =
          startAngle +
          (arcSegment.clockwise ? -angleStep * (i + 1) : angleStep * (i + 1));

      final startZ = arcSegment.start.z;
      final zRange = arcSegment.end.z - startZ;
      final startPoint =
          center +
          vm.Vector3(
            radius * cos(currentAngle),
            radius * sin(currentAngle),
            startZ + zRange * (i / segments),
          );

      final endPoint =
          center +
          vm.Vector3(
            radius * cos(nextAngle),
            radius * sin(nextAngle),
            startZ + zRange * ((i + 1) / segments),
          );

      lineObjects.add((startPoint, endPoint));
    }

    return lineObjects;
  }

  /// Join consecutive short segments to reduce visual artifacts and improve performance
  static List<GCodeSegment> _joinShortSegments(List<GCodeSegment> segments) {
    const double shortSegmentThreshold =
        0.5; // Segments shorter than this will be candidates for joining
    const double maxJoinedLength =
        5.0; // Don't create segments longer than this

    final joinedSegments = <GCodeSegment>[];
    int i = 0;

    while (i < segments.length) {
      final currentSegment = segments[i];
      final currentLength = (currentSegment.end - currentSegment.start).length;

      // If this segment is long enough, keep it as-is
      if (currentLength >= shortSegmentThreshold) {
        joinedSegments.add(currentSegment);
        i++;
        continue;
      }

      // Try to join consecutive short segments of the same type
      final segmentsToJoin = <GCodeSegment>[currentSegment];
      double totalLength = currentLength;
      int j = i + 1;

      while (j < segments.length &&
          totalLength < maxJoinedLength &&
          segments[j].type == currentSegment.type &&
          segments[j].category == currentSegment.category) {
        final nextSegment = segments[j];
        final nextLength = (nextSegment.end - nextSegment.start).length;

        // Check if segments are connected (end of previous ≈ start of next)
        final connectionDistance =
            (segmentsToJoin.last.end - nextSegment.start).length;
        if (connectionDistance > 0.01) break; // Not connected

        segmentsToJoin.add(nextSegment);
        totalLength += nextLength;
        j++;

        // Stop if the next segment is already long enough
        if (nextLength >= shortSegmentThreshold) break;
      }

      // Create joined segment if we found multiple short segments to combine.
      // Joined segments take the last constituent's commandIndex.
      if (segmentsToJoin.length > 1) {
        final joinedSegment = GCodeSegment(
          type: currentSegment.type,
          start: segmentsToJoin.first.start,
          end: segmentsToJoin.last.end,
          category: currentSegment.category,
          thickness: currentSegment.thickness,
          id: '${currentSegment.id}_joined_${segmentsToJoin.length}',
          commandIndex: segmentsToJoin.last.commandIndex,
          feedRate: currentSegment.feedRate,
          spindleMode: currentSegment.spindleMode,
          spindleSpeed: currentSegment.spindleSpeed,
        );
        joinedSegments.add(joinedSegment);
      } else {
        // Keep original segment if no joining was possible
        joinedSegments.add(currentSegment);
      }

      i = j;
    }

    return joinedSegments;
  }
}

/// The segments of a program that are not drawn in its work frame, each
/// named by the index of the motion command it ends at.
final class ToolpathFrameSegments {
  const ToolpathFrameSegments({
    required this.machine,
    required this.signatures,
    required this.spanning,
    required this.spansStart,
  });

  /// No segment outside the work frame, as for a program not loaded.
  static const none = ToolpathFrameSegments(
    machine: [],
    signatures: {},
    spanning: [],
    spansStart: false,
  );

  /// Segments with both ends in machine coordinates, which no transform
  /// places.
  final List<int> machine;

  /// Segments whose two ends share a signature other than the work and
  /// machine ones, by that signature. Its translation places them. A
  /// signature that only a point of interest has holds no segment.
  final Map<FrameSignature, List<int>> signatures;

  /// Segments whose ends are in two known frames. They are drawn in
  /// machine coordinates, so a change of the work offset redraws them.
  final List<int> spanning;

  /// Whether a [spanning] segment has a start-relative end, so a change of
  /// the start position redraws it too.
  final bool spansStart;
}

/// Types of G-code path segments for rendering
enum GCodeSegmentType {
  line, // Linear movement (G0/G1)
  arc, // Arc movement (G2/G3)
  rapidMove, // Rapid positioning (G0)
}

/// A renderable segment from G-code
class GCodeSegment {
  final GCodeSegmentType type;
  final vm.Vector3 start;
  final vm.Vector3 end;
  final vm.Vector3? center; // Arc center (for arcs only)
  final bool clockwise; // Arc direction (for arcs only)
  final LineCategory category;
  final double thickness;
  final String id;

  /// Index into the original [GCodePath.motionCommands] list.
  /// Used for command-index normalized progress in the execution cursor.
  final int commandIndex;

  final double? feedRate; // Segment feedrate in mm/min
  final SpindleMode? spindleMode; // Spindle state at this segment
  final double? spindleSpeed; // Spindle speed in RPM
  const GCodeSegment({
    required this.type,
    required this.start,
    required this.end,
    this.center,
    this.clockwise = true,
    required this.category,
    this.thickness = 0.2,
    required this.id,
    this.commandIndex = 0,
    this.feedRate,
    this.spindleMode,
    this.spindleSpeed,
  });
}

/// The settings a toolpath build reads: the line theme and the machine
/// limits behind feedrate and spindle encoding.
///
/// Sent to the isolate that builds the toolpath, so [theme] has to be an
/// object that can cross an isolate boundary.
///
/// Two styles are equal when they hold the same theme instance and equal
/// limits, so a style serves as the key component of what was built in
/// it (§spec:memoized-derivations).
final class ToolpathStyle {
  const ToolpathStyle({
    this.theme,
    this.maxFeedRate = 0,
    this.maxSpindleSpeed = 0,
  });

  final CncSceneTheme? theme;

  /// The dominant axis's max rate in mm/min, which feedrate colors are
  /// normalized against. Zero turns feedrate encoding off.
  final double maxFeedRate;

  /// The max spindle RPM, which spindle opacity is normalized against.
  /// Zero turns spindle encoding off.
  final double maxSpindleSpeed;

  /// Returns this style with [theme].
  ToolpathStyle withTheme(CncSceneTheme? theme) => ToolpathStyle(
    theme: theme,
    maxFeedRate: maxFeedRate,
    maxSpindleSpeed: maxSpindleSpeed,
  );

  /// Returns this style with the limits [maxFeedRate] and
  /// [maxSpindleSpeed].
  ToolpathStyle withLimits({
    required double maxFeedRate,
    required double maxSpindleSpeed,
  }) => ToolpathStyle(
    theme: theme,
    maxFeedRate: maxFeedRate,
    maxSpindleSpeed: maxSpindleSpeed,
  );

  @override
  bool operator ==(Object other) =>
      other is ToolpathStyle &&
      identical(other.theme, theme) &&
      other.maxFeedRate == maxFeedRate &&
      other.maxSpindleSpeed == maxSpindleSpeed;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(theme), maxFeedRate, maxSpindleSpeed);
}

/// The width of each move category under one theme, resolved once per
/// category in a build. Every segment of a program asks, so a build
/// resolves each category's line style once.
final class _LineWidths {
  _LineWidths(this._theme);

  final CncSceneTheme? _theme;
  final Map<LineCategory, double> _widths = {};

  /// The width of a move in [category]: the theme's line style for it, or
  /// the layout default without a theme.
  double of(LineCategory category) => _widths[category] ??=
      _theme?.lineStyleOf(category).widthPixels ??
      (category == .rapidMove
          ? CncLayoutConstants.defaultRapidMoveThickness
          : CncLayoutConstants.defaultCuttingMoveThickness);
}
