/// CNC cutting tool types supported by the mesh generator.
enum ToolType {
  flatEndMill,
  ballEndMill,
  bullNoseEndMill,
  chamferMill,
  counterSink,
  drill;

  /// The type a Fusion tool library `type` string names, or null when the
  /// library draws no such cutter (a holder, a thread mill, a probe).
  static ToolType? fromFusion(String fusionType) =>
      switch (fusionType.toLowerCase()) {
        'flat end mill' => flatEndMill,
        'ball end mill' => ballEndMill,
        'bull nose end mill' => bullNoseEndMill,
        'chamfer mill' => chamferMill,
        'counter sink' => counterSink,
        'drill' => drill,
        _ => null,
      };
}

/// The direction a cutter's flutes wind, viewed from the shank.
///
/// Independent of the cutting hand: downcut and compression router bits
/// cut clockwise with a left-hand or mixed helix.
enum HelixHand { right, left }
