part of 'motion_plan.dart';

/// Structural role of a segment within a [ClearanceRoute].
///
/// Each route has exactly 5 structural slot types. Blend slots have
/// [blendSlotCount] entries each; structural slots have one entry each.
enum ClearanceSegmentKind {
  /// Vertical rise from start toward the traversal plane.
  lift,

  /// Kinematic blend curve between lift and traverse.
  liftBlend,

  /// Horizontal move at the traversal plane.
  traverse,

  /// Kinematic blend curve between traverse and descend.
  traverseBlend,

  /// Vertical drop from the traversal plane to the destination.
  descend,
}

/// Fixed-slot clearance path between two points in CNC machine space.
///
/// Always has 5 structural slots: lift, liftBlend[0..N], traverse,
/// traverseBlend[0..N], descend. N = [blendSlotCount] (0 for basic routes,
/// set by the caller via [fromSlots] for optimized routes).
/// Unused slots are zero-length segments (invisible when rendered).
///
/// Total segment count per route: `3 + 2 * blendSlotCount`.
///
/// COORDINATE SYSTEM DESIGN DECISION:
/// ClearanceRoutes ALWAYS operate in machine coordinates (MPos) for the
/// following reasons:
///
/// 1. G-code Sender Context: This application is a G-code sender, not a CAM
///    system. All dynamic machine moves (homing, tool changes, parking, etc.)
///    are inherently machine-coordinate operations that reference fixed
///    machine positions.
///
/// 2. Safety & Consistency: Machine coordinates provide absolute positioning
///    that doesn't change with work coordinate system (WCS) offsets, ensuring
///    predictable and safe machine movements.
///
/// 3. Simplified Architecture: Coordinate conversion happens at endpoint
///    resolution, not during routing. This keeps the routing logic simple
///    and focused.
///
/// USAGE PATTERNS:
/// - Tool change workflow (M6):
///   1. Save current MPos
///   2. Route to tool change position (MPos)
///   3. Execute tool change macro (MPos)
///   4. Route back to saved MPos
///   5. Resume G-code (continues in its WCS context)
///
/// - Job start: Convert first G-code WPos to MPos, then route in MPos
/// - Job resume: Convert resume WPos to MPos, then route in MPos
/// - Emergency moves: Always use MPos for predictable safe positions
///
/// COORDINATE CONVERSION:
/// When routing to work coordinate positions, convert to machine coordinates
/// first:
/// ```dart
/// final targetMPos = workPosition.toMachineCoordinates(currentWCS);
/// final route = ClearanceRoute.between(currentMPos, targetMPos);
/// ```
final class ClearanceRoute extends MotionPlan with Equatable {
  const ClearanceRoute._({
    required this.start,
    required this.end,
    required this.clearanceHeight,
    required this.feedRate,
    required this.lift,
    required this.liftBlend,
    required this.traverse,
    required this.traverseBlend,
    required this.descend,
    required this.blendSlotCount,
  });

  /// Starting point of the route (in machine coordinates - MPos)
  final Point start;

  /// Ending point of the route (in machine coordinates - MPos)
  final Point end;

  /// Clearance height for safe travel (Z coordinate)
  final double clearanceHeight;

  /// Optional feed rate for travel along this route
  final FeedRate? feedRate;

  /// Vertical rise from start toward the traversal plane.
  final Segment lift;

  /// Kinematic blend curve between lift and traverse.
  /// Length = [blendSlotCount]. Padded with zero-length segments.
  final List<Segment> liftBlend;

  /// Horizontal move at the traversal plane.
  final Segment traverse;

  /// Kinematic blend curve between traverse and descend.
  /// Length = [blendSlotCount]. Padded with zero-length segments.
  final List<Segment> traverseBlend;

  /// Vertical drop from the traversal plane to the destination.
  final Segment descend;

  /// Number of blend slots per corner.
  /// 0 for basic routes, set by the caller via [fromSlots] for optimized
  /// routes.
  final int blendSlotCount;

