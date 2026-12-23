import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import 'angles.dart';
import 'camera_pose.dart';
import 'camera_rig.dart';
import 'reach_orientation.dart';
import 'shot.dart';

/// The cinematographer's pacing and framing, which the host sets once.
class CinematographerStyle {
  const CinematographerStyle({
    this.minimumExtent = 1,
    this.framingHorizon = const Duration(seconds: 4),
    this.idleTimeout = const Duration(seconds: 8),
    this.recovery = const Duration(seconds: 3),
    this.orientation = const OrientationStyle(),
  });

  /// The smallest edge of a frame, in scene units. A smaller frame grows
  /// to it about its center, so a still subject or a point region frames
  /// at a usable distance.
  final double minimumExtent;

  /// How far ahead the subject's reach looks: the lookahead positions due
  /// within it join the frame.
  final Duration framingHorizon;

  /// How long the user leaves the camera alone before the
  /// cinematographer takes it back.
  final Duration idleTimeout;

  /// How long the cinematographer takes to ease from the user's pose
  /// into its own orbit.
  final Duration recovery;

  /// How the auto orbit turns to face the work ahead side on.
  final OrientationStyle orientation;
}

/// Films the shot when no user is at the camera.
///
/// It frames the union of the shot's region and the subject's reach, fits
/// that frame with the rig, and orbits the frame's center in a slow,
/// varied oscillation of yaw, pitch and distance. The oscillation stays
/// within a window about the preferred viewing azimuth, so it never swings
/// round to the far side, and sways the distance about the frame's fit.
///
/// While the subject's path ahead travels mostly along one horizontal
/// axis, the orbit turns to face that axis side on and narrows its sway
/// to stay within the window. A path that travels every way, such as a
/// spiral, keeps the ordinary orbit.
///
/// The rig's follow carries the target and the distance onto each frame.
/// Give the distance a longer time constant than the target's
/// ([RigFollow]), so the view does not pulse when the subject changes
/// pace.
///
/// Any user move suspends the cinematographer. Once the user leaves the
/// camera alone for the idle timeout, it eases back into an orbit that
/// starts from the user's last pose.
class Cinematographer {
  Cinematographer({
    required CameraRig rig,
    required DateTime Function() clock,
    this.style = const CinematographerStyle(),
    math.Random? random,
  }) : _rig = rig,
       _clock = clock,
       _random = random ?? math.Random(),
       _orbitStart = clock() {
    _orbit = _OrbitCycle.about(_preferredAzimuthDegrees, _random);
  }

  /// The pacing and framing the host set.
  final CinematographerStyle style;

  final CameraRig _rig;
  final DateTime Function() _clock;
  final math.Random _random;

  late _OrbitCycle _orbit;
  DateTime _orbitStart;

  double _preferredAzimuthDegrees = 0;

  late final _orientation = ReachOrientation(
    style.orientation,
    minimumLength: style.minimumExtent,
  );

  /// What to keep in view.
  Shot shot = const Shot();

  /// The frame of the latest frame; null before the first.
  Framing? _framing;

  bool _filming = true;
  DateTime? _lastUserMove;

  /// The pose the recovery eases from, and when it began; null once the
  /// cinematographer has eased fully into its orbit.
  ({CameraPose from, DateTime start})? _recovery;

  /// Whether the cinematographer, not the user, holds the camera.
  bool get isFilming => _filming;

  /// The center and distance that fit the shot, as of the latest frame.
  Framing? get framing => _framing;

  /// The azimuth, in radians, the auto orbit sways about, turned to face
  /// the work ahead side on.
  double get orbitAzimuth => radians(_turnedCenter());

  /// The yaw, in radians, of the side the camera prefers to film from.
  set preferredAzimuth(double radians) {
    final azimuthDegrees = degrees(radians);
    if (azimuthDegrees == _preferredAzimuthDegrees) return;
    _preferredAzimuthDegrees = azimuthDegrees;
    if (_filming) {
      _startOrbit(
        _OrbitCycle.about(azimuthDegrees, _random),
        start: _orbitStart,
      );
    }
  }

