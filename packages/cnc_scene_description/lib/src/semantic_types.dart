/// Semantic line categories for CNC visualization.
///
/// Scene composition uses these semantic types instead of concrete colors.
/// The infrastructure VisualizerTheme resolves each category to a visual
/// color and line weight for the active theme variant.
enum LineCategory {
  /// G0 rapid positioning moves (typically cyan/blue).
  rapidMove,

  /// G1 linear cutting moves (typically green).
  linearMove,

  /// G2 clockwise arc moves (typically red).
  clockwiseArc,

  /// G3 counter-clockwise arc moves (typically orange).
  counterClockwiseArc,

  /// X coordinate axis.
  xAxis,

  /// Y coordinate axis.
  yAxis,

  /// Z coordinate axis.
  zAxis,

  /// Work envelope boundary.
  workEnvelope,

  /// Clearance volume boundary.
  clearanceVolume,

  /// Job envelope boundary.
  jobEnvelope,

  /// Job envelope boundary when WPos is active.
  jobEnvelopeActive,

  /// Job envelope boundary when toolpath has an envelope warning.
  jobEnvelopeWarning,

  /// Job envelope boundary when toolpath violates the envelope.
  jobEnvelopeViolation,

  /// Route path lines.
  routePath,

  /// Individual route segment (lift, traverse, descend).
  routeSegment,

  /// Glow around the toolpath's lookahead window, in a colour that
  /// contrasts with the scene's background.
  lookaheadGlow,

  /// Machine position indicator.
  machinePosition,

  /// Leader and label border of the machine position callout.
  machinePositionCallout,

  /// Leader and label border of a destination or point-of-interest
  /// callout.
  destinationCallout,

  /// Destination sphere (favorite).
  destinationFavorite,

  /// Destination sphere (standard).
  destinationStandard,

  /// Active work coordinate origin marker.
  workOriginActive,

  /// Inactive work coordinate origin marker.
  workOriginInactive,

  /// Point-of-interest: tool change (M6).
  poiToolChange,

  /// Point-of-interest: program pause (M0/M1).
  poiPause,

  /// Point-of-interest: home return (G28/G30).
  poiHomeReturn,

  /// Spindle nose indicator: the spindle face a holder's gauge line seats
  /// against.
  spindleNose,

  /// Tool holder indicator: the collet nut, or holder body, below the
  /// spindle nose.
  toolHolder,

  /// Rotation arc orbiting the tool assembly while the spindle turns
  /// (§spec:tool-activity-glyphs).
  spindleArc,

  /// Through-cut toolpath segment at AABB zMin (§spec:through-cut-depth-correction).
  throughCut,

  /// Effective envelope boundary (WCS-anchored available Z travel).
  effectiveEnvelope,

  /// Minor line of the ground grid under a loaded model.
  groundMinor,

  /// Major line of the ground grid under a loaded model.
  groundMajor,

  /// Coordinate label on a major line of the ground grid.
  groundLabel,

  /// Faint fill under the ground grid, its color at the fill's opacity.
  groundFill,

  /// Witness, dimension, arrowhead, and leader lines and text of a
  /// dimension.
  dimension,

  /// Lines of the viewport overlays: the navigation cube's edges.
  overlay,

  /// Text of the viewport overlays: the navigation cube's face labels.
  overlayLabel,

  /// Fill of the navigation cube's faces.
  overlayFill,

  /// Default / generic (white).
  generic;

  /// Whether this category represents actual CNC toolpath motion (G0–G3).
  bool get isToolpath => switch (this) {
    rapidMove ||
    linearMove ||
    clockwiseArc ||
    counterClockwiseArc ||
    throughCut => true,
    _ => false,
  };

  /// Whether this category is a line of a ground grid, which the renderer
  /// fades per pixel across its patch.
  bool get isGroundGridLine => this == groundMinor || this == groundMajor;
}

/// Semantic label types for CNC visualization text.
///
/// Scene composition uses these semantic types instead of concrete TextStyle.
/// The infrastructure VisualizerTheme resolves each type to a Flutter
/// TextStyle for the active theme variant.
enum LabelType {
  /// Coordinate axis endpoint labels (X, Y, Z).
  axisLabel,

  /// Work/job envelope name labels.
  envelopeLabel,

  /// Filename label lying on the top face of a loaded model's bounds.
  modelLabel,

  /// Machine position callout labels.
  calloutLabel,

  /// Workpiece axis labels (slightly muted).
  workpieceAxisLabel,

  /// Destination name callout labels.
  destinationLabel,

  /// Point-of-interest callout labels.
  poiLabel,

  /// Coordinate labels on the ground grid's major lines.
  groundLabel,

  /// Measured length of a dimension.
  dimensionLabel,
}
