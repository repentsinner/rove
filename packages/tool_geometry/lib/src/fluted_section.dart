import 'dart:math' as math;

import 'profile_builders.dart';
import 'profile_path.dart';
import 'swept_section.dart';
import 'tool_definition.dart';
import 'tool_type.dart';

/// Share of each flute's pitch the tooth's land spans at the periphery;
/// the flute takes the rest.
const double _landShare = 0.27;

/// Radial rake angle of the cutting face: positive, so the face leans
/// forward from the edge and every ray from the axis crosses it once.
const double _rakeDegrees = 8;

/// Clearance angle of the primary relief, just behind the cutting edge.
const double _primaryReliefDegrees = 10;

/// Clearance angle of the secondary relief, from the primary to the heel.
const double _secondaryReliefDegrees = 20;

/// Width of the primary relief as a fraction of the cutting diameter.
const double _primaryWidthPerDiameter = 0.06;

/// The primary relief takes at most this share of the land.
const double _maxPrimaryShare = 0.5;

/// Radius of the flute's bottom fillet, as a fraction of the envelope
/// radius per radian of flute pitch, so the fillet scales with the flute.
const double _filletPerPitch = 0.12;

/// Exponent of the flute back's rise from the core to the heel: level at
/// the bottom, and steeper than the secondary relief at the heel, so the
/// heel reads as a corner.
const double _fluteBackExponent = 3;

/// Columns each flute gets at least, so a gullet reads as a curve.
const int _minColumnsPerFlute = 16;

/// Degrees in a straight angle.
const double _straightAngleDegrees = 180;

/// Core diameters, as fractions of the cutting diameter, by flute count:
/// the core grows with the flute count, from a 2-flute chip-clearing tool
/// to a stiff 5-flute or more.
const Map<int, double> _coreRatios = {2: 0.55, 3: 0.60, 4: 0.65};

/// Core ratio for five flutes or more.
const double _manyFluteCoreRatio = 0.70;

double _radians(double degrees) => degrees * math.pi / _straightAngleDegrees;

/// The core diameter for [fluteCount] flutes, as a fraction of the
/// cutting diameter.
double coreRatioFor(int fluteCount) => fluteCount <= 2
    ? _coreRatios[2]!
    : _coreRatios[fluteCount] ?? _manyFluteCoreRatio;

/// A fluted cross-section: [fluteCount] evenly spaced teeth, each with a
/// cutting edge on the envelope and its flute ahead of it.
///
/// Around one tooth, in the direction the tool turns, the section runs:
/// the cutting edge on the envelope; ahead of it, the rake face, a line
/// leaning forward by the rake angle, down to a fillet that bottoms out
/// on the core circle; then the flute back, rising to the previous
/// tooth's heel. Behind the edge, the land falls away from the envelope
/// along a primary and then a secondary relief, each a constant clearance
/// angle, to the heel. The edge, the end of the primary relief, and the
/// heel are creases; the rake face's foot and the flute bottom are
/// features, where the slope is continuous.
///
/// The edge leads its land as the tool turns: a [clockwise] tool's teeth
/// move toward decreasing angle, so each edge sits at its land's
/// low-angle end, and a counterclockwise tool mirrors that. Each land is
/// centered on a multiple of the pitch, starting at angle 0.
///
/// The section is full up to [runoutStart] and eases to the circle at
/// [runoutEnd]; above it the section is round.
class FlutedSection extends CrossSection {
  final int fluteCount;
  final bool clockwise;
  final double runoutStart;
  final double runoutEnd;

  /// Measured from a tooth's edge, backward against the rotation, in a
  /// frame where that is increasing angle: where the land ends at the
  /// heel, where the primary relief ends, the rake face's foot, and the
  /// flute bottom. The last two sit ahead of the edge, at negative angles.
  final double _land;
  final double _primary;
  final double _foot;
  final double _bottom;

  /// Section values: the core, the end of the primary relief, and the heel.
  final double _core;
  final double _primaryEnd;
  final double _heel;

  /// The fillet circle's center distance from the axis, and its radius.
  final double _filletCenter;
  final double _fillet;

  factory FlutedSection({
    required int fluteCount,
    required bool clockwise,
    required double runoutStart,
    required double runoutEnd,
  }) {
    final pitch = 2 * math.pi / fluteCount;
    final land = pitch * _landShare;
    final primary = math.min(
      _primaryWidthPerDiameter * 2,
      land * _maxPrimaryShare,
    );
    final primaryEnd = math.exp(
      -math.tan(_radians(_primaryReliefDegrees)) * primary,
    );
    final heel =
        primaryEnd *
        math.exp(
          -math.tan(_radians(_secondaryReliefDegrees)) * (land - primary),
        );

    // The rake face is the line through the edge (1, 0) leaning forward by
    // the rake angle γ: n·x = sin γ with n = (sin γ, −cos γ). The fillet
    // circle touches it from the flute side and touches the core circle
    // from outside, so its center sits at core + fillet from the axis.
    final core = coreRatioFor(fluteCount);
    final gamma = _radians(_rakeDegrees);
    final fillet = _filletPerPitch * pitch;
    final center = core + fillet;
    final bottom = gamma - math.asin((math.sin(gamma) + fillet) / center);
    final footX = center * math.cos(bottom) - fillet * math.sin(gamma);
    final footY = center * math.sin(bottom) + fillet * math.cos(gamma);
    final foot = math.atan2(footY, footX);

    if (bottom <= land - pitch) {
      throw ArgumentError.value(
        fluteCount,
        'fluteCount',
        'leaves no room for the flute between teeth',
      );
    }
    return FlutedSection._(
      fluteCount: fluteCount,
      clockwise: clockwise,
      runoutStart: runoutStart,
      runoutEnd: runoutEnd,
      land: land,
      primary: primary,
      foot: foot,
      bottom: bottom,
      core: core,
      primaryEnd: primaryEnd,
      heel: heel,
      filletCenter: center,
      fillet: fillet,
    );
  }

