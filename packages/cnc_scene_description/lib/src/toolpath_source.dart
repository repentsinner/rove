import 'dart:typed_data';

import 'package:gcode_core/gcode_core.dart';
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';

import 'frame_signature.dart';
import 'gcode_visualization_service.dart';

/// A parsed program, named here so the renderer can hold one without
/// depending on the parser.
typedef ParsedToolpathProgram = GCodePath;

/// The program a toolpath is built from: its text, the modes its parse
/// starts in, and the frame signature whose segments it draws.
///
/// The renderer's worker parses the text itself, so the parsed program
/// never crosses the isolate boundary (§spec:off-isolate-geometry). A
/// string is immutable, so the text reaches another isolate of the same
/// group without a copy, whereas a parsed program is copied object by
/// object.
///
/// The renderer prepares the program by parsing it, and builds its lines
/// from the parse and a [ToolpathInputs].
final class ToolpathProgram
    implements LineProgram<ParsedToolpathProgram, ToolpathInputs> {
  const ToolpathProgram({
    required this.text,
    required this.startDistanceMode,
    required this.startUnits,
    this.signature = FrameSignature.work,
  });

  /// The program's G-code.
  final String text;

  /// The distance mode the parse starts in.
  final DistanceMode startDistanceMode;

  /// The units the parse starts in.
  final UnitMode startUnits;

  /// The frame signature whose segments the toolpath draws
  /// (§spec:reference-frame-transforms). The renderer's worker keeps the
  /// program of each category and builds from it, so the signature travels
  /// with the program.
  final FrameSignature signature;

  /// Returns this program drawing the segments of [signature].
  ToolpathProgram withSignature(FrameSignature signature) => ToolpathProgram(
    text: text,
    startDistanceMode: startDistanceMode,
    startUnits: startUnits,
    signature: signature,
  );

  /// Parse [text] in the start modes. Work that scales with the program,
  /// meant for a background isolate.
  ParsedToolpathProgram parse() => GCodeParser(
    startDistanceMode: startDistanceMode,
    startUnits: startUnits,
  ).parseString(text);

  @override
  ParsedToolpathProgram prepare() => parse();

  /// Returns the toolpath lines of [parsed], the parse of this program, for
  /// [inputs], as [ToolpathSource.segmentsOf] derives them in [signature].
  @override
  List<LinePrimitive> build(
    ParsedToolpathProgram parsed,
    ToolpathInputs inputs,
  ) => ToolpathSource.segmentsOf(
    parsed,
    style: inputs.style,
    violatingMotionIndices: inputs.violatingMotionIndices.toSet(),
    signature: signature,
  );

  // String equality returns at once for the same instance, which is the
  // common case: one load's text, parsed again in other start modes.
  @override
  bool operator ==(Object other) =>
      other is ToolpathProgram &&
      other.startDistanceMode == startDistanceMode &&
      other.startUnits == startUnits &&
      other.signature == signature &&
      other.text == text;

  // The length rather than the text's hash, which reads every character.
  @override
  int get hashCode =>
      Object.hash(text.length, startDistanceMode, startUnits, signature);
}

/// What a toolpath's lines are built with besides its program: the
/// visualization style and the motion commands that violate the work
/// envelope.
final class ToolpathInputs {
  const ToolpathInputs({
    required this.style,
    required this.violatingMotionIndices,
  });

  final ToolpathStyle style;

  /// The violating motion indices as an [Int32List], which crosses to the
  /// renderer's worker as one block rather than as boxed integers.
  final Int32List violatingMotionIndices;
}

/// What a toolpath's geometry is built from: the program, the motion
/// commands that violate the work envelope, and the visualization style in
/// effect.
///
/// A scene category carries the source as one of its elements rather than
/// the toolpath's line primitives, so the renderer can build the geometry
/// on a background isolate (§spec:off-isolate-geometry).
final class ToolpathSource
    extends ProgramLinesElement<ParsedToolpathProgram, ToolpathInputs> {
  const ToolpathSource({
    required this.program,
    required this.style,
    this.violatingMotionIndices = const {},
  });

  @override
  final ToolpathProgram program;
  final ToolpathStyle style;

  @override
  ToolpathInputs get inputs => ToolpathInputs(
    style: style,
    violatingMotionIndices: Int32List.fromList(violatingMotionIndices.toList()),
  );

  /// The frame signature whose segments this toolpath draws, its
  /// program's.
  FrameSignature get signature => program.signature;

  /// Motion command indices whose segments are tinted as violations
  /// (§spec:work-envelope-protection).
  final Set<int> violatingMotionIndices;

  /// Derive the toolpath's lines from [parsed], the parse of [program], each
  /// keyed by a `ToolpathSegmentKey`: through-cut detection, segment
  /// derivation, and arc tessellation. Work that scales with the program,
  /// meant for a background isolate.
  ///
  /// Derives on this isolate from [violatingMotionIndices] directly, rather
  /// than through [inputs], which packs them for the crossing to a worker.
  List<LinePrimitive> buildSegments(ParsedToolpathProgram parsed) => segmentsOf(
    parsed,
    style: style,
    violatingMotionIndices: violatingMotionIndices,
    signature: signature,
  );

  /// The toolpath lines of [parsed] in [style], with the segments of
  /// [violatingMotionIndices] tinted, as [buildSegments] derives them.
  /// Only the segments of [signature] are drawn.
  static List<LinePrimitive> segmentsOf(
    ParsedToolpathProgram parsed, {
    required ToolpathStyle style,
    Set<int> violatingMotionIndices = const {},
    FrameSignature signature = FrameSignature.work,
  }) => GCodeVisualizationService.generateToolpathLines(
    parsed,
    style: style,
    throughCutResult: ThroughCutDetector.detect(parsed),
    violatingMotionIndices: violatingMotionIndices,
    signature: signature,
  );
}
