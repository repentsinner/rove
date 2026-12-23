import 'package:tech_vis/tech_vis.dart';

import 'semantic_types.dart';

/// Coordinate convention of the CNC scene: Z up, right-handed.
///
/// Every point the scene hands `tech_vis` is a CNC machine coordinate as
/// is. The renderer converts to its engine's space at its own boundary.
const cncConvention = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);

/// Unit of the CNC scene's world coordinates: one world unit is one
/// millimeter, the unit machine positions are reported in.
const cncWorldUnits = UnitSystem.metric;

/// Display format of the scene's lengths: ground grid labels and
/// dimensions read in millimeters.
const cncDisplayFormat = DisplayFormat.metric;

/// Drafting convention of the scene's dimensions: ISO, with the value
/// parallel to its dimension line.
///
/// The scene is metric, and its model label already lies along the
/// edge it names, so dimension text follows the same reading direction.
const cncDrafting = DraftingConvention.isoOriented;

/// Content value of a text billboard: the text and the label type whose
/// style draws it.
///
/// The renderer rasterizes [text] in the style the theme gives [type],
/// at the pixel size the resolver reported.
class LabelText {
  const LabelText(this.text, this.type, {this.live = false});

  /// Text to draw.
  final String text;

  /// Label type, which picks the text style.
  final LabelType type;

  /// Whether the label's text changes in place, in a box sized for every
  /// text it can show (§spec:live-label-textures).
  final bool live;

  @override
  bool operator ==(Object other) =>
      other is LabelText &&
      other.text == text &&
      other.type == type &&
      other.live == live;

  @override
  int get hashCode => Object.hash(text, type, live);

  @override
  String toString() => 'LabelText($text, ${type.name})';
}

/// Sets label text in the app's typeface and reports its size in pixels.
///
/// The rendering layer implements it, since only it can measure text. The
/// answer's [BillboardContent.value] is a [LabelText].
abstract interface class LabelTextResolver {
  /// Content for [request] drawn in the style of [type].
  BillboardContent resolve(TextRequest request, LabelType type);

  /// Content for [text] at the size it sets in the style of [type].
  ///
  /// Each line stands as tall as one line of any other label in the same
  /// style, so a label grows with its line count rather than shrinking
  /// its text to a fixed height (§spec:callout-label-size).
  ///
  /// A label with [liveTexts] is live: its text changes in place to any of
  /// them, so its box fits [text] and each of [liveTexts].
  BillboardContent label(
    String text,
    LabelType type, {
    Iterable<String> liveTexts = const [],
  });
}

/// Adapts a [LabelTextResolver] to the `tech_vis` [TextResolver] shape.
extension LabelTextResolverFor on LabelTextResolver {
  /// A [TextResolver] that draws every request in the style of [type].
  TextResolver forLabel(LabelType type) =>
      (request) => resolve(request, type);

  /// Content for [text] at [heightPixels] in the style of [type].
  BillboardContent text(String text, LabelType type, double heightPixels) =>
      resolve(TextRequest(text: text, heightPixels: heightPixels), type);
}