  /// Total segment count: `3 + 2 * blendSlotCount`.
  int get totalSegmentCount => 3 + 2 * blendSlotCount;

  /// Backwards-compatible flat segment list.
  ///
  /// Reconstructs the ordered list from fixed slots. Used by G-code emission,
  /// time estimation, and the MotionPlan interface.
  @override
  List<Segment> get segments {
    return [lift, ...liftBlend, traverse, ...traverseBlend, descend];
  }

  /// Backwards-compatible flat kind list, parallel to [segments].
  List<ClearanceSegmentKind> get segmentKinds {
    return [
      .lift,
      ...List.filled(blendSlotCount, .liftBlend),
      .traverse,
      ...List.filled(blendSlotCount, .traverseBlend),
      .descend,
    ];
  }

  /// Create a route from pre-computed structural slots.
  ///
  /// Enables external construction of routes with custom segment generation
  /// (e.g., kinematic corner blending). The caller is responsible for
  /// segment contiguity and clearance constraints.
  factory ClearanceRoute.fromSlots({
    required Point start,
    required Point end,
    required double clearanceHeight,
    FeedRate? feedRate,
    required Segment lift,
    required List<Segment> liftBlend,
    required Segment traverse,
    required List<Segment> traverseBlend,
    required Segment descend,
    required int blendSlotCount,
  }) {
    return ClearanceRoute._(
      start: start,
      end: end,
      clearanceHeight: clearanceHeight,
      feedRate: feedRate,
      lift: lift,
      liftBlend: liftBlend,
      traverse: traverse,
      traverseBlend: traverseBlend,
      descend: descend,
      blendSlotCount: blendSlotCount,
    );
  }

  /// Create a basic route between two points using default clearance (Z=0.0).
  ///
  /// IMPORTANT: Both points must be in machine coordinates (MPos).
  /// If you have work coordinates, convert them to machine coordinates first.
  factory ClearanceRoute.between(Point start, Point end) {
    assert(
      _isValidMachineCoordinates(start),
      'Route start point must be in machine coordinates (MPos)',
    );
    assert(
      _isValidMachineCoordinates(end),
      'Route end point must be in machine coordinates (MPos)',
    );

    return ClearanceRoute._create(start, end, 0.0, null);
  }

  /// Create a route with specified feed rate using default clearance (Z=0.0).
  ///
  /// IMPORTANT: Both points must be in machine coordinates (MPos).
  /// If you have work coordinates, convert them to machine coordinates first.
  factory ClearanceRoute.withFeedRate(
    Point start,
    Point end,
    FeedRate feedRate,
  ) {
    assert(
      _isValidMachineCoordinates(start),
      'Route start point must be in machine coordinates (MPos)',
    );
    assert(
      _isValidMachineCoordinates(end),
      'Route end point must be in machine coordinates (MPos)',
    );

    return ClearanceRoute._create(start, end, 0.0, feedRate);
  }

  /// Create a route with specified clearance height.
  ///
  /// IMPORTANT: Both points must be in machine coordinates (MPos).
  /// If you have work coordinates, convert them to machine coordinates first.
  factory ClearanceRoute.withClearance(
    Point start,
    Point end,
    double clearanceHeight,
  ) {
    assert(
      _isValidMachineCoordinates(start),
      'Route start point must be in machine coordinates (MPos)',
    );
    assert(
      _isValidMachineCoordinates(end),
      'Route end point must be in machine coordinates (MPos)',
    );

    return ClearanceRoute._create(start, end, clearanceHeight, null);
  }

