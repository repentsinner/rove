/// Visualization-layer spindle state for opacity encoding.
///
/// Mirrors the three programmed spindle states (off, CW, CCW) without
/// importing `gcode_core`'s parser-layer `SpindleMode`. Consumers that
/// need both types map at the boundary.
enum SpindleVisualizationMode {
  /// Spindle off (M5 equivalent).
  off,

  /// Spindle clockwise (M3 equivalent).
  clockwise,

  /// Spindle counter-clockwise (M4 equivalent).
  counterClockwise,
}
