import 'fusion_units.dart';

/// A single segment of a tool holder profile.
///
/// Segments stack bottom-to-top. Each segment is a truncated cone
/// (or cylinder when diameters are equal).
class HolderSegment {
  /// Vertical extent of this segment, in mm.
  final double height;

  /// Diameter at the bottom of this segment, in mm.
  final double lowerDiameter;

  /// Diameter at the top of this segment, in mm.
  final double upperDiameter;

  const HolderSegment({
    required this.height,
    required this.lowerDiameter,
    required this.upperDiameter,
  });
}

/// An opening in the holder's base: the front bore of a collet nut,
/// whose floor is the collet's front face.
class HolderBore {
  /// Diameter of the opening, in mm.
  final double diameter;

  /// Depth of the floor above the holder base, in mm.
  final double depth;

  const HolderBore({required this.diameter, required this.depth});
}

/// Parametric tool holder definition.
///
/// Parsed from the Fusion tool library JSON `holder` object which
/// contains an ordered `segments` array, stacked upward from the holder
/// base, the surface a tool's `LB` is measured from.
class HolderDefinition {
  /// Segments from the holder base upward, in mm.
  final List<HolderSegment> segments;

  final double? _gaugeLength;

  /// The opening in the base; null for a solid base.
  final HolderBore? bore;

  /// Whether the segments above the gauge line wrap the spindle's nose
  /// instead of sitting inside the spindle, as a collet nut's body wraps
  /// the threaded nose it screws onto.
  final bool wrapsSpindleNose;

  /// Diameter of the spindle nose this holder seats on, in mm, when the
  /// holder sets it: a collet nut's thread, which the nose carries. Null
  /// leaves the nose to the caller.
  final double? noseDiameter;

  /// The ER collet size this holder takes, such as 16 for ER16; null when
  /// unknown, as for a Fusion holder, whose data does not record it.
  final int? colletSize;

  const HolderDefinition({
    required this.segments,
    double? gaugeLength,
    this.bore,
    this.wrapsSpindleNose = false,
    this.noseDiameter,
    this.colletSize,
  }) : _gaugeLength = gaugeLength;

  /// Height of the gauge line above the holder base, in mm.
  ///
  /// The gauge line seats against the spindle reference; segments above
  /// it sit inside the spindle. Defaults to the total segment height.
  double get gaugeLength =>
      _gaugeLength ?? segments.fold(0.0, (sum, s) => sum + s.height);

  /// The part of this holder visible outside the spindle: all of it when
  /// it [wrapsSpindleNose], otherwise [belowGaugeLine].
  HolderDefinition visiblePart() => wrapsSpindleNose ? this : belowGaugeLine();

  /// The part of this holder below its gauge line.
  ///
  /// Segments above the gauge line (a taper, a pull stud) are dropped; a
  /// segment that crosses it is cut there, its upper diameter interpolated
  /// along its cone.
  HolderDefinition belowGaugeLine() {
    final gauge = gaugeLength;
    final visible = <HolderSegment>[];
    var base = 0.0;
    for (final segment in segments) {
      final remaining = gauge - base;
      if (remaining <= 0) break;
      if (segment.height <= remaining) {
        visible.add(segment);
      } else {
        final fraction = remaining / segment.height;
        visible.add(
          HolderSegment(
            height: remaining,
            lowerDiameter: segment.lowerDiameter,
            upperDiameter:
                segment.lowerDiameter +
                (segment.upperDiameter - segment.lowerDiameter) * fraction,
          ),
        );
      }
      base += segment.height;
    }
    return HolderDefinition(
      segments: visible,
      gaugeLength: gauge,
      bore: bore,
      noseDiameter: noseDiameter,
      colletSize: colletSize,
    );
  }

  /// Parse holder geometry from a Fusion tool library JSON holder object.
  ///
  /// Expects a map with a `"segments"` key containing a list of segment
  /// objects, each with `"height"`, `"lower-diameter"`, and
  /// `"upper-diameter"` fields. Lengths convert to mm with the holder's
  /// own `"unit"`, which is independent of the tools it holds. A missing
  /// `"gaugeLength"` defaults to the total segment height.
  ///
  /// Returns `null` if [json] is null or contains no segments.
  static HolderDefinition? fromFusionJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final segmentsJson = json['segments'];
    if (segmentsJson is! List || segmentsJson.isEmpty) return null;

    final scale = fusionLengthScale(json['unit']);
    double length(Map<String, dynamic> map, String key) =>
        (map[key] as num).toDouble() * scale;

    final segments = <HolderSegment>[];
    for (final seg in segmentsJson) {
      if (seg is! Map<String, dynamic>) continue;
      segments.add(
        HolderSegment(
          height: length(seg, 'height'),
          lowerDiameter: length(seg, 'lower-diameter'),
          upperDiameter: length(seg, 'upper-diameter'),
        ),
      );
    }
    if (segments.isEmpty) return null;

    final gauge = json['gaugeLength'] as num?;
    return HolderDefinition(
      segments: segments,
      gaugeLength: gauge == null ? null : gauge.toDouble() * scale,
    );
  }
}