  /// Create a route with specified clearance height and feed rate.
  ///
  /// IMPORTANT: Both points must be in machine coordinates (MPos).
  /// If you have work coordinates, convert them to machine coordinates first.
  factory ClearanceRoute.withClearanceAndFeedRate(
    Point start,
    Point end,
    double clearanceHeight,
    FeedRate feedRate,
  ) {
    assert(
      _isValidMachineCoordinates(start),
      'Route start point must be in machine coordinates (MPos)',
    );
    assert(
      _isValidMachineCoordinates(end),
      'Route end point must be in machine coordinates (MPos)',
    );

    return ClearanceRoute._create(start, end, clearanceHeight, feedRate);
  }

  /// Internal factory for basic (non-optimized) routes.
  ///
  /// Produces fixed slots with blendSlotCount=0 (no blend curves).
  factory ClearanceRoute._create(
    Point start,
    Point end,
    double clearanceHeight,
    FeedRate? feedRate,
  ) {
    // Calculate clearance waypoints
    final clearanceStart = Point.xyzabc(
      start.x,
      start.y,
      clearanceHeight,
      start.a,
      start.b,
      start.c,
    );
    final clearanceEnd = Point.xyzabc(
      end.x,
      end.y,
      clearanceHeight,
      end.a,
      end.b,
      end.c,
    );

    // Build fixed slots — zero-length when start/end coincide with waypoints
    final liftSeg = _coordinatesEqual(start, clearanceStart)
        ? Segment.rapid(start, start)
        : Segment.rapid(start, clearanceStart);

    final traverseSeg = _coordinatesEqual(clearanceStart, clearanceEnd)
        ? Segment.rapid(clearanceStart, clearanceStart)
        : Segment.rapid(clearanceStart, clearanceEnd);

    final descentFeedRate = feedRate ?? FeedRate.mmPerMin(1000.0);
    final descendSeg = _coordinatesEqual(clearanceEnd, end)
        ? Segment.linear(clearanceEnd, clearanceEnd, descentFeedRate)
        : Segment.linear(clearanceEnd, end, descentFeedRate);

    return ClearanceRoute._(
      start: start,
      end: end,
      clearanceHeight: clearanceHeight,
      feedRate: feedRate,
      lift: liftSeg,
      liftBlend: const [],
      traverse: traverseSeg,
      traverseBlend: const [],
      descend: descendSeg,
      blendSlotCount: 0,
    );
  }

  /// Helper method to check if two points are equal
  static bool _coordinatesEqual(Point a, Point b) {
    const epsilon = 0.0001; // Small tolerance for floating point comparison

    return (a.x - b.x).abs() < epsilon &&
        (a.y - b.y).abs() < epsilon &&
        (a.z - b.z).abs() < epsilon;
  }

  @override
  Point interpolate(double t) {
    if (segments.isEmpty) return start;
    if (t <= 0.0) return start;
    if (t >= 1.0) return end;

    return super.interpolate(t);
  }

  /// Get the clearance start point (start XY at clearance height)
  Point get clearanceStart {
    return Point.xyzabc(
      start.x,
      start.y,
      clearanceHeight,
      start.a,
      start.b,
      start.c,
    );
  }

  /// Get the clearance end point (end XY at clearance height)
  Point get clearanceEnd {
    return Point.xyzabc(end.x, end.y, clearanceHeight, end.a, end.b, end.c);
  }

  /// Check if this route only involves linear axes (X, Y, Z)
  bool get isLinearOnly {
    return start.a == null &&
        start.b == null &&
        start.c == null &&
        end.a == null &&
        end.b == null &&
        end.c == null;
  }

  /// Check if this route involves any movement
  bool get hasMovement => !distance.isZero;

  /// Get the direction vector of this route (normalized)
  Point get directionVector {
    if (!hasMovement) return Point.xyz(0.0, 0.0, 0.0);

    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final dz = end.z - start.z;
    final magnitude = math.sqrt(dx * dx + dy * dy + dz * dz);

    if (magnitude == 0.0) return Point.xyz(0.0, 0.0, 0.0);

    return Point.xyz(dx / magnitude, dy / magnitude, dz / magnitude);
  }

