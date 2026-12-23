import 'dart:math' as math;

/// One full turn, in radians.
const fullTurn = 2 * math.pi;

/// [angle] wrapped into [0, 2π). Dart's `%` takes the sign of the
/// divisor, so the result is never negative.
double wrapAngle(double angle) => angle % fullTurn;

/// [angle] wrapped into (−π, π], the short way round.
double signedAngle(double angle) =>
    math.atan2(math.sin(angle), math.cos(angle));
