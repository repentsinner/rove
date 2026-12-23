import 'package:tech_vis/tech_vis.dart' show BillboardContent;
import 'package:tech_vis_renderer/tech_vis_renderer.dart'
    show SceneStyleResolver;

import 'billboard_drawing.dart';

/// Pixel size of a billboard's texture.
typedef BillboardTextureSize = ({int width, int height});

/// Turns a billboard's content into the pixels [ThermionBillboards] draws.
///
/// The caller supplies it, so text layout, typefaces and label styling
/// stay with the caller, and this package draws whatever pixels it
/// returns. The content's value is the caller's own type.
abstract interface class BillboardRasterizer {
  /// Returns the size of the texture [content] keeps for its lifetime, so
  /// its text can redraw in place, or null when [content] draws once at
  /// the size it rasterizes to.
  ///
  /// A redraw shares the texture, so the size holds the widest text the
  /// content shows (§spec:live-label-textures).
  BillboardTextureSize? liveTextureSize(BillboardContent content);

  /// Returns the text [content] shows, or null when it has none the
  /// renderer can redraw. The renderer skips a redraw to the text a live
  /// texture already shows.
  String? textOf(BillboardContent content);

  /// Returns [content]'s pixels, premultiplied as [BillboardImage] takes
  /// them, or null for content this rasterizer does not draw.
  ///
  /// [key] is the billboard's key, whose colors [styles] resolves. With a
  /// [size], the image has that size, as a live texture's redraw needs.
  /// With a [text], the image shows it in place of the content's own text,
  /// in the content's style.
  Future<BillboardImage?> rasterize(
    BillboardContent content, {
    required Object? key,
    required SceneStyleResolver styles,
    BillboardTextureSize? size,
    String? text,
  });
}