  /// Hand the camera to the user, who is moving it now.
  ///
  /// The camera stays where the frame last showed it, target and all, so
  /// the user frames from there. The idle timeout restarts.
  void yieldToUser() {
    if (_filming) {
      _filming = false;
      _recovery = null;
      final shown = _rig.pose;
      _rig.place(
        target: shown.target,
        yaw: wrapAngle(shown.yaw),
        distance: shown.distance,
      );
    }
    _lastUserMove = _clock();
  }

  /// Drive the rig for this frame and return its pose.
  ///
  /// The frame tracks the shot even while the user holds the camera, so it
  /// is current when the cinematographer resumes.
  CameraPose frame() {
    final now = _clock();
    final firstFrame = _framing == null;
    final framing = _fit();
    _framing = framing;
    final lastMove = _lastUserMove;
    if (!_filming &&
        lastMove != null &&
        now.difference(lastMove) >= style.idleTimeout) {
      _resume(now, framing);
    }
    // While the user holds the camera the target stays where they left it.
    // Once filming resumes it converges back onto the frame's center.
    if (_filming) {
      _film(now, framing, firstFrame: firstFrame);
      _rig.aim(target: framing.center);
    }

    return _rig.advance();
  }

  /// The rig's fit of the union of the shot's region and the subject's
  /// reach, grown to the minimum extent.
  Framing _fit() {
    final frame = _frameOfShot();
    final minimum = style.minimumExtent;
    final center = (frame.min + frame.max) / 2;
    // Each axis grows on its own, so a frame already wider than the
    // minimum along one axis keeps its width along it.
    final low = frame.min.clone();
    final high = frame.max.clone();
    for (var axis = 0; axis < _axes; axis++) {
      if (high[axis] - low[axis] < minimum) {
        low[axis] = center[axis] - minimum / 2;
        high[axis] = center[axis] + minimum / 2;
      }
    }

    return _rig.fit(Aabb3.minMax(low, high));
  }

  /// The axes of a frame: x, y and z.
  static const _axes = 3;

  /// The points the subject's reach bounds: its position and its lookahead
  /// within the framing horizon.
  List<Vector3> _reachPoints() {
    final subject = shot.subject;
    if (subject == null) return [];

    return [
      subject.position,
      for (final waypoint in subject.lookahead)
        if (waypoint.after <= style.framingHorizon) waypoint.position,
    ];
  }

  /// The union of the shot's region and the subject's reach. A shot with
  /// neither frames the center it last framed.
  Aabb3 _frameOfShot() {
    final points = _reachPoints();
    final region = shot.region;
    if (region != null) points.addAll([region.min, region.max]);
    if (points.isEmpty) points.add(_framing?.center ?? Vector3.zero());

    final frame = Aabb3.minMax(points.first, points.first);
    for (final point in points.skip(1)) {
      frame.hullPoint(point);
    }

    return frame;
  }

  /// Orbit with [orbit] from [start], unturned: a fresh orbit turns toward
  /// the reach from its own swing.
  void _startOrbit(_OrbitCycle orbit, {required DateTime start}) {
    _orbit = orbit;
    _orbitStart = start;
    _orientation.reset();
  }

  void _resume(DateTime now, Framing framing) {
    final from = _rig.pose;
    _filming = true;
    _recovery = (from: from, start: now);
    _startOrbit(
      _OrbitCycle.from(
        pitchDegrees: degrees(from.pitch),
        yawDegrees: degrees(from.yaw),
        distanceRatio: from.distance / framing.distance,
        random: _random,
      ),
      start: now,
    );
  }

  void _film(DateTime now, Framing framing, {required bool firstFrame}) {
    final seconds = _seconds(now.difference(_orbitStart));
    var yaw = radians(_turnedYaw(now, _orbit.yaw.at(seconds)));
    var pitch = radians(_orbit.pitch.at(seconds));
    var distance = _orbit.distance.at(seconds) * framing.distance;

    final recovery = _recovery;
    if (recovery != null) {
      final progress =
          _seconds(now.difference(recovery.start)) / _seconds(style.recovery);
      if (progress >= 1) {
        _recovery = null;
      } else {
        final eased = _easeInOutCubic(progress);
        final from = recovery.from;
        yaw = mix(from.yaw, yaw, eased);
        pitch = mix(from.pitch, pitch, eased);
        distance = mix(from.distance, distance, eased);
      }
    }

    _rig.place(yaw: yaw, pitch: pitch);
    // The first frame starts at its distance; later frames let the rig's
    // follow carry the distance, so a change of frame does not jump.
    if (firstFrame) {
      _rig.place(target: framing.center, distance: distance);
    } else {
      _rig.aim(distance: distance);
    }
  }