  const FlutedSection._({
    required this.fluteCount,
    required this.clockwise,
    required this.runoutStart,
    required this.runoutEnd,
    required double land,
    required double primary,
    required double foot,
    required double bottom,
    required double core,
    required double primaryEnd,
    required double heel,
    required double filletCenter,
    required double fillet,
  }) : _land = land,
       _primary = primary,
       _foot = foot,
       _bottom = bottom,
       _core = core,
       _primaryEnd = primaryEnd,
       _heel = heel,
       _filletCenter = filletCenter,
       _fillet = fillet;

  double get _pitch => 2 * math.pi / fluteCount;

  /// The first edge's angle in the tooth frame: half a land ahead of the
  /// land centered on angle 0.
  double get _firstEdge => -_land / 2;

  @override
  double scale(double phi, double z) {
    final fade = _fade(z);
    if (fade == 0) return 1;
    return 1 - fade * (1 - _tooth(_fromEdge(phi)));
  }

  /// [phi] measured backward from the nearest edge ahead of it, in
  /// `[land − pitch, land)`.
  double _fromEdge(double phi) {
    final frame = clockwise ? phi : -phi;
    final t = (frame - _firstEdge) % _pitch;
    return t >= _land ? t - _pitch : t;
  }

  /// The section value [t] behind a tooth's edge.
  double _tooth(double t) {
    if (t >= _primary) {
      final k = math.tan(_radians(_secondaryReliefDegrees));
      return _primaryEnd * math.exp(-k * (t - _primary));
    }
    if (t >= 0) {
      return math.exp(-math.tan(_radians(_primaryReliefDegrees)) * t);
    }
    if (t >= _foot) {
      final gamma = _radians(_rakeDegrees);
      return math.sin(gamma) / math.sin(gamma - t);
    }
    if (t >= _bottom) {
      // The near side of the fillet circle, which faces the axis.
      final off = t - _bottom;
      final across = _filletCenter * math.sin(off);
      return _filletCenter * math.cos(off) -
          math.sqrt(_fillet * _fillet - across * across);
    }
    final rise = (_bottom - t) / (_bottom - (_land - _pitch));
    return _core + (_heel - _core) * math.pow(rise, _fluteBackExponent);
  }

  /// Tooth-frame angles [ts] of every tooth, in the section's frame.
  List<double> _everyTooth(List<double> ts) => [
    for (var k = 0; k < fluteCount; k++)
      for (final t in ts) (clockwise ? 1 : -1) * (_firstEdge + k * _pitch + t),
  ];

  @override
  List<double> get creases => _everyTooth([0, _primary, _land]);

  @override
  List<double> get features => _everyTooth([_foot, _bottom]);

  /// Section depth at [z] as a fraction of full depth: 1 below the runout,
  /// 0 above it, and a smoothstep between.
  double fade(double z) => _fade(z);

  double _fade(double z) {
    if (z <= runoutStart) return 1;
    if (z >= runoutEnd) return 0;
    final t = (z - runoutStart) / (runoutEnd - runoutStart);
    // Smoothstep, so the flutes leave the runout without a crease.
    return 1 - t * t * (3 - 2 * t);
  }
}

/// How a tool's flutes are swept: the section, the twist rate, and the
/// height the twist stops at.
class FluteSweep {
  final FlutedSection section;
  final double twistPerMm;
  final double twistTop;
  final int columns;

  const FluteSweep({
    required this.section,
    required this.twistPerMm,
    required this.twistTop,
    required this.columns,
  });

  /// The flute sweep for [tool] at [radialSegments], or null for a tool
  /// without flutes.
  ///
  /// The runout of `DC/2` sits above the flute top when the body above it
  /// continues at full diameter, and below it otherwise, so gullets never
  /// cut into a narrower neck or shank. Columns round up to at least 16
  /// per flute and to a multiple of twice the flute count, which puts a
  /// column on every land and gullet center.
  static FluteSweep? of(ToolDefinition tool, int radialSegments) {
    final flutes = tool.fluteCount;
    if (flutes <= 0) return null;

    final r = tool.diameter / 2;
    final top = toolFluteTop(tool);
    final nextDiameter = tool.shoulderLength > top + profileEpsilon
        ? tool.shoulderDiameter
        : tool.shankDiameter;
    final continuesAtFullDiameter =
        nextDiameter >= tool.diameter - profileEpsilon;
    final runoutStart = continuesAtFullDiameter ? top : math.max(top - r, 0.0);
    final runoutEnd = continuesAtFullDiameter ? top + r : top;

    final hand = tool.helixHand == HelixHand.right ? 1.0 : -1.0;
    final psi = _radians(tool.helixAngle);

    final step = 2 * flutes;
    final wanted = math.max(radialSegments, _minColumnsPerFlute * flutes);
    final columns = (wanted + step - 1) ~/ step * step;

    return FluteSweep(
      section: FlutedSection(
        fluteCount: flutes,
        clockwise: tool.clockwise,
        runoutStart: runoutStart,
        runoutEnd: runoutEnd,
      ),
      twistPerMm: hand * math.tan(psi) / r,
      twistTop: runoutEnd,
      columns: columns,
    );
  }
}
