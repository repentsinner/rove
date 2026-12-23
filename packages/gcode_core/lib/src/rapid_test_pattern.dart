part of 'motion_plan.dart';

/// Reciprocating rapid moves along a single axis for testing axis motion.
///
/// Generates N repetitions of back-and-forth rapid moves from [origin]
/// along [axis] for [travelDistance]. Used to verify axis motion,
/// acceleration profiles, and mechanical soundness before cutting.
///
/// All coordinates are in machine coordinates (MPos).
final class RapidTestPattern extends MotionPlan with Equatable {
  const RapidTestPattern._({
    required this.origin,
    required this.axis,
    required this.travelDistance,
    required this.repetitions,
    required List<Segment> segments,
  }) : _segments = segments;

  /// Starting point (in machine coordinates - MPos)
  final Point origin;

  /// Axis along which to reciprocate
  final Axis axis;

  /// Distance to travel in each direction from origin (mm)
  final double travelDistance;

  /// Number of complete round-trips
  final int repetitions;

  final List<Segment> _segments;

  @override
  List<Segment> get segments => _segments;

  /// Create a rapid test pattern.
  ///
  /// [origin] — starting point in MPos.
  /// [axis] — axis to reciprocate along (X, Y, or Z).
  /// [travelDistance] — distance from origin in the positive direction (mm).
  /// [repetitions] — number of complete round-trips (1 round-trip = 2 moves).
  factory RapidTestPattern({
    required Point origin,
    required Axis axis,
    required double travelDistance,
    required int repetitions,
  }) {
    assert(travelDistance > 0, 'Travel distance must be positive');
    assert(repetitions > 0, 'Repetitions must be positive');

    final segments = _generateSegments(
      origin,
      axis,
      travelDistance,
      repetitions,
    );

    return RapidTestPattern._(
      origin: origin,
      axis: axis,
      travelDistance: travelDistance,
      repetitions: repetitions,
      segments: segments,
    );
  }

  static List<Segment> _generateSegments(
    Point origin,
    Axis axis,
    double travelDistance,
    int repetitions,
  ) {
    final farPoint = _offsetPoint(origin, axis, travelDistance);
    final segments = <Segment>[];

    Point current = origin;
    for (int i = 0; i < repetitions; i++) {
      // Forward
      segments.add(Segment.rapid(current, farPoint));
      current = farPoint;
      // Return
      segments.add(Segment.rapid(current, origin));
      current = origin;
    }

    return segments;
  }

  static Point _offsetPoint(Point base, Axis axis, double offset) {
    return switch (axis) {
      XAxis() => Point.xyzabc(
        base.x + offset,
        base.y,
        base.z,
        base.a,
        base.b,
        base.c,
      ),
      YAxis() => Point.xyzabc(
        base.x,
        base.y + offset,
        base.z,
        base.a,
        base.b,
        base.c,
      ),
      ZAxis() => Point.xyzabc(
        base.x,
        base.y,
        base.z + offset,
        base.a,
        base.b,
        base.c,
      ),
      AAxis() => Point.xyzabc(
        base.x,
        base.y,
        base.z,
        (base.a ?? 0) + offset,
        base.b,
        base.c,
      ),
      BAxis() => Point.xyzabc(
        base.x,
        base.y,
        base.z,
        base.a,
        (base.b ?? 0) + offset,
        base.c,
      ),
      CAxis() => Point.xyzabc(
        base.x,
        base.y,
        base.z,
        base.a,
        base.b,
        (base.c ?? 0) + offset,
      ),
    };
  }

  @override
  List<String> toGCode() {
    final commands = <String>[];

    for (final segment in segments) {
      if (!segment.hasMovement) continue;
      final end = segment.end;
      final buf = StringBuffer('$millimetreUnits G53 G0');
      buf.write(' X${_fmt(end.x)}');
      buf.write(' Y${_fmt(end.y)}');
      buf.write(' Z${_fmt(end.z)}');
      commands.add(buf.toString());
    }

    return commands;
  }

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);

    return s.replaceAll(RegExp(r'\.?0+$'), '');
  }

  @override
  List<Object?> get props => [
    origin,
    axis,
    travelDistance,
    repetitions,
    _segments,
  ];

  @override
  String toString() =>
      'RapidTestPattern($axis, ${travelDistance}mm, ${repetitions}x)';
}
