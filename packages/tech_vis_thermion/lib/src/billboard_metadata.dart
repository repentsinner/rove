import 'package:tech_vis/tech_vis.dart'
    show BillboardPrimitive, CalloutQuadrant, LeaderLineStyle;

/// A billboard's state for its per-frame placement.
class BillboardMetadata {
  /// A static billboard: viewer-facing or coplanar.
  const BillboardMetadata({required this.billboard})
    : calloutId = null,
      calloutQuadrant = CalloutQuadrant.topRight,
      leaderStyle = const LeaderLineStyle(),
      chromeKey = null;

  /// A callout's label, which sits at the end of a leader from
  /// [billboard]'s anchor.
  const BillboardMetadata.callout({
    required this.billboard,
    required String this.calloutId,
    required this.calloutQuadrant,
    required this.leaderStyle,
    required this.chromeKey,
  });

  /// The billboard to place. For a callout, its anchor is the callout's
  /// anchor and its content the label; the renderer rebuilds the leader and
  /// the label's position from it every frame.
  final BillboardPrimitive billboard;

  /// Unique identifier for this callout, used to pair leader line assets.
  /// e.g. `machine_position_callout` or `destination_callout_<id>`.
  /// Null for a billboard that is not a callout.
  final String? calloutId;

  /// Quadrant placement for callout leader line direction.
  final CalloutQuadrant calloutQuadrant;

  /// Pixel lengths and width of a callout's leader.
  final LeaderLineStyle leaderStyle;

  /// Key a callout's leader and label border resolve their color from.
  final Object? chromeKey;

  /// Whether this billboard is a callout (label + leader line).
  bool get isCallout => calloutId != null;
}
