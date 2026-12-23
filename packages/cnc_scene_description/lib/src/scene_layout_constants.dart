import 'package:tech_vis/tech_vis.dart';

// Re-export the generic base constants.
export 'package:tech_vis/tech_vis.dart' show SceneLayoutConstants;

/// CNC-specific layout constants extending [SceneLayoutConstants].
///
/// Envelope dimensions, toolpath default line weights, and CNC-specific
/// billboard settings. Generic callout/axis constants remain in
/// [SceneLayoutConstants].
class CncLayoutConstants {
  CncLayoutConstants._();

  // ==================== COORDINATE DISPLAY ====================

  /// Decimal places for coordinate display (DRO and callout labels).
  ///
  /// Shared between the DRO widget and callout billboard text so both
  /// surfaces show coordinates at identical precision.
  static const int coordinatePrecision = 3;

  // ==================== DEFAULT LINE WEIGHTS ====================

  /// Default rapid move line thickness.
  static const double defaultRapidMoveThickness = workEnvelopeEdgeWidth;

  /// Default cutting move line thickness.
  static const double defaultCuttingMoveThickness = workEnvelopeEdgeWidth;

  /// Default arc move line thickness.
  static const double defaultArcMoveThickness = workEnvelopeEdgeWidth;

  /// Width of the arcs that orbit the tool while the spindle turns
  /// (§spec:tool-activity-glyphs).
  static const double spindleArcThickness = 1.5;

  // ==================== ENVELOPE OPACITY & EDGE WIDTHS ====================
  //
  // Every line width is in screen-space logical pixels, and the line
  // renderer draws it at that width times the device pixel ratio. A width
  // below one target pixel draws one pixel wide at a fraction of its color.

  /// Work envelope face opacity.
  static const double workEnvelopeOpacity = 0.04;

  /// Work envelope edge width (screen-space logical pixels).
  static const double workEnvelopeEdgeWidth = 0.5;

  /// Clearance volume face opacity.
  static const double clearanceVolumeOpacity = 0.04;

  /// Clearance volume edge width (screen-space logical pixels).
  static const double clearanceVolumeEdgeWidth = 0.5;

  /// Job envelope face opacity.
  static const double jobEnvelopeOpacity = 0.5;

  /// Job envelope edge width (same as work envelope for visual consistency).
  static const double jobEnvelopeEdgeWidth = workEnvelopeEdgeWidth;

  /// Effective envelope face opacity (slightly more prominent than work envelope).
  static const double effectiveEnvelopeOpacity = 0.06;

  /// Effective envelope edge width (screen-space logical pixels).
  static const double effectiveEnvelopeEdgeWidth = 0.7;

  // ==================== ROUTE SETTINGS ====================

  /// Opacity of the route lines, markers and labels while jogging is
  /// unavailable, so the routes read as not actionable.
  static const double dimmedRouteOpacity = 0.3;

  /// Returns the route opacity: [dimmedRouteOpacity] when [dimmed], else
  /// full.
  static double routeOpacity({required bool dimmed}) =>
      dimmed ? dimmedRouteOpacity : 1.0;

  // ==================== CALLOUT AND AXIS LINE WEIGHTS ====================
  //
  // tech_vis's style tokens carry defaults for these; the CNC scene sets
  // its own.

  /// Callout leader line width (screen-space logical pixels).
  static const double calloutLeaderLineWidth = 0.7;

  /// Callout border width, tied to the leader width so the frame and its
  /// leader read as one line.
  static const double calloutBorderLineWidth = calloutLeaderLineWidth;

  /// Leader of a machine-position callout.
  static const LeaderLineStyle calloutLeaderStyle = LeaderLineStyle(
    lineWidth: calloutLeaderLineWidth,
  );

  /// World axis line width (screen-space logical pixels).
  static const double defaultAxisLineThickness = 1.2;

  /// Line width for route path segments (screen-space logical pixels).
  /// Matches leader lines for idle state; active routes will be thicker.
  static const double routeLineWidth = calloutLeaderLineWidth;

  // ==================== DESTINATION CALLOUT SETTINGS ====================

  /// Most lines a callout stack shows; a longer stack ends in a line
  /// counting the entries left out (§spec:coincident-callouts).
  static const int calloutStackMaxLines = 4;

  /// Length of the angled leader line segment for destination callouts (px).
  static const double destinationLeaderAngledLengthPixels = 40.0;

  /// Length of the horizontal leader line segment for destination callouts (px).
  static const double destinationLeaderHorizontalLengthPixels = 14.0;

  /// Leader of a destination, point-of-interest, or work-origin callout.
  static const LeaderLineStyle destinationLeaderStyle = LeaderLineStyle(
    angledLengthPixels: destinationLeaderAngledLengthPixels,
    horizontalLengthPixels: destinationLeaderHorizontalLengthPixels,
    lineWidth: calloutLeaderLineWidth,
  );

  // ==================== MARKER SETTINGS ====================

  // Destination and work-origin markers take the tech_vis default,
  // StyleTokens.markerDiameterPixels.

  /// Screen-pixel diameter of a point-of-interest marker, smaller than a
  /// destination's so program events read as secondary.
  static const double poiMarkerDiameterPixels = 6.0;

  /// Screen-pixel diameter of a G28/G30 waypoint marker (intermediate point
  /// and stored destination), smaller again than the event it belongs to.
  static const double poiWaypointMarkerDiameterPixels = 4.0;
}