  /// The front window the orbit's yaw stays within, in degrees. It holds
  /// the orbit's own swing, which a resumed orbit may carry outside the
  /// front.
  ({double low, double high}) _yawWindow() => (
    low: math.min(
      _orbit.yaw.min,
      _preferredAzimuthDegrees + _OrbitCycle._minYawOffset,
    ),
    high: math.max(
      _orbit.yaw.max,
      _preferredAzimuthDegrees + _OrbitCycle._maxYawOffset,
    ),
  );

  /// The center, in degrees, of the orbit's yaw swing as turned.
  double _turnedCenter() {
    final window = _yawWindow();
    final rest = (_orbit.yaw.min + _orbit.yaw.max) / 2;

    return (rest + _orientation.turn).clamp(window.low, window.high);
  }

  /// The orbit's yaw [swingDegrees] turned toward the work's side on
  /// azimuth.
  ///
  /// The turn shifts the center of the orbit's yaw swing and narrows the
  /// swing about that center so it stays within the front window. Without
  /// a turn, the swing is the orbit's own.
  double _turnedYaw(DateTime now, double swingDegrees) {
    final swing = _orbit.yaw;
    final rest = (swing.min + swing.max) / 2;
    final window = _yawWindow();
    final turn = _orientation.advance(
      now: now,
      shot: shot,
      preferred: _preferredAzimuthDegrees,
      rest: rest,
      low: window.low,
      high: window.high,
    );
    if (turn == 0) return swingDegrees;

    final center = _turnedCenter();
    final amplitude = (swing.max - swing.min) / 2;
    final room = math.min(center - window.low, window.high - center);
    final narrowed = amplitude > 0 ? (room / amplitude).clamp(0.0, 1.0) : 1.0;

    return center + (swingDegrees - rest) * narrowed;
  }

  static double _seconds(Duration duration) =>
      duration.inMicroseconds / Duration.microsecondsPerSecond;

  static double _easeInOutCubic(double t) {
    const half = 0.5;
    const cubicGain = 4;
    const cubicSpan = 2;
    const cubicPower = 3;

    return t < half
        ? cubicGain * t * t * t
        : 1 - math.pow(-cubicSpan * t + cubicSpan, cubicPower) / cubicSpan;
  }
}

/// One sinusoid of the auto orbit: it swings between [min] and [max] over
/// [period] seconds, starting at [phase].
class _Swing {
  const _Swing({
    required this.min,
    required this.max,
    required this.period,
    this.phase = 0,
  });

  /// A swing that starts at [center] within [min] and [max].
  factory _Swing.through({
    required double center,
    required double min,
    required double max,
    required double period,
  }) {
    final amplitude = (max - min) / 2;
    final phase = amplitude > 0
        ? math.asin((((center - (min + max) / 2) / amplitude).clamp(-1, 1)))
        : 0.0;

    return _Swing(min: min, max: max, period: period, phase: phase);
  }

  final double min;
  final double max;
  final double period;
  final double phase;

  double at(double seconds) {
    final mid = (min + max) / 2;
    final amplitude = (max - min) / 2;

    return mid + amplitude * math.sin(fullTurn * seconds / period + phase);
  }
}

/// The three swings of one auto orbit. Angles are in degrees and the
/// distance is a ratio of the framing distance.
class _OrbitCycle {
  const _OrbitCycle({
    required this.pitch,
    required this.yaw,
    required this.distance,
  });

  /// A fresh orbit within the base window about [preferredYawDegrees].
  ///
  /// Each swing covers a random share of its base window, at a random
  /// place within it.
  factory _OrbitCycle.about(double preferredYawDegrees, math.Random random) {
    final share = _minShare + random.nextDouble() * _shareVariance;

    _Swing within(double min, double max, double period) {
      final span = (max - min) * share;
      final low = min + random.nextDouble() * (max - min - span);

      return _Swing(min: low, max: low + span, period: period);
    }

    return _OrbitCycle(
      pitch: within(_minPitch, _maxPitch, _period(_pitchPeriod, random)),
      yaw: within(
        preferredYawDegrees + _minYawOffset,
        preferredYawDegrees + _maxYawOffset,
        _period(_yawPeriod, random),
      ),
      distance: within(
        _minDistanceRatio,
        _maxDistanceRatio,
        _period(_distancePeriod, random),
      ),
    );
  }