  /// Create a new route with updated feed rate
  ClearanceRoute withUpdatedFeedRate(FeedRate newFeedRate) {
    return ClearanceRoute._create(start, end, clearanceHeight, newFeedRate);
  }

  /// Create a reversed route (end becomes start, start becomes end).
  /// Both points remain in machine coordinates (MPos).
  ClearanceRoute get reversed {
    return ClearanceRoute._create(end, start, clearanceHeight, feedRate);
  }

  @override
  List<String> toGCode() {
    final commands = <String>[];

    for (final segment in segments) {
      if (!segment.hasMovement) continue;

      switch (segment) {
        case RapidSegment():
          commands.add(_formatRapidCommand(segment));
        case LinearSegment():
          commands.add(_formatLinearCommand(segment));
        case ArcSegment():
          commands.add(_formatArcCommand(segment));
        case Parametric3DArcSegment():
          for (final linearSeg in segment.discretizedSegments) {
            commands.add(_formatLinearCommand(linearSeg));
          }
      }
    }

    return commands;
  }

  /// Format a G53 G0 rapid command from a segment
  static String _formatRapidCommand(RapidSegment segment) {
    final buf = StringBuffer('$millimetreUnits G53 G0');
    _appendAxisValues(buf, segment.end);

    return buf.toString();
  }

  /// Format a G53 G1 linear command from a segment
  static String _formatLinearCommand(LinearSegment segment) {
    final buf = StringBuffer('$millimetreUnits G53 G1');
    _appendAxisValues(buf, segment.end);
    buf.write(' F${_formatValue(segment.feedRate.mmPerMin)}');

    return buf.toString();
  }

  /// Format a G53 G2/G3 arc command from a segment
  static String _formatArcCommand(ArcSegment segment) {
    final gCode = segment.clockwise ? 'G2' : 'G3';
    final buf = StringBuffer('$millimetreUnits G53 $gCode');
    _appendAxisValues(buf, segment.end);

    final iOffset = segment.center.x - segment.start.x;
    final jOffset = segment.center.y - segment.start.y;
    if (iOffset != 0.0) buf.write(' I${_formatValue(iOffset)}');
    if (jOffset != 0.0) buf.write(' J${_formatValue(jOffset)}');
    buf.write(' F${_formatValue(segment.feedRate.mmPerMin)}');

    return buf.toString();
  }

  /// Append axis coordinate values to a command buffer
  static void _appendAxisValues(StringBuffer buf, Point point) {
    buf.write(' X${_formatValue(point.x)}');
    buf.write(' Y${_formatValue(point.y)}');
    buf.write(' Z${_formatValue(point.z)}');
    if (point.a != null) buf.write(' A${_formatValue(point.a!)}');
    if (point.b != null) buf.write(' B${_formatValue(point.b!)}');
    if (point.c != null) buf.write(' C${_formatValue(point.c!)}');
  }

  /// Format numeric value for G-code output (3 decimal places, trailing
  /// zeros stripped)
  static String _formatValue(double value) {
    final formatted = value.toStringAsFixed(3);

    return formatted.replaceAll(RegExp(r'\.?0+$'), '');
  }

  /// Debug validation helper to ensure points are in machine coordinates.
  static bool _isValidMachineCoordinates(Point point) {
    if (!point.x.isFinite || !point.y.isFinite || !point.z.isFinite) {
      return false;
    }

    return true;
  }

  @override
  List<Object?> get props => [
    start,
    end,
    clearanceHeight,
    feedRate,
    lift,
    liftBlend,
    traverse,
    traverseBlend,
    descend,
    blendSlotCount,
  ];

  @override
  String toString() {
    final feedInfo = feedRate != null ? ' @ $feedRate' : '';
    final clearanceInfo = clearanceHeight != 0.0
        ? ', clearance: ${clearanceHeight}mm'
        : '';

    return 'ClearanceRoute($start → $end, $distance$feedInfo$clearanceInfo)';
  }
}
