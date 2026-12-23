import 'dart:math' as math;

import 'profile_path.dart';
import 'profile_point.dart';
import 'tool_definition.dart';

/// Degrees in a straight angle; the upper bound of a cone's included angle.
const double _straightAngleDegrees = 180;

/// Converts degrees to radians.
double _radians(double degrees) => degrees * math.pi / _straightAngleDegrees;

/// Build the 2D profile for a tool, bottom-to-top (tip at Z=0, shank at Z=OAL).
///
/// Every corner between two surfaces is a hard edge (see [ProfilePath]).
List<ProfilePoint> buildToolProfile(
  ToolDefinition tool, {
  int arcSegments = 8,
}) {
  final path = ProfilePath(0, 0);
  final top = toolFluteTop(tool);
  switch (tool.type) {
    case .flatEndMill || .bullNoseEndMill:
      _flatOrBullNoseCutter(path, tool, arcSegments, top);
    case .ballEndMill:
      _ballCutter(path, tool, arcSegments, top);
    case .chamferMill || .counterSink:
      _coneCutter(path, tool, top);
    case .drill:
      _drillCutter(path, tool, top);
  }
  _neckAndShank(path, tool, top);
  return path.points;
}

/// The height where the tool's cutting end gives way to its neck or
/// shank: `LCF`, or the top of a tip feature that rises above it (a
/// corner radius, a ball, a cone, a drill point).
double toolFluteTop(ToolDefinition tool) {
  final r = tool.diameter / 2;
  final tipTop = switch (tool.type) {
    .flatEndMill || .bullNoseEndMill => math.min(tool.cornerRadius, r),
    .ballEndMill => r,
    .chamferMill ||
    .counterSink => _coneHeight(tool, math.min(tool.tipDiameter / 2, r)),
    .drill => math.max(tool.tipLength, 0.0),
  };
  return math.max(tool.fluteLength, tipTop);
}

/// Flat or bull nose cutting end: flat floor, optional corner arc, and a
/// flute wall up to [top] that widens by `tan(TA)` per unit height.
void _flatOrBullNoseCutter(
  ProfilePath path,
  ToolDefinition tool,
  int arcSegments,
  double top,
) {
  final r = tool.diameter / 2;
  final re = math.min(tool.cornerRadius, r);

  if (re < profileEpsilon) {
    path.lineTo(r, 0);
  } else {
    path
      ..lineTo(r - re, 0)
      ..arc(
        centerRadius: r - re,
        centerHeight: re,
        arcRadius: re,
        startAngle: -math.pi / 2,
        endAngle: 0,
        segments: arcSegments,
      );
  }
  _fluteWall(path, tool, from: path.height, top: top);
}

/// Ball cutting end: a hemisphere of the cutting radius, then the flute
/// wall up to [top].
void _ballCutter(
  ProfilePath path,
  ToolDefinition tool,
  int arcSegments,
  double top,
) {
  final r = tool.diameter / 2;
  path.arc(
    centerRadius: 0,
    centerHeight: r,
    arcRadius: r,
    startAngle: -math.pi / 2,
    endAngle: 0,
    segments: arcSegments,
  );
  _fluteWall(path, tool, from: r, top: top);
}

/// The flute wall from height [from] to [top], widening by `tan(TA)` per
/// unit height.
void _fluteWall(
  ProfilePath path,
  ToolDefinition tool, {
  required double from,
  required double top,
}) {
  final widening = (top - from) * math.tan(_radians(tool.taperAngle));
  path.lineTo(tool.diameter / 2 + widening, top);
}

/// Chamfer mill, V-bit, or countersink cutting end.
///
/// `SIG` is the included point angle, so the cone's half-angle is `SIG/2`.
/// The cone's height follows from that angle and the diameter, never from
/// `LCF`: a 90° bit reaches its full radius one radius above its tip.
/// Above the cone, a cylindrical wall runs at full radius to [top].
void _coneCutter(ProfilePath path, ToolDefinition tool, double top) {
  final r = tool.diameter / 2;
  final tipR = math.min(tool.tipDiameter / 2, r);
  path
    ..lineTo(tipR, 0)
    ..lineTo(r, _coneHeight(tool, tipR))
    ..lineTo(r, top);
}

/// Height at which a cone from [tipR] reaches the tool's full radius.
///
/// Uses the included angle `SIG`. A missing or out-of-range `SIG` gives no
/// angle to work from, so the cone ends at `LCF`.
double _coneHeight(ToolDefinition tool, double tipR) {
  final sig = tool.signatureAngle;
  if (sig <= 0 || sig >= _straightAngleDegrees) return tool.fluteLength;
  return (tool.diameter / 2 - tipR) / math.tan(_radians(sig / 2));
}

/// Drill cutting end: a point or chisel edge, a conical tip of
/// `tip-length` up to full diameter, and a straight flute wall to [top].
void _drillCutter(ProfilePath path, ToolDefinition tool, double top) {
  final r = tool.diameter / 2;
  final tipR = math.min(tool.tipDiameter / 2, r);
  path
    ..lineTo(tipR, 0)
    ..lineTo(r, math.max(tool.tipLength, 0.0))
    ..lineTo(r, top);
}

/// From the flute top at [fluteTop]: the neck at `shoulder-diameter` up
/// to `shoulder-length`, when the shoulder lies above the flutes; the
/// step to the shank; the shank to `OAL`; and the top cap.
void _neckAndShank(ProfilePath path, ToolDefinition tool, double fluteTop) {
  if (tool.shoulderLength > fluteTop + profileEpsilon) {
    final shoulderR = tool.shoulderDiameter / 2;
    path
      ..lineTo(shoulderR, fluteTop)
      ..lineTo(shoulderR, tool.shoulderLength);
  }
  final shankR = tool.shankDiameter / 2;
  path.lineTo(shankR, path.height);
  if (tool.overallLength > path.height) {
    path.lineTo(shankR, tool.overallLength);
  }
  path.lineTo(0, path.height);
}