  /// An orbit that starts from a pose the user left: each swing
  /// passes through that pose, with a random span about it.
  factory _OrbitCycle.from({
    required double pitchDegrees,
    required double yawDegrees,
    required double distanceRatio,
    required math.Random random,
  }) {
    // The periods draw before the spans, each in pitch, yaw, distance
    // order, so a seeded random replays the same orbit.
    final pitchPeriod = _period(_pitchPeriod, random);
    final yawPeriod = _period(_yawPeriod, random);
    final distancePeriod = _period(_distancePeriod, random);

    final pitch = _throughSpan(
      pitchDegrees,
      period: pitchPeriod,
      minSpan: _minPitchSpan,
      spanVariance: _pitchSpanVariance,
      random: random,
      min: -_pitchLimit,
      max: _pitchLimit,
    );
    final yaw = _throughSpan(
      yawDegrees,
      period: yawPeriod,
      minSpan: _minYawSpan,
      spanVariance: _yawSpanVariance,
      random: random,
    );
    final distance = _throughSpan(
      distanceRatio,
      period: distancePeriod,
      minSpan: _minDistanceSpan,
      spanVariance: _distanceSpanVariance,
      random: random,
      min: _minDistanceRatio,
      max: _maxDistanceRatio,
    );

    return _OrbitCycle(pitch: pitch, yaw: yaw, distance: distance);
  }

  /// Pitch window of a fresh orbit, in degrees.
  static const _minPitch = 15.0;
  static const _maxPitch = 40.0;

  /// Yaw window of a fresh orbit, in degrees from the preferred azimuth.
  /// It reaches 90° round to one side and 55° to the other, so the camera
  /// never swings round to the far side.
  static const _minYawOffset = -90.0;
  static const _maxYawOffset = 55.0;

  /// Distance window, as ratios of the framing distance.
  static const _minDistanceRatio = 2 / 3;
  static const _maxDistanceRatio = 4 / 3;

  /// Pitch a resumed orbit stays within, in degrees either side of level.
  static const _pitchLimit = 72.0;

  /// Base swing periods, in seconds, each lengthened by up to
  /// [_periodVariance].
  static const _pitchPeriod = 25.0;
  static const _yawPeriod = 45.0;
  static const _distancePeriod = 25.0;
  static const _periodVariance = 30.0;

  /// Share of each base window a fresh orbit covers.
  static const _minShare = 0.6;
  static const _shareVariance = 0.4;

  /// Spans of a resumed orbit's swings: pitch and yaw in degrees, distance
  /// as a ratio of the framing distance.
  static const _minPitchSpan = 15.0;
  static const _pitchSpanVariance = 10.0;
  static const _minYawSpan = 60.0;
  static const _yawSpanVariance = 120.0;
  static const _minDistanceSpan = 1 / 3;
  static const _distanceSpanVariance = 1 / 3;

  final _Swing pitch;
  final _Swing yaw;
  final _Swing distance;

  static double _period(double base, math.Random random) =>
      base + random.nextDouble() * _periodVariance;

  /// A swing through [center] over [period], spanning a random
  /// [minSpan] plus up to [spanVariance] about it, kept within [min] and
  /// [max].
  static _Swing _throughSpan(
    double center, {
    required double period,
    required double minSpan,
    required double spanVariance,
    required math.Random random,
    double min = double.negativeInfinity,
    double max = double.infinity,
  }) {
    final span = minSpan + random.nextDouble() * spanVariance;
    final bounds = _within(center, span, min, max);

    return _Swing.through(
      center: center,
      min: bounds.min,
      max: bounds.max,
      period: period,
    );
  }

  /// A [span] centered on [center], shifted to lie within [min] and [max]
  /// and cut where it still overruns.
  static ({double min, double max}) _within(
    double center,
    double span,
    double min,
    double max,
  ) {
    var low = center - span / 2;
    var high = center + span / 2;
    if (low < min) {
      high = math.min(high + min - low, max);
      low = min;
    }
    if (high > max) {
      low = math.max(low - (high - max), min);
      high = max;
    }

    return (min: low, max: high);
  }
}
