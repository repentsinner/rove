import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import 'angles.dart';
import 'shot.dart';

/// How the auto orbit turns to face the work ahead side on.
///
/// The turn follows the shape of the subject's path over the orientation
/// horizon, never its heading, so a spiral or a contour pocket, which
/// points every way, holds the ordinary orbit.
class OrientationStyle {
  const OrientationStyle({
    this.horizon = const Duration(seconds: 20),
    this.minimumCoherence = 0.75,
    this.sideMargin = 15 * math.pi / 180,
    this.deadBand = 10 * math.pi / 180,
    this.dwell = const Duration(seconds: 2),
    this.timeConstant = const Duration(seconds: 4),
    this.maxTurnRate = 8 * math.pi / 180,
  });

  /// How far ahead the path's shape counts. Give it several times the
  /// framing horizon, so the turns of a spiral cancel over it.
  final Duration horizon;

  /// The coherence, from 0 for travel every way to 1 for travel along one
  /// axis, the path must exceed to have an axis.
  final double minimumCoherence;

  /// How much nearer the preferred azimuth, in radians, the other side on
  /// azimuth must lie before the turn leaves the side it is on.
  final double sideMargin;

  /// How far, in radians, a new goal must lie from the one the turn holds
  /// before the turn takes it.
  final double deadBand;

  /// How long a new goal must stay past the dead band before the turn
  /// takes it.
  final Duration dwell;

  /// Time constant of the turn's convergence on its goal. Give it a longer
  /// one than the rig's distance follow.
  final Duration timeConstant;

  /// The fastest the turn moves, in radians a second.
  final double maxTurnRate;
}

/// The turn of the auto orbit's yaw window toward the work's side on
/// azimuth (§spec:reach-orientation).
///
/// Angles here are in degrees, as the orbit's are.
class ReachOrientation {
  ReachOrientation(this.style, {required this.minimumLength});

  final OrientationStyle style;

  /// The path length, in scene units, the work ahead must exceed to have
  /// an axis.
  final double minimumLength;

  /// How far the window's center has turned from the orbit's own.
  double get turn => _turn;
  double _turn = 0;

  /// The turn the window converges on.
  double _goal = 0;

  /// When a goal past the dead band first appeared; null while none has.
  DateTime? _pendingSince;

  DateTime? _last;

  /// The shot whose axis [_axis] holds, so each shot is read once.
  Shot? _read;
  double? _axis;

  /// Start again from the orbit's own window, as a fresh orbit does.
  void reset() {
    _turn = 0;
    _goal = 0;
    _pendingSince = null;
    _last = null;
  }

  /// Advance the turn to [now] for [shot], and return it.
  ///
  /// The orbit's own window is centered on [rest] and the front window
  /// spans [low] to [high], all azimuths in degrees that compare directly
  /// with [preferred].
  double advance({
    required DateTime now,
    required Shot shot,
    required double preferred,
    required double rest,
    required double low,
    required double high,
  }) {
    final goal = _goalOf(shot, preferred: preferred, rest: rest) ?? rest;
    _hold(goal.clamp(low, high) - rest, now);

    final last = _last;
    _last = now;
    if (last != null) {
      final elapsed = now.difference(last).inMicroseconds;
      final closed = 1 - math.exp(-elapsed / style.timeConstant.inMicroseconds);
      final reach =
          degrees(style.maxTurnRate) * elapsed / Duration.microsecondsPerSecond;
      _turn += ((_goal - _turn) * closed).clamp(-reach, reach);
    }

    return _turn;
  }

  /// Take [goal] as the turn to converge on once it has stayed past the
  /// dead band for the dwell.
  void _hold(double goal, DateTime now) {
    if ((goal - _goal).abs() <= degrees(style.deadBand)) {
      _pendingSince = null;
      return;
    }
    final since = _pendingSince ??= now;
    if (now.difference(since) >= style.dwell) {
      _goal = goal;
      _pendingSince = null;
    }
  }

  /// The side on azimuth of [shot]'s path, or null while it has no axis.
  ///
  /// Of the two side on azimuths it takes the one nearer [preferred],
  /// unless the window, centered on [rest] plus the turn, lies nearer the
  /// other and the first is not nearer [preferred] by the side margin.
  double? _goalOf(
    Shot shot, {
    required double preferred,
    required double rest,
  }) {
    if (!identical(shot, _read)) {
      _read = shot;
      _axis = _axisOf(shot);
    }
    final axis = _axis;
    if (axis == null) return null;

    const quarterTurn = 90.0;
    const halfTurn = 180.0;
    var near = degrees(signedAngle(radians(axis + quarterTurn - preferred)));
    if (near > quarterTurn) near -= halfTurn;
    if (near < -quarterTurn) near += halfTurn;
    final far = near >= 0 ? near - halfTurn : near + halfTurn;

    final center = rest + _turn;
    double from(double offset) =>
        degrees(signedAngle(radians(center - preferred - offset))).abs();
    final onFarSide = from(far) < from(near);
    final farIsClose = far.abs() - near.abs() <= degrees(style.sideMargin);

    return preferred + (onFarSide && farIsClose ? far : near);
  }

  /// The axis, in degrees from +X, of the path through [shot]'s subject
  /// and its lookahead within the horizon, or null while the path is too
  /// short or travels too many ways to have one.
  ///
  /// Each leg counts its horizontal length at twice its heading, so travel
  /// either way along an axis counts alike and the turns of a spiral
  /// cancel.
  double? _axisOf(Shot shot) {
    final subject = shot.subject;
    if (subject == null) return null;

    var sumX = 0.0;
    var sumY = 0.0;
    var length = 0.0;
    var from = subject.position;
    for (final waypoint in subject.lookahead) {
      if (waypoint.after > style.horizon) break;
      final to = waypoint.position;
      final dx = to.x - from.x;
      final dy = to.y - from.y;
      from = to;
      final leg = math.sqrt(dx * dx + dy * dy);
      if (leg == 0) continue;
      // The leg's length times the unit vector at twice its heading.
      sumX += (dx * dx - dy * dy) / leg;
      sumY += 2 * dx * dy / leg;
      length += leg;
    }
    if (length <= minimumLength) return null;
    final coherence = Vector2(sumX, sumY).length / length;
    if (coherence <= style.minimumCoherence) return null;

    return degrees(math.atan2(sumY, sumX) / 2);
  }
}
